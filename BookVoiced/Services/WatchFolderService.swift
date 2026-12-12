import AppKit
import Foundation
import Observation
import ServiceManagement

struct WatchFolderConfiguration: Codable {
    var inputBookmark: Data?
    var outputBookmark: Data?
    var inputPath = ""
    var outputPath = ""
    var enabled = false
    var voice = "bm_george"
    var speed = 1.0
    var coverStyle: FallbackCoverStyle?
    var configured: Bool { inputBookmark != nil && outputBookmark != nil }
}

struct WatchFolderJob: Codable, Identifiable {
    enum State: String, Codable { case queued, converting, saving, completed, failed }
    var id = UUID()
    let identity: String
    let sourceName: String
    let sourceDigest: String
    var outputBookmark: Data
    let voice: String
    let speed: Double
    var characterCount: Int? = nil
    var coverStyle: FallbackCoverStyle? = nil
    var createdAt = Date()
    var state: State = .queued
    var message: String?
    var verifiedDigest: String?
    var plannedOutputName: String?
    var completedPath: String?
}

struct WatchFolderState: Codable {
    var version = 1
    var configuration = WatchFolderConfiguration()
    var jobs: [WatchFolderJob] = []

    mutating func recoverInterruptedJobs() {
        for index in jobs.indices where jobs[index].state == .converting || jobs[index].state == .saving {
            jobs[index].state = .queued
            jobs[index].message = "Resuming after BookVoiced restarted."
        }
    }
}

@MainActor
@Observable
final class WatchFolderService {
    enum Storage { case healthy, unreadable, writeFailed }

    private(set) var configuration = WatchFolderConfiguration()
    private(set) var jobs: [WatchFolderJob] = []
    private(set) var isProcessing = false
    private(set) var isScanning = false
    private(set) var lastSuccessfulScan: Date?
    private(set) var status = "Choose an inbox and audio folder to begin."
    var errorMessage: String?
    private(set) var activeJobID: UUID?
    private(set) var launchAtLogin = false
    private(set) var loginNeedsApproval = false
    private(set) var storage: Storage = .healthy
    /// Automatic narration's own lane to the helper; the manual workspace has another.
    let engine: NarrationEngine
    let root: URL
    @ObservationIgnored private weak var manual: BookVoicedModel?
    /// Posts a notification when a queued file finishes or fails; set by the app delegate.
    @ObservationIgnored weak var notifier: NarrationNotifying?
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var wakeObserver: NSObjectProtocol?
    @ObservationIgnored private var observations: [String: TextFileObservation] = [:]
    @ObservationIgnored private var stopping = false

    var storageHealthy: Bool { storage == .healthy }
    var pendingCount: Int { jobs.filter { [.queued, .converting, .saving].contains($0.state) }.count }
    var failedCount: Int { jobs.filter { $0.state == .failed }.count }
    var canConfigure: Bool { storageHealthy && !isProcessing && !isScanning }
    var canEnable: Bool { configuration.configured && storageHealthy }
    var activeJob: WatchFolderJob? { jobs.first { $0.id == activeJobID } }
    var isSaving: Bool { activeJob?.state == .saving }
    var menuStatus: String {
        if let activeJob { return "Narrating \(activeJob.sourceName)" }
        if !storageHealthy { return "Automatic narration needs attention" }
        if engine.connectionError != nil { return "Automatic narration engine unavailable" }
        if configuration.enabled { return "Watching for text · \(pendingCount) queued" }
        return configuration.configured ? "Automatic narration paused" : "Automatic narration not configured"
    }
    /// What the active job is doing right now, for the workspace and menu.
    var activityTitle: String {
        if isSaving { return "Saving verified audiobook" }
        switch engine.activity {
        case .cancelling: return "Stopping safely"
        case .idle: return "Preparing audiobook"
        default: return NarrationPhase.label(phase: engine.phase, fallback: engine.activity.rawValue.capitalized)
        }
    }
    var activityDetail: String {
        guard isProcessing else { return status }
        if isSaving { return "Saving your verified audiobook…" }
        return engine.message ?? status
    }

    init(manual: BookVoicedModel, dataRoot: URL = EngineConfiguration.defaultDataRoot, connectWorker: Bool = true) {
        self.manual = manual
        root = dataRoot.appendingPathComponent("AutomaticNarration", isDirectory: true)
        engine = NarrationEngine(root: dataRoot)
        let file = root.appendingPathComponent("state.json")
        if FileManager.default.fileExists(atPath: file.path) {
            do {
                let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
                var state = try decoder.decode(WatchFolderState.self, from: Data(contentsOf: file))
                guard state.version == 1 else { throw failure("This history was written by a newer BookVoiced version.") }
                state.recoverInterruptedJobs()
                configuration = state.configuration; jobs = state.jobs
                status = configuration.enabled ? "Waiting for the next folder scan…" : "Automatic narration is paused."
            } catch {
                storage = .unreadable
                errorMessage = "The automatic narration history could not be read. It has been preserved and will not be changed. \(error.localizedDescription)"
                status = "Automatic narration needs attention."
            }
        }
        refreshLoginStatus()
        if connectWorker { Task { await engine.connect(sharingCatalogFrom: manual.engine) } }
    }

    func reconnectEngine() {
        Task { await engine.connect() }
    }

    func start() {
        guard loop == nil else { return }
        stopping = false
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification,
                                                                          object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in await self?.scanOnce() }
        }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, !self.stopping else { return }
                await self.scanOnce()
                await self.processNextIfPossible()
                if self.stopping { return }
                do { try await Task.sleep(for: .seconds(self.pendingCount > 0 ? 1 : 5)) }
                catch { return }
            }
        }
    }

    func stop() {
        stopping = true
        if !isProcessing { loop?.cancel(); loop = nil }
        if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
        wakeObserver = nil
    }

    func stopForQuit() {
        stop()
        engine.cancel()
    }

    func forceStop() { engine.forceStop() }

    func chooseFolder(input: Bool) {
        guard canConfigure else { return }
        let panel = NSOpenPanel()
        panel.title = input ? "Choose the text inbox" : "Choose the audio output folder"
        panel.message = input ? "New .txt files in this folder will be narrated automatically. You can choose an iCloud Drive folder."
                              : "Completed M4B files will be saved here. Choose an iCloud Drive folder to listen on your iPhone."
        panel.canChooseFiles = false; panel.canChooseDirectories = true; panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try setFolder(url, input: input) }
        catch { errorMessage = error.localizedDescription }
    }

    func setFolder(_ url: URL, input: Bool) throws {
        guard canConfigure else { throw failure("Wait for the current scan or conversion to finish before changing folders.") }
        let bookmark = try FolderBookmarks.create(url)
        if input { configuration.inputBookmark = bookmark; configuration.inputPath = url.path; observations = [:]; lastSuccessfulScan = nil }
        else {
            configuration.outputBookmark = bookmark; configuration.outputPath = url.path
            // Repair grants for queued work and failed publications.
            for index in jobs.indices where jobs[index].state == .queued || jobs[index].state == .failed {
                jobs[index].outputBookmark = bookmark
                jobs[index].plannedOutputName = nil
            }
        }
        try persist()
        status = configuration.configured ? "Ready. Enable monitoring to narrate .txt files in the inbox." : "Choose both folders to begin."
    }

    func setEnabled(_ enabled: Bool) {
        guard !enabled || canEnable, storage != .unreadable else { return }
        configuration.enabled = enabled
        if saveOrStop() {
            errorMessage = nil
            status = enabled ? "Watching for text files…" : "Paused. The current conversion will finish."
        }
    }

    func setVoice(_ voice: String) {
        guard storageHealthy else { return }
        configuration.voice = voice; _ = saveOrStop()
    }
    func setSpeed(_ speed: Double) {
        guard storageHealthy else { return }
        configuration.speed = min(max(speed, 0.5), 2); _ = saveOrStop()
    }
    func setCoverStyle(_ style: FallbackCoverStyle) {
        guard storageHealthy else { return }
        configuration.coverStyle = style == .automatic ? nil : style
        _ = saveOrStop()
    }

    func refreshLoginStatus() {
        launchAtLogin = SMAppService.mainApp.status == .enabled
        loginNeedsApproval = SMAppService.mainApp.status == .requiresApproval
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
            refreshLoginStatus()
        } catch {
            refreshLoginStatus()
            errorMessage = "Launch at login could not be changed: \(error.localizedDescription)"
        }
    }

    func scanOnce(now: Date = Date()) async {
        guard configuration.enabled, storageHealthy, !isScanning, !stopping,
              let bookmark = configuration.inputBookmark, let outputBookmark = configuration.outputBookmark else { return }
        isScanning = true
        defer { isScanning = false }
        do {
            let access = try FolderBookmarks.resolve(bookmark)
            defer { withExtendedLifetime(access) {} }
            let previous = observations
            let folder = access.url
            let scan = try await Task.detached(priority: .utility) {
                try TextFolderScanner.scan(folder, previous: previous, now: now)
            }.value
            guard configuration.enabled, configuration.inputBookmark == bookmark, !stopping else { return }
            // A file counts as submitted only once its job is saved, so a failure retries it next scan.
            var updated = scan.observations
            for file in scan.files { updated[file.name]?.submitted = false }
            defer { observations = updated }
            // Commit immutable snapshots together instead of rewriting the full history
            // for each file. Only a successful commit marks new versions submitted.
            var known = scan.files.isEmpty ? Set<String>() : Set(jobs.map(\.identity))
            var staged: [WatchFolderJob] = []
            func commitSnapshots() -> Bool {
                guard !staged.isEmpty else { return true }
                jobs.append(contentsOf: staged)
                guard saveOrStop() else { return false }
                for job in staged { updated[job.sourceName]?.submitted = true }
                staged.removeAll()
                return true
            }
            for file in scan.files {
                let identity = TextFileNames.digest(Data((folder.standardizedFileURL.path + "/" + file.name + "\u{0}" + file.digest).utf8))
                guard known.insert(identity).inserted else {
                    updated[file.name]?.submitted = true
                    continue
                }
                let job = WatchFolderJob(identity: identity, sourceName: file.name, sourceDigest: file.digest,
                                         outputBookmark: outputBookmark, voice: configuration.voice, speed: configuration.speed,
                                         characterCount: file.characterCount, coverStyle: configuration.coverStyle)
                let destination = snapshotURL(job)
                do {
                    try await Task.detached(priority: .utility) {
                        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                        try file.data.write(to: destination, options: .atomic)
                    }.value
                } catch {
                    guard commitSnapshots() else { return }
                    throw error
                }
                staged.append(job)
                if staged.count == 32, !commitSnapshots() { return }
            }
            guard commitSnapshots() else { return }
            if !scan.notices.isEmpty { errorMessage = scan.notices.joined(separator: "\n") }
            if scan.notices.isEmpty { lastSuccessfulScan = now }
            if !isProcessing {
                status = scan.waitingForDownload ? "Waiting for iCloud to download text files…"
                    : pendingCount > 0 ? "\(pendingCount) text file(s) queued."
                    : "Watching for new or changed .txt files."
            }
        } catch {
            errorMessage = "The inbox could not be checked: \(error.localizedDescription)"
            status = "Waiting for folder access."
        }
    }

    /// The foreground and automatic views share an exclusive narration lane.
    /// Inspection can stay responsive while automatic narration is running.
    func processNextIfPossible() async {
        guard configuration.enabled, storageHealthy, !stopping, !isProcessing,
              manual?.busy != true, manual?.previewPlaying != true, engine.ready,
              !engine.busy, let job = jobs.first(where: { $0.state == .queued }) else { return }
        isProcessing = true; activeJobID = job.id; manual?.backgroundNarrationActive = true
        notifier?.prepare()
        let activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled],
                                                             reason: "Creating a queued audiobook")
        defer {
            ProcessInfo.processInfo.endActivity(activity)
            isProcessing = false; activeJobID = nil; manual?.backgroundNarrationActive = false
        }
        do {
            let source = snapshotURL(job)
            let artifact = artifactURL(job)
            var verifiedDigest = job.verifiedDigest
            let retained = job.verifiedDigest
            let reusable = await Task.detached(priority: .utility) {
                guard let retained, let digest = try? TextFileNames.digest(fileAt: artifact) else { return false }
                return digest == retained
            }.value
            if !reusable {
                let snapshotDigest = try await Task.detached(priority: .utility) {
                    try TextFileNames.digest(fileAt: source)
                }.value
                guard snapshotDigest == job.sourceDigest else { throw failure("The saved input changed. The source file has been preserved; add a new copy to the inbox.") }
                update(job.id) { $0.state = .converting; $0.message = nil; $0.verifiedDigest = nil }
                try persist()
                guard !stopping else { throw failure("Conversion interrupted by quitting.") }
                try await narrate(job, source: source, to: artifact)
                guard !stopping else { throw failure("Conversion interrupted by quitting.") }
                verifiedDigest = try await Task.detached(priority: .utility) {
                    try TextFileNames.digest(fileAt: artifact)
                }.value
                update(job.id) { $0.verifiedDigest = verifiedDigest }
                try persist()
            }
            guard !stopping else { throw failure("Conversion interrupted by quitting.") }
            guard let verifiedDigest else { throw failure("The completed audio could not be verified.") }
            update(job.id) { $0.state = .saving }
            try persist()
            let outputAccess = try FolderBookmarks.resolve(job.outputBookmark)
            defer { withExtendedLifetime(outputAccess) {} }
            let outputFolder = outputAccess.url
            let planned = jobs.first(where: { $0.id == job.id })?.plannedOutputName
            let sourceName = job.sourceName
            let destination = try await Task.detached(priority: .utility) {
                try Self.destination(in: outputFolder, sourceName: sourceName, planned: planned, digest: verifiedDigest)
            }.value
            update(job.id) { $0.plannedOutputName = destination.lastPathComponent }
            try persist() // Persist the destination before publishing so recovery can recognize its own output.
            try await Task.detached(priority: .utility) {
                if FileManager.default.fileExists(atPath: destination.path),
                   try TextFileNames.digest(fileAt: destination) == verifiedDigest { return }
                try SandboxDocuments.publish(artifact, to: destination, overwrite: false)
            }.value
            await AudiobookArtwork.applyFinderIcon(to: destination)
            update(job.id) { $0.state = .completed; $0.completedPath = destination.path; $0.message = nil }
            try persist()
            try? FileManager.default.removeItem(at: source.deletingLastPathComponent())
            try? FileManager.default.removeItem(at: artifact)
            status = "Ready: \(destination.lastPathComponent)"
            notifier?.post(NarrationNotice(title: "Audiobook ready",
                                           body: "\(destination.deletingPathExtension().lastPathComponent) is in your audio folder.",
                                           succeeded: true, automatic: true))
        } catch {
            let cancelled = (error as? NarrationFailure)?.cancelled == true
            let message = cancelled ? "Narration was cancelled. Retry this file when ready." : error.localizedDescription
            update(job.id) { $0.state = stopping ? .queued : .failed; $0.message = message }
            _ = saveOrStop()
            status = stopping ? "Queued for the next launch." : "\(job.sourceName) needs attention."
            if !stopping && !cancelled {
                notifier?.post(NarrationNotice(title: "Automatic narration needs attention",
                                               body: "\(job.sourceName) could not be turned into an audiobook. Open BookVoiced to retry.",
                                               succeeded: false, automatic: true))
            }
        }
    }

    /// Inspects an immutable snapshot and narrates it into the job's container artifact.
    private func narrate(_ job: WatchFolderJob, source: URL, to artifact: URL) async throws {
        let imported = try SandboxDocuments.importBook(source, into: engine.root)
        defer { try? FileManager.default.removeItem(at: imported.deletingLastPathComponent()) }
        let book = try await engine.inspect(imported)
        guard !stopping else { throw failure("Conversion interrupted by quitting.") }
        var cover: URL?
        if book.coverBase64 == nil {
            do {
                cover = try AudiobookArtwork.writeFallbackCover(
                    for: book, defaultTitle: source.deletingPathExtension().lastPathComponent,
                    style: job.coverStyle ?? .automatic, beside: imported).url
            } catch {
                throw failure("The audiobook cover could not be prepared: \(error.localizedDescription)")
            }
        }
        let staged = try await engine.convert(imported, voice: job.voice, speed: job.speed, ignoring: [], fallbackCover: cover)
        try FileManager.default.createDirectory(at: artifact.deletingLastPathComponent(), withIntermediateDirectories: true)
        _ = try FileManager.default.replaceItemAt(artifact, withItemAt: staged)
    }

    func retry(_ id: UUID) {
        guard jobs.contains(where: { $0.id == id && $0.state == .failed }) else { return }
        update(id) { $0.state = .queued; $0.message = nil }
        _ = saveOrStop()
    }

    func cancelActive() { engine.cancel() }

    func reveal(_ job: WatchFolderJob) {
        guard let path = job.completedPath else { return }
        do {
            let access = try FolderBookmarks.resolve(job.outputBookmark)
            withExtendedLifetime(access) { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
        } catch { errorMessage = error.localizedDescription }
    }

    func revealFolder(input: Bool) {
        guard let bookmark = input ? configuration.inputBookmark : configuration.outputBookmark else { return }
        do {
            let access = try FolderBookmarks.resolve(bookmark)
            _ = withExtendedLifetime(access) { NSWorkspace.shared.open(access.url) }
        } catch { errorMessage = error.localizedDescription }
    }

    private func snapshotURL(_ job: WatchFolderJob) -> URL {
        root.appendingPathComponent("Sources/\(job.id.uuidString)", isDirectory: true).appendingPathComponent(job.sourceName)
    }

    private func artifactURL(_ job: WatchFolderJob) -> URL {
        root.appendingPathComponent("Artifacts/\(job.id.uuidString).m4b")
    }

    private func update(_ id: UUID, _ body: (inout WatchFolderJob) -> Void) {
        guard let index = jobs.firstIndex(where: { $0.id == id }) else { return }
        body(&jobs[index])
    }

    private func persist() throws {
        // Never replace a history this version could not read; it holds deduplication and grants.
        guard storage != .unreadable else {
            throw failure("The automatic narration history could not be read, so it has not been changed.")
        }
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            let state = WatchFolderState(configuration: configuration, jobs: jobs)
            try encoder.encode(state).write(to: root.appendingPathComponent("state.json"), options: .atomic)
        } catch {
            storage = .writeFailed
            configuration.enabled = false
            throw error
        }
    }

    @discardableResult private func saveOrStop() -> Bool {
        do { try persist(); return true }
        catch {
            errorMessage = "Automatic narration paused because its history could not be saved: \(error.localizedDescription)"
            return false
        }
    }

    nonisolated static func destination(in folder: URL, sourceName: String, planned: String?, digest: String) throws -> URL {
        if let planned {
            let url = folder.appendingPathComponent(planned)
            if !FileManager.default.fileExists(atPath: url.path) { return url }
            if try TextFileNames.digest(fileAt: url) == digest { return url }
        }
        let title = URL(fileURLWithPath: sourceName).deletingPathExtension().lastPathComponent
        var number = 1
        while true {
            let suffix = number == 1 ? "" : " (\(number))"
            let url = folder.appendingPathComponent(title + suffix + ".m4b")
            if !FileManager.default.fileExists(atPath: url.path) { return url }
            number += 1
        }
    }

    private func failure(_ message: String) -> NSError {
        NSError(domain: "BookVoiced.AutomaticNarration", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
}
