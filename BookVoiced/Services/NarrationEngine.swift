import Foundation
import Observation

/// A converter run that did not produce its expected result.
/// `message` is always user-facing; raw helper output stays in `diagnostic`.
struct NarrationFailure: LocalizedError, Sendable {
    let message: String
    var diagnostic = ""
    var cancelled = false
    var errorDescription: String? { message }
}

struct NarrationSample: Sendable {
    let url: URL
    let text: String
    let duration: Double?
}

/// One serial lane to the bundled converter helper, with no user interface.
/// The manual workspace and automatic narration each own one, sharing the same data root.
@MainActor
@Observable
final class NarrationEngine {
    enum Activity: String, Sendable { case idle, connecting, inspecting, previewing, converting, cancelling }

    let root: URL
    private(set) var voices: [NarrationVoice] = []
    private(set) var languages: [String] = []
    private(set) var connectionError: String?
    private(set) var activity: Activity = .idle
    private(set) var phase = ""
    private(set) var message: String?
    private(set) var progress: Double?
    private(set) var startedAt: Date?
    private(set) var contentNotices: [String] = []
    @ObservationIgnored private var session: ConverterSession?
    @ObservationIgnored private var connection: Task<Bool, Never>?
    @ObservationIgnored private var terminalName = ""
    @ObservationIgnored private var terminalEvent: ConverterEvent?
    @ObservationIgnored private var reportedError: String?

    var ready: Bool { !voices.isEmpty }
    var busy: Bool { activity != .idle }
    var processID: Int32? { session?.processID }

    init(root: URL) { self.root = root }

    /// The two launch-time workers use the same bundled catalog. Only share
    /// the result of discovery, never a converter session or cancellation.
    @discardableResult
    func connect(sharingCatalogFrom source: NarrationEngine? = nil) async -> Bool {
        if let connection { return await connection.value }
        if busy { return ready }
        let discovery = source?.connection
        let task = Task {
            if let source, source !== self, source.root == root {
                if let discovery { _ = await discovery.value }
                if source.ready {
                    voices = source.voices
                    languages = source.languages
                    connectionError = nil
                    return true
                }
            }
            return await performConnect()
        }
        connection = task
        defer { connection = nil }
        return await task.value
    }

    private func performConnect() async -> Bool {
        voices = []; languages = []; connectionError = nil
        do {
            let event = try await run(.connecting, ["capabilities"], terminal: "capabilities",
                                      fallback: "The local narration engine could not start.")
            guard let voices = event.voices, !voices.isEmpty else {
                throw NarrationFailure(message: "The local narration engine reported no voices.")
            }
            self.voices = voices
            languages = event.languages ?? []
            return true
        } catch {
            connectionError = error.localizedDescription
            return false
        }
    }

    func inspect(_ imported: URL) async throws -> ConverterEvent {
        let book = try await run(.inspecting, ["inspect", imported.path, "--json"], terminal: "inspection",
                                 fallback: "This file could not be read. Choose a DRM-free EPUB or a plain-text .txt file.")
        guard book.chapters?.isEmpty == false else {
            throw NarrationFailure(message: "No narratable text was found in this file.")
        }
        return book
    }

    func preview(_ imported: URL, section: Int, voice: String, speed: Double) async throws -> NarrationSample {
        let output = root.appendingPathComponent("jobs/previews/bookvoiced-\(UUID().uuidString).wav")
        do {
            let event = try await run(.previewing, ["preview", imported.path, "--chapter", String(section), "--voice", voice,
                                                    "--speed", String(speed), "--output", output.path, "--json-progress"],
                                      terminal: "preview_ready", fallback: "The voice sample could not be created.")
            guard let path = event.path else { throw NarrationFailure(message: "The voice sample could not be created.") }
            return NarrationSample(url: URL(fileURLWithPath: path), text: event.text ?? "", duration: event.durationSeconds)
        } catch {
            try? FileManager.default.removeItem(at: output)
            throw error
        }
    }

    /// Returns a staged M4B inside the container that the converter has verified.
    func convert(_ imported: URL, voice: String, speed: Double, ignoring ignored: Set<Int>,
                 fallbackCover: URL?) async throws -> URL {
        let staged = root.appendingPathComponent("jobs/exports/\(UUID().uuidString).m4b")
        var arguments = ["convert", imported.path, "--output", staged.path, "--voice", voice,
                         "--speed", String(speed), "--yes", "--json-progress"]
        for index in ignored.sorted() { arguments += ["--ignore-section", String(index)] }
        if let fallbackCover { arguments += ["--fallback-cover", fallbackCover.path] }
        let event = try await run(.converting, arguments, terminal: "complete",
                                  fallback: "Conversion did not finish. No unverified audiobook was published.")
        guard event.path.map({ URL(fileURLWithPath: $0).resolvingSymlinksInPath() }) == staged.resolvingSymlinksInPath(),
              FileManager.default.fileExists(atPath: staged.path) else {
            throw NarrationFailure(message: "The converter did not produce the expected audiobook. No unverified audiobook was published.")
        }
        return staged
    }

    func cancel() {
        guard busy, activity != .cancelling, let session else { return }
        activity = .cancelling
        progress = nil
        session.cancel()
    }

    func forceStop() { session?.forceStop() }

    private func run(_ activity: Activity, _ arguments: [String], terminal: String,
                     fallback: String) async throws -> ConverterEvent {
        guard !busy else { throw NarrationFailure(message: "The narration engine is already busy.") }
        let specification: LaunchSpecification
        do { specification = try EngineConfiguration(root: root).launch(arguments) }
        catch { throw NarrationFailure(message: error.localizedDescription) }
        self.activity = activity
        phase = ""; message = nil; progress = nil; startedAt = Date(); contentNotices = []
        terminalName = terminal; terminalEvent = nil; reportedError = nil
        let runner = ConverterSession()
        session = runner
        let result = await runner.run(specification) { [weak self] event in self?.consume(event) }
        session = nil
        self.activity = .idle
        phase = ""
        progress = nil
        if result.cancelled {
            throw NarrationFailure(message: "Cancelled.", diagnostic: result.diagnostic, cancelled: true)
        }
        guard result.status == 0, let terminalEvent else {
            throw NarrationFailure(message: reportedError ?? fallback, diagnostic: result.diagnostic)
        }
        return terminalEvent
    }

    private func consume(_ event: ConverterEvent) {
        switch event.event {
        case terminalName:
            terminalEvent = event
        case "error":
            reportedError = event.message ?? "The converter reported an error."
        case "content_notice":
            if let message = event.message { contentNotices.append(message) }
        case "progress" where activity != .cancelling:
            if let message = event.message { self.message = message }
            phase = event.phase ?? ""
            progress = nil
            if let current = event.current, let total = event.total, total > 0 {
                progress = min(max(current / total, 0), 1)
            }
        default:
            break
        }
    }
}
