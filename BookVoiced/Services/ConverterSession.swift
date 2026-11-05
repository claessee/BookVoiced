import Foundation
import Darwin

/// Blocking pipe reads, JSON decoding, and waiting all happen on worker queues.
/// Events are delivered in order, including the last line, before completion.
final class ConverterSession: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?
    private var cancelled = false
    private var ended = false

    var processID: Int32? {
        lock.lock(); defer { lock.unlock() }
        return process?.processIdentifier
    }

    func start(_ specification: LaunchSpecification,
               onEvent: @escaping @Sendable (ConverterEvent) -> Void,
               onFinish: @escaping @Sendable (ProcessResult) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            let child = Process()
            let output = Pipe()
            let errors = Pipe()
            child.executableURL = specification.executable
            child.arguments = specification.arguments
            child.currentDirectoryURL = specification.directory
            // Xcode's test/debug injection must never leak into Python or FFmpeg.
            child.environment = specification.environment.filter { key, _ in
                !key.hasPrefix("DYLD_") && !key.hasPrefix("XCInject") && !key.hasPrefix("XCTest")
            }
            child.standardOutput = output
            child.standardError = errors
            child.standardInput = FileHandle.nullDevice
            lock.lock()
            if cancelled {
                ended = true
                lock.unlock()
                DispatchQueue.main.async { onFinish(ProcessResult(status: 130, diagnostic: "", cancelled: true)) }
                return
            }
            process = child
            do { try child.run() }
            catch {
                ended = true
                process = nil
                lock.unlock()
                DispatchQueue.main.async { onFinish(ProcessResult(status: -1, diagnostic: error.localizedDescription, cancelled: false)) }
                return
            }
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
            child.waitUntilExit()
            lock.lock()
            let wasCancelled = cancelled
            lock.unlock()
            // A worker must never hold a pipe open after its parent has exited.
            if wasCancelled { kill(-child.processIdentifier, SIGTERM) }
            readers.wait()
            lock.lock()
            ended = true
            process = nil
            lock.unlock()
            let result = ProcessResult(status: child.terminationStatus, diagnostic: diagnostics.text(), cancelled: wasCancelled)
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

    private func signalIfActive(_ child: Process, _ value: Int32) {
        lock.lock()
        let active = !ended && process === child
        lock.unlock()
        if active { signal(child, value) }
    }

    private func signal(_ child: Process, _ value: Int32) {
        // setsid may not have run in the few milliseconds immediately after launch.
        if kill(-child.processIdentifier, value) != 0, child.isRunning { kill(child.processIdentifier, value) }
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
