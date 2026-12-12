import Darwin
import Foundation
import Synchronization

/// Blocking pipe reads, JSON decoding, and waiting all happen on worker queues.
/// Events are delivered in order on the main actor, including the last line, before completion.
final class ConverterSession: Sendable {
    private struct State {
        var process: pid_t?
        var cancelled = false
        var ended = false
    }

    private let state = Mutex(State())

    var processID: Int32? { state.withLock { $0.process } }

    /// Runs the helper to completion. Cancelling the calling task stops the helper safely.
    @MainActor
    func run(_ specification: LaunchSpecification,
             onEvent: @escaping @MainActor @Sendable (ConverterEvent) -> Void) async -> ProcessResult {
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                start(specification, onEvent: onEvent, onFinish: { continuation.resume(returning: $0) })
            }
        } onCancel: {
            cancel()
        }
    }

    func start(_ specification: LaunchSpecification,
               onEvent: @escaping @MainActor @Sendable (ConverterEvent) -> Void,
               onFinish: @escaping @MainActor @Sendable (ProcessResult) -> Void) {
        @Sendable func deliver(_ result: ProcessResult) {
            DispatchQueue.main.async { MainActor.assumeIsolated { onFinish(result) } }
        }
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
                state.withLock { $0.ended = true }
                deliver(ProcessResult(status: -1, diagnostic: String(cString: strerror(setupError)), cancelled: false))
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

            enum Launch { case cancelled, failed(Int32), running(pid_t) }
            // Holding the lock across spawn means cancel() either prevents the launch or sees the process.
            let launch: Launch = state.withLock { state in
                if state.cancelled { state.ended = true; return .cancelled }
                var child: pid_t = 0
                let spawnError = posix_spawn(&child, specification.executable.path, &actions, &attributes, &argv, &envp)
                if spawnError != 0 { state.ended = true; return .failed(spawnError) }
                state.process = child
                return .running(child)
            }
            let child: pid_t
            switch launch {
            case .cancelled:
                deliver(ProcessResult(status: 130, diagnostic: "", cancelled: true)); return
            case .failed(let error):
                deliver(ProcessResult(status: -1, diagnostic: String(cString: strerror(error)), cancelled: false)); return
            case .running(let pid):
                child = pid
            }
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
                        DispatchQueue.main.async { MainActor.assumeIsolated { onEvent(event) } }
                    } catch {
                        diagnostics.append(Data("Invalid converter event: \(error.localizedDescription)\n".utf8))
                    }
                }
                while true {
                    let data = output.fileHandleForReading.availableData
                    if data.isEmpty { break }
                    // A whole book can arrive as one JSON line across many reads.
                    // Only the new bytes can contain a delimiter.
                    var start = data.startIndex
                    while let newline = data[start...].firstIndex(of: 10) {
                        pending.append(data[start..<newline])
                        consume(pending)
                        pending.removeAll()
                        start = data.index(after: newline)
                    }
                    pending.append(data[start...])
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
            // Wait for exit without reaping, so the process-group ID cannot be reused while
            // any remaining descendants (such as FFmpeg) are stopped. They must never keep a
            // pipe open, and the readers below would otherwise wait for them indefinitely.
            var info = siginfo_t()
            var waited: Int32
            repeat { waited = waitid(P_PID, id_t(child), &info, WEXITED | WNOWAIT) } while waited == -1 && errno == EINTR
            kill(-child, SIGKILL)
            var waitStatus: Int32 = 0
            var waitResult: pid_t
            repeat { waitResult = waitpid(child, &waitStatus, 0) } while waitResult == -1 && errno == EINTR
            if waitResult == -1 { diagnostics.append(Data("waitpid failed: \(String(cString: strerror(errno)))\n".utf8)) }
            readers.wait()
            let wasCancelled = state.withLock { state in
                state.ended = true
                state.process = nil
                return state.cancelled
            }
            let status = waitResult == -1 ? -1 : ((waitStatus & 0x7f) == 0 ? (waitStatus >> 8) & 0xff : 128 + (waitStatus & 0x7f))
            deliver(ProcessResult(status: status, diagnostic: diagnostics.text(), cancelled: wasCancelled))
        }
    }

    func cancel() {
        let child: pid_t? = state.withLock { state in
            guard !state.ended else { return nil }
            state.cancelled = true
            return state.process
        }
        guard let child else { return }
        signal(child, SIGINT)
        DispatchQueue.global().asyncAfter(deadline: .now() + 8) { [self] in signalIfActive(child, SIGTERM) }
        DispatchQueue.global().asyncAfter(deadline: .now() + 12) { [self] in signalIfActive(child, SIGKILL) }
    }

    func forceStop() {
        let child: pid_t? = state.withLock { state in
            state.cancelled = true
            return state.process
        }
        if let child { signal(child, SIGKILL) }
    }

    private func signalIfActive(_ child: pid_t, _ value: Int32) {
        let active = state.withLock { !$0.ended && $0.process == child }
        if active { signal(child, value) }
    }

    private func signal(_ child: pid_t, _ value: Int32) {
        kill(-child, value)
    }
}

private final class DiagnosticBuffer: Sendable {
    private let bytes = Mutex(Data())

    func append(_ data: Data) {
        bytes.withLock { bytes in
            bytes.append(data)
            if bytes.count > 65536 { bytes.removeFirst(bytes.count - 65536) }
        }
    }

    func text() -> String {
        bytes.withLock { String(decoding: $0, as: UTF8.self) }.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
