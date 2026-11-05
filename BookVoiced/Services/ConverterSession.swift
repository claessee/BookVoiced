import Foundation
import Darwin

/// Blocking pipe reads, JSON decoding, and waiting all happen on worker queues.
/// Events are delivered in order, including the last line, before completion.
final class ConverterSession: @unchecked Sendable {
    private let lock = NSLock()
    private var process: pid_t?
    private var cancelled = false
    private var ended = false

    var processID: Int32? {
        lock.lock(); defer { lock.unlock() }
        return process
    }

    func start(_ specification: LaunchSpecification,
               onEvent: @escaping @Sendable (ConverterEvent) -> Void,
               onFinish: @escaping @Sendable (ProcessResult) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            let output = Pipe()
            let errors = Pipe()
            // Establish the process group atomically, before the helper can spawn FFmpeg.
            var actions: posix_spawn_file_actions_t?
            var attributes: posix_spawnattr_t?
            posix_spawn_file_actions_init(&actions)
            posix_spawnattr_init(&attributes)
            defer {
                posix_spawn_file_actions_destroy(&actions)
                posix_spawnattr_destroy(&attributes)
            }
            var setupError = posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, "/dev/null", O_RDONLY, 0)
            func configure(_ result: Int32) { if setupError == 0 { setupError = result } }
            configure(posix_spawn_file_actions_adddup2(&actions, output.fileHandleForWriting.fileDescriptor, STDOUT_FILENO))
            configure(posix_spawn_file_actions_adddup2(&actions, errors.fileHandleForWriting.fileDescriptor, STDERR_FILENO))
            for fd in [output.fileHandleForReading.fileDescriptor, output.fileHandleForWriting.fileDescriptor,
                       errors.fileHandleForReading.fileDescriptor, errors.fileHandleForWriting.fileDescriptor] {
                configure(posix_spawn_file_actions_addclose(&actions, fd))
            }
            configure(posix_spawn_file_actions_addchdir_np(&actions, specification.directory.path))
            configure(posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETPGROUP)))
            configure(posix_spawnattr_setpgroup(&attributes, 0))
            if setupError != 0 {
                lock.lock(); ended = true; lock.unlock()
                let message = String(cString: strerror(setupError))
                DispatchQueue.main.async { onFinish(ProcessResult(status: -1, diagnostic: message, cancelled: false)) }
                return
            }
            let environment = specification.environment.filter { key, _ in
                !key.hasPrefix("DYLD_") && !key.hasPrefix("XCInject") && !key.hasPrefix("XCTest")
            }
            let arguments = [specification.executable.path] + specification.arguments
            let argumentStrings = arguments.map { strdup($0)! }
            let environmentStrings = environment.map { strdup("\($0.key)=\($0.value)")! }
            defer {
                argumentStrings.forEach { free($0) }
                environmentStrings.forEach { free($0) }
            }
            var argv: [UnsafeMutablePointer<CChar>?] = argumentStrings.map { $0 } + [nil]
            var envp: [UnsafeMutablePointer<CChar>?] = environmentStrings.map { $0 } + [nil]
            lock.lock()
            if cancelled {
                ended = true
                lock.unlock()
                DispatchQueue.main.async { onFinish(ProcessResult(status: 130, diagnostic: "", cancelled: true)) }
                return
            }
            var child: pid_t = 0
            let spawnError = posix_spawn(&child, specification.executable.path, &actions, &attributes, &argv, &envp)
            if spawnError != 0 {
                ended = true
                lock.unlock()
                let message = String(cString: strerror(spawnError))
                DispatchQueue.main.async { onFinish(ProcessResult(status: -1, diagnostic: message, cancelled: false)) }
                return
            }
            process = child
            lock.unlock()
            // Close our copies of the writing ends; EOF must come from the child.
            try? output.fileHandleForWriting.close()
            try? errors.fileHandleForWriting.close()
            let readers = DispatchGroup()
            let diagnostics = DiagnosticBuffer()
            readers.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                var pending = Data()
                func consume(_ line: Data) {
                    guard !line.isEmpty else { return }
                    do {
                        let event = try ConverterEvent.decode(line)
                        DispatchQueue.main.async { onEvent(event) }
                    } catch {
                        diagnostics.append(Data("Invalid converter event: \(error.localizedDescription)\n".utf8))
                    }
                }
                while true {
                    let data = output.fileHandleForReading.availableData
                    if data.isEmpty { break }
                    pending.append(data)
                    while let newline = pending.firstIndex(of: 10) {
                        consume(Data(pending[..<newline]))
                        pending.removeSubrange(...newline)
                    }
                }
                consume(pending)
                try? output.fileHandleForReading.close()
                readers.leave()
            }
            readers.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                while true {
                    let data = errors.fileHandleForReading.availableData
                    if data.isEmpty { break }
                    diagnostics.append(data)
                }
                try? errors.fileHandleForReading.close()
                readers.leave()
            }
            var waitStatus: Int32 = 0
            var waitResult: pid_t
            repeat { waitResult = waitpid(child, &waitStatus, 0) } while waitResult == -1 && errno == EINTR
            if waitResult == -1 { diagnostics.append(Data("waitpid failed: \(String(cString: strerror(errno)))\n".utf8)) }
            lock.lock()
            let wasCancelled = cancelled
            lock.unlock()
            // A worker must never hold a pipe open after its parent has exited.
            if wasCancelled { kill(-child, SIGKILL) }
            readers.wait()
            lock.lock()
            ended = true
            process = nil
            lock.unlock()
            let status = waitResult == -1 ? -1 : ((waitStatus & 0x7f) == 0 ? (waitStatus >> 8) & 0xff : 128 + (waitStatus & 0x7f))
            let result = ProcessResult(status: status, diagnostic: diagnostics.text(), cancelled: wasCancelled)
            DispatchQueue.main.async { onFinish(result) }
        }
    }

    func cancel() {
        lock.lock()
        guard !ended else { lock.unlock(); return }
        cancelled = true
        let child = process
        lock.unlock()
        guard let child else { return }
        signal(child, SIGINT)
        DispatchQueue.global().asyncAfter(deadline: .now() + 8) { [self] in signalIfActive(child, SIGTERM) }
        DispatchQueue.global().asyncAfter(deadline: .now() + 12) { [self] in signalIfActive(child, SIGKILL) }
    }

    func forceStop() {
        lock.lock()
        cancelled = true
        let child = process
        lock.unlock()
        if let child { signal(child, SIGKILL) }
    }

    private func signalIfActive(_ child: pid_t, _ value: Int32) {
        lock.lock()
        let active = !ended && process == child
        lock.unlock()
        if active { signal(child, value) }
    }

    private func signal(_ child: pid_t, _ value: Int32) {
        kill(-child, value)
    }
}

private final class DiagnosticBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var bytes = Data()
    func append(_ data: Data) {
        lock.lock(); defer { lock.unlock() }
        bytes.append(data)
        if bytes.count > 65536 { bytes.removeFirst(bytes.count - 65536) }
    }
    func text() -> String {
        lock.lock(); defer { lock.unlock() }
        return String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
