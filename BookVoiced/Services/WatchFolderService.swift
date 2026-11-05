import AppKit
import Combine
import Foundation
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
final class WatchFolderService: ObservableObject {
    @Published private(set) var configuration = WatchFolderConfiguration()
    @Published private(set) var jobs: [WatchFolderJob] = []
    @Published private(set) var isProcessing = false
    @Published private(set) var isScanning = false
    @Published private(set) var lastSuccessfulScan: Date?
    @Published private(set) var status = "Choose an inbox and audio folder to begin."
    @Published var errorMessage: String?
    @Published private(set) var activeJobID: UUID?
    @Published private(set) var launchAtLogin = false
    @Published private(set) var loginNeedsApproval = false
    let worker: BookVoicedModel
    let root: URL
    private weak var manual: BookVoicedModel?
    private var loop: Task<Void, Never>?
    private var workerChanges: AnyCancellable?
    private var wakeObserver: NSObjectProtocol?
    private var observations: [String: TextFileObservation] = [:]
    private var stopping = false
    private var storageHealthy = true

    var pendingCount: Int { jobs.filter { [.queued, .converting, .saving].contains($0.state) }.count }
    var failedCount: Int { jobs.filter { $0.state == .failed }.count }
    var canConfigure: Bool { storageHealthy && !isProcessing && !isScanning }
    var canEnable: Bool { configuration.configured && storageHealthy }
    var activeJob: WatchFolderJob? { jobs.first { $0.id == activeJobID } }
    var menuStatus: String {
        if let activeJob { return "Narrating \(activeJob.sourceName)" }
        if !storageHealthy { return "Automatic narration needs attention" }
        if configuration.enabled { return "Watching for text · \(pendingCount) queued" }
        return configuration.configured ? "Automatic narration paused" : "Automatic narration not configured"
    }

    init(manual: BookVoicedModel, dataRoot: URL = EngineConfiguration.defaultDataRoot, connectWorker: Bool = true) {
        self.manual = manual
        root = dataRoot.appendingPathComponent("AutomaticNarration", isDirectory: true)
        worker = BookVoicedModel(root: dataRoot, autoConnect: connectWorker, savePreferences: false)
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
                storageHealthy = false
                errorMessage = "The automatic narration history could not be read. It has been preserved. \(error.localizedDescription)"
                status = "Automatic narration needs attention."
            }
        }
        workerChanges = worker.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        refreshLoginStatus()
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
        worker.cancel()
    }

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
        guard !enabled || canEnable else { return }
        configuration.enabled = enabled
        if saveOrStop() {
            errorMessage = nil
            status = enabled ? "Watching for text files…" : "Paused. The current conversion will finish."
        }
    }

    func setVoice(_ voice: String) { configuration.voice = voice; _ = saveOrStop() }
    func setSpeed(_ speed: Double) { configuration.speed = min(max(speed, 0.5), 2); _ = saveOrStop() }
    func setCoverStyle(_ style: FallbackCoverStyle) {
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
            observations = scan.observations
            for file in scan.files {
                let identity = TextFileNames.digest(Data((folder.standardizedFileURL.path + "/" + file.name + "\u{0}" + file.digest).utf8))
                guard !jobs.contains(where: { $0.identity == identity }) else { continue }
                let job = WatchFolderJob(identity: identity, sourceName: file.name, sourceDigest: file.digest,
                                         outputBookmark: outputBookmark, voice: configuration.voice, speed: configuration.speed,
                                         characterCount: file.characterCount, coverStyle: configuration.coverStyle)
                let destination = snapshotURL(job)
                try await Task.detached(priority: .utility) {
                    try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try file.data.write(to: destination, options: .atomic)
                }.value
                jobs.append(job)
                guard saveOrStop() else { return }
            }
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
              manual?.busy != true, manual?.previewPlaying != true, worker.engineReady,
              !worker.busy, let job = jobs.first(where: { $0.state == .queued }) else { return }
        isProcessing = true; activeJobID = job.id; manual?.backgroundNarrationActive = true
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
            let reusable = await Task.detached(priority: .utility) {
                if let verifiedDigest, let data = try? Data(contentsOf: artifact) {
                    return TextFileNames.digest(data) == verifiedDigest
                }
                return false
            }.value
            if !reusable {
                let snapshotDigest = try await Task.detached(priority: .utility) {
                    TextFileNames.digest(try Data(contentsOf: source))
                }.value
                guard snapshotDigest == job.sourceDigest else { throw failure("The saved input changed. The source file has been preserved; add a new copy to the inbox.") }
                update(job.id) { $0.state = .converting; $0.message = nil; $0.verifiedDigest = nil }
                try persist()
                guard !stopping else { throw failure("Conversion interrupted by quitting.") }
                worker.openBook(source)
                await waitForWorker()
                guard !stopping else { throw failure("Conversion interrupted by quitting.") }
                guard worker.book != nil, worker.sourceURL == source, worker.errorMessage == nil else {
                    throw failure(worker.errorMessage ?? "The text could not be inspected.")
                }
                guard worker.setFallbackCoverStyle(job.coverStyle ?? .automatic) else {
                    throw failure(worker.errorMessage ?? "The audiobook cover could not be prepared.")
                }
                try FileManager.default.createDirectory(at: artifact.deletingLastPathComponent(), withIntermediateDirectories: true)
                worker.voice = job.voice; worker.speed = job.speed
                worker.convert(to: artifact, epub: source, overwrite: true)
                await waitForWorker()
                guard worker.completedURL == artifact else { throw failure(worker.errorMessage ?? "Narration was cancelled. Retry this file when ready.") }
                verifiedDigest = try await Task.detached(priority: .utility) {
                    TextFileNames.digest(try Data(contentsOf: artifact))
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
            let destination = try await Task.detached(priority: .utility) {
                try Self.destination(in: outputFolder, sourceName: job.sourceName, planned: planned, digest: verifiedDigest)
            }.value
            update(job.id) { $0.plannedOutputName = destination.lastPathComponent }
            try persist() // Persist the destination before publishing so recovery can recognize its own output.
            try await Task.detached(priority: .utility) {
                if FileManager.default.fileExists(atPath: destination.path),
                   TextFileNames.digest(try Data(contentsOf: destination)) == verifiedDigest { return }
                try SandboxDocuments.publish(artifact, to: destination, overwrite: false)
            }.value
            await AudiobookArtwork.applyFinderIcon(to: destination)
            update(job.id) { $0.state = .completed; $0.completedPath = destination.path; $0.message = nil }
            try persist()
            try? FileManager.default.removeItem(at: source.deletingLastPathComponent())
            try? FileManager.default.removeItem(at: artifact)
            status = "Ready: \(destination.lastPathComponent)"
        } catch {
            update(job.id) { $0.state = stopping ? .queued : .failed; $0.message = error.localizedDescription }
            _ = saveOrStop()
            status = stopping ? "Queued for the next launch." : "\(job.sourceName) needs attention."
        }
    }

    func retry(_ id: UUID) {
        guard jobs.contains(where: { $0.id == id && $0.state == .failed }) else { return }
        update(id) { $0.state = .queued; $0.message = nil }
        _ = saveOrStop()
    }

    func cancelActive() { worker.cancel() }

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

    private func waitForWorker() async {
        while worker.busy { try? await Task.sleep(for: .milliseconds(100)) }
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
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            let state = WatchFolderState(configuration: configuration, jobs: jobs)
            try encoder.encode(state).write(to: root.appendingPathComponent("state.json"), options: .atomic)
        } catch {
            storageHealthy = false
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
            if TextFileNames.digest(try Data(contentsOf: url)) == digest { return url }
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
