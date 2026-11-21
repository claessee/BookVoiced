import AppKit
import AVFoundation
import Observation
import UniformTypeIdentifiers

/// The manual workspace: one book, its inspection, a sample, and a confirmed save.
/// Converter processes are owned by `NarrationEngine`; this type adds panels, alerts and status.
@MainActor
@Observable
final class BookVoicedModel {
    enum Operation: String { case idle, connecting, inspecting, previewing, converting, saving, cancelling }

    let engine: NarrationEngine
    private(set) var book: ConverterEvent? { didSet { coverImage = Self.image(from: book?.coverBase64) } }
    /// Decoded once per cover change rather than on every view update.
    private(set) var coverImage: NSImage?
    /// The whole book as one string, joined once per inspection.
    private(set) var fullText = ""
    /// Changes with each inspection, so text views reset only when the book changes.
    private(set) var bookRevision = UUID()
    private(set) var fallbackCoverStyle: FallbackCoverStyle = .automatic
    var sourceURL: URL?
    private(set) var sourceIsPastedText = false
    var outputURL: URL?
    var completedURL: URL?
    /// A verified audiobook that could not be saved; it can be saved again without narration.
    private(set) var pendingSave: URL?
    var selectedSection: Int?
    var ignoredSections: Set<Int> = []
    var voice = "" { didSet { if savesNarrationPreferences { preferences.set(voice, forKey: "narrationVoice") } } }
    var speed = 1.0 { didSet { if savesNarrationPreferences { preferences.set(speed, forKey: "narrationSpeed") } } }
    var backgroundNarrationActive = false
    var showTextEditor = false
    var showAutomaticNarration = false
    var operation: Operation = .idle
    var status = "Choose a book to begin." { didSet { statusDescribesPreview = false } }
    var errorMessage: String?
    var diagnostics = ""
    private(set) var contentNotices: [String] = []
    var showEngineSetup = false
    var previewReady = false
    var previewPlaying = false
    private(set) var previewText = ""
    private(set) var previewDuration = 0.0
    @ObservationIgnored private let player = SamplePlayer()
    @ObservationIgnored private var previewURL: URL?
    @ObservationIgnored private var statusDescribesPreview = false
    @ObservationIgnored private var pendingBook: URL?
    @ObservationIgnored private var pendingBookAccess: DocumentAccess?
    @ObservationIgnored private var importedBookURL: URL?
    @ObservationIgnored private var fallbackCoverURL: URL?
    @ObservationIgnored private var outputAccess: DocumentAccess?
    @ObservationIgnored private let preferences: UserDefaults
    @ObservationIgnored private let savesNarrationPreferences: Bool
    /// True when the Save panel already confirmed replacing the file at `outputURL`.
    @ObservationIgnored private var outputReplacementConfirmed = false
    /// Posts a notification when a conversion finishes; set by the app delegate.
    @ObservationIgnored weak var notifier: NarrationNotifying?

    var busy: Bool { operation != .idle }
    var engineRoot: URL { engine.root }
    var voices: [NarrationVoice] { engine.voices }
    var languages: [String] { engine.languages }
    var engineReady: Bool { engine.ready }
    var phase: String { engine.phase }
    var progress: Double? { engine.progress }
    var startedAt: Date? { engine.startedAt }
    var helperProcessID: Int32? { engine.processID }
    var sections: [BookSection] { book?.chapters ?? [] }
    var hasFallbackCover: Bool { book != nil && fallbackCoverURL != nil }
    var section: BookSection? { sections.first { $0.index == selectedSection } }
    var includedCharacterCount: Int { sections.filter { !ignoredSections.contains($0.index) }.reduce(0) { $0 + $1.charCount } }
    var canNarrate: Bool { !sections.isEmpty && sections.contains { !ignoredSections.contains($0.index) } && engineReady && !voice.isEmpty && !busy && !backgroundNarrationActive }
    /// Why the Create Audiobook button is unavailable, when the reason is not already visible elsewhere.
    var narrationBlockedReason: String? {
        guard book != nil, !busy else { return nil }
        if !sections.contains(where: { !ignoredSections.contains($0.index) }) { return "Include at least one section to create an audiobook." }
        if backgroundNarrationActive { return "Automatic narration is using the voice engine. You can create this audiobook when it finishes." }
        if !engineReady { return "The local voice engine is not connected." }
        if voice.isEmpty { return "Choose a voice to continue." }
        return nil
    }
    /// The latest converter message while it runs, otherwise the workspace status.
    var liveStatus: String {
        if busy, operation != .cancelling, operation != .saving, let message = engine.message { return message }
        return status
    }
    var languageName: String { Locale.current.localizedString(forLanguageCode: book?.language ?? "en") ?? book?.language ?? "English" }
    var languageNotice: String? {
        guard let language = book?.language,
              let code = language.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" }).first,
              !languages.contains(String(code)) else { return nil }
        return "This book is marked \(languageName). The current local voices speak English; narration of other languages may be inaccurate."
    }
    var notices: [String] { (book?.warnings ?? []) + (book?.excluded ?? []).map { "Excluded from narration: " + $0 } + contentNotices }

    init(root: URL = EngineConfiguration.defaultDataRoot, preferences: UserDefaults = .standard,
         autoConnect: Bool = true, savePreferences: Bool = true) {
        engine = NarrationEngine(root: root)
        self.preferences = preferences
        self.savesNarrationPreferences = savePreferences
        voice = preferences.string(forKey: "narrationVoice") ?? "bm_george"
        let savedSpeed = preferences.double(forKey: "narrationSpeed")
        speed = (0.5...2).contains(savedSpeed) ? savedSpeed : 1
        player.onFinish = { [weak self] in self?.previewPlaying = false }
        if autoConnect { connectEngine() }
    }

    // MARK: Engine

    func connectEngine() {
        guard !busy else { return }
        begin(.connecting, status: "Connecting the local engine…")
        Task {
            let connected = await engine.connect()
            operation = .idle
            if connected {
                if !voices.contains(where: { $0.id == voice }) {
                    voice = voices.first(where: { $0.id == "bm_george" })?.id ?? voices[0].id
                }
                showEngineSetup = false
                status = "Local engine connected. Open an EPUB, a text file, or paste text."
                if let pending = pendingBook {
                    pendingBook = nil
                    openBook(pending)
                    pendingBookAccess = nil
                }
            } else {
                errorMessage = engine.connectionError ?? "The local narration engine could not start."
                status = "The local engine is not available. Try connecting again."
                showEngineSetup = true
            }
        }
    }

    // MARK: Opening a book

    func chooseBook() {
        guard !busy else { return }
        let panel = NSOpenPanel()
        panel.title = "Choose an EPUB or text file"
        panel.message = "Open a DRM-free EPUB or a plain-text .txt file. Review the text before narration."
        panel.allowedContentTypes = [UTType(filenameExtension: "epub") ?? .data, .plainText]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            self?.openBook(url)
        }
    }

    func openBook(_ url: URL) {
        guard ["epub", "txt"].contains(url.pathExtension.lowercased()) else {
            errorMessage = "Choose an EPUB or a plain-text .txt file. PDF support is not included."
            return
        }
        if operation == .connecting { pendingBook = url; pendingBookAccess = DocumentAccess(url); return }
        guard !busy else { return }
        guard engineReady else { pendingBook = url; pendingBookAccess = DocumentAccess(url); showEngineSetup = true; return }
        let imported: URL
        do { imported = try SandboxDocuments.importBook(url, into: engineRoot) }
        catch { errorMessage = "The file could not be opened: \(error.localizedDescription)"; return }
        stopPreview()
        removeImportedBook()
        importedBookURL = imported
        fallbackCoverURL = nil
        fallbackCoverStyle = .automatic
        setBook(nil); sourceURL = url; sourceIsPastedText = false; completedURL = nil; selectedSection = nil; ignoredSections = []
        outputURL = nil; outputAccess = nil; pendingSave = nil; outputReplacementConfirmed = false
        contentNotices = []
        begin(.inspecting, status: "Reading your text…")
        Task {
            do {
                var inspected = try await engine.inspect(imported)
                contentNotices = engine.contentNotices
                if inspected.coverBase64 == nil {
                    do {
                        let cover = try AudiobookArtwork.writeFallbackCover(
                            for: inspected, defaultTitle: url.deletingPathExtension().lastPathComponent,
                            style: .automatic, beside: imported)
                        fallbackCoverURL = cover.url
                        inspected.coverBase64 = cover.data.base64EncodedString()
                    } catch {
                        throw NarrationFailure(message: "The audiobook cover could not be prepared: \(error.localizedDescription)")
                    }
                }
                setBook(inspected)
                selectedSection = sections.first?.index
                operation = .idle
                status = "Ready to narrate. Review the sections and choose a voice."
            } catch {
                operation = .idle
                setBook(nil)
                report(error)
            }
        }
    }

    /// Keep the displayed fallback and the file passed to the converter in sync.
    @discardableResult
    func setFallbackCoverStyle(_ style: FallbackCoverStyle) -> Bool {
        guard !busy, fallbackCoverURL != nil, let book, let importedBookURL else { return false }
        if style == fallbackCoverStyle { return true }
        do {
            let title = sourceURL?.deletingPathExtension().lastPathComponent ?? "Untitled text"
            let cover = try AudiobookArtwork.writeFallbackCover(for: book, defaultTitle: title, style: style, beside: importedBookURL)
            self.book?.coverBase64 = cover.data.base64EncodedString()
            fallbackCoverStyle = style
            if completedURL != nil {
                status = "Cover updated for your next audiobook. The saved file is unchanged."
            }
            return true
        } catch {
            errorMessage = "The audiobook cover could not be updated: \(error.localizedDescription)"
            return false
        }
    }

    @discardableResult
    func importText(_ text: String, title: String) -> Bool {
        guard !busy, engineReady else { return false }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            errorMessage = "Paste or type some text before continuing."
            return false
        }
        let directory = engineRoot.appendingPathComponent("drafts/\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let file = directory.appendingPathComponent(TextFileNames.safeTitle(title) + ".txt")
            try Data(text.utf8).write(to: file, options: .atomic)
            openBook(file)
            let imported = sourceURL == file
            if imported { sourceIsPastedText = true }
            return imported
        } catch {
            errorMessage = "The text could not be imported: \(error.localizedDescription)"
            return false
        }
    }

    func closeBook() {
        guard !busy else { return }
        stopPreview()
        removeImportedBook()
        setBook(nil); sourceURL = nil; sourceIsPastedText = false; selectedSection = nil; ignoredSections = []
        outputURL = nil; outputAccess = nil; completedURL = nil; pendingSave = nil; outputReplacementConfirmed = false
        pendingBook = nil; pendingBookAccess = nil; fallbackCoverURL = nil; fallbackCoverStyle = .automatic
        errorMessage = nil; diagnostics = ""; contentNotices = []
        status = "Choose a book to begin."
    }

    // MARK: Saving

    func chooseOutput() {
        guard let sourceURL, !busy else { return }
        guard let url = runSavePanel(suggesting: sourceURL) else { return }
        outputURL = url
        outputAccess = DocumentAccess(url)
        // NSSavePanel has already asked about replacing an existing file.
        outputReplacementConfirmed = FileManager.default.fileExists(atPath: url.path)
        completedURL = nil
        status = "Output location selected. Ready to create your audiobook."
    }

    func convert() {
        guard canNarrate, let sourceURL else { return }
        // Ask about the language before the Save panel, so a cancelled book never asks for a location.
        if let notice = languageNotice {
            let alert = NSAlert()
            alert.messageText = "Use an English voice for this book?"
            alert.informativeText = notice
            alert.addButton(withTitle: "Continue"); alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        if outputURL == nil { chooseOutput() }
        guard let outputURL else { return }
        let exists = FileManager.default.fileExists(atPath: outputURL.path)
        // Ask only when the Save panel did not, such as creating the same audiobook again.
        if exists && !outputReplacementConfirmed {
            let alert = NSAlert()
            alert.messageText = "Replace the existing audiobook?"
            alert.informativeText = "\(outputURL.lastPathComponent) will be replaced only after the new M4B passes verification."
            alert.addButton(withTitle: "Replace"); alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        convert(to: outputURL, epub: sourceURL, overwrite: exists)
    }

    // Used by integration tests as well as the confirmed native save workflow.
    func convert(to destination: URL, epub: URL, overwrite: Bool) {
        guard !busy, !backgroundNarrationActive, book != nil, let importedBookURL,
              epub.standardizedFileURL == sourceURL?.standardizedFileURL else { return }
        stopPreview(); completedURL = nil; outputURL = destination; contentNotices = []; pendingSave = nil
        begin(.converting, status: "Preparing your audiobook…")
        notifier?.prepare()
        let voice = voice, speed = speed, ignored = ignoredSections, cover = fallbackCoverURL
        Task {
            let activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled],
                                                                 reason: "Creating an audiobook")
            defer { ProcessInfo.processInfo.endActivity(activity) }
            do {
                let staged = try await engine.convert(importedBookURL, voice: voice, speed: speed,
                                                      ignoring: ignored, fallbackCover: cover)
                contentNotices = engine.contentNotices
                await publish(staged, to: destination, overwrite: overwrite)
            } catch {
                operation = .idle
                report(error)
                if (error as? NarrationFailure)?.cancelled != true {
                    notifier?.post(NarrationNotice(title: "Audiobook not finished",
                                                   body: "\(bookTitle) could not be narrated. Open BookVoiced for details.",
                                                   succeeded: false, automatic: false))
                }
            }
        }
    }

    /// Saves a verified audiobook whose earlier save failed, without narrating it again.
    func saveAgain() {
        guard let staged = pendingSave, !busy, let sourceURL else { return }
        guard let destination = runSavePanel(suggesting: sourceURL) else { return }
        outputURL = destination
        outputAccess = DocumentAccess(destination)
        errorMessage = nil
        operation = .saving
        // The Save panel has already confirmed replacing an existing file.
        Task { await publish(staged, to: destination, overwrite: true) }
    }

    private func publish(_ staged: URL, to destination: URL, overwrite: Bool) async {
        operation = .saving
        status = "Saving your verified audiobook…"
        let access = outputAccess?.url == destination ? outputAccess : DocumentAccess(destination)
        do {
            try await Task.detached(priority: .userInitiated) {
                try SandboxDocuments.publish(staged, to: destination, overwrite: overwrite)
            }.value
            await AudiobookArtwork.applyFinderIcon(to: destination)
            withExtendedLifetime(access) {}
            try? FileManager.default.removeItem(at: staged)
            pendingSave = nil
            completedURL = destination
            // The file now exists because of this save; creating it again asks before replacing it.
            outputReplacementConfirmed = false
            status = "Your audiobook is ready. Chapters and audio have been verified."
            notifier?.post(NarrationNotice(title: "Audiobook ready",
                                           body: "\(destination.deletingPathExtension().lastPathComponent) is saved and verified.",
                                           succeeded: true, automatic: false))
        } catch {
            pendingSave = staged
            errorMessage = "The verified audiobook could not be saved: \(error.localizedDescription) Use Save Again to choose a location; it will not be narrated again. It is retained at \(staged.path)."
            status = "Your audiobook is narrated and verified, but not saved yet."
            notifier?.post(NarrationNotice(title: "Audiobook not saved",
                                           body: "\(bookTitle) is narrated but could not be saved. Use Save Again in BookVoiced; it will not be narrated again.",
                                           succeeded: false, automatic: false))
        }
        operation = .idle
    }

    private func runSavePanel(suggesting source: URL) -> URL? {
        let panel = NSSavePanel()
        panel.title = "Save your audiobook"
        panel.allowedContentTypes = [UTType(filenameExtension: "m4b") ?? .audio]
        panel.nameFieldStringValue = outputURL?.lastPathComponent ?? source.deletingPathExtension().lastPathComponent + ".m4b"
        panel.directoryURL = outputURL?.deletingLastPathComponent() ?? (source.path.contains("/drafts/") ? nil : source.deletingLastPathComponent())
        panel.canCreateDirectories = true; panel.isExtensionHidden = false
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        return url.pathExtension.lowercased() == "m4b" ? url : url.appendingPathExtension("m4b")
    }

    // MARK: Sample

    func preview() {
        guard canNarrate, let importedBookURL, let section else { return }
        stopPreview()
        begin(.previewing, status: "Preparing a sample from section \(section.index)…")
        let voice = voice, speed = speed
        Task {
            do {
                let sample = try await engine.preview(importedBookURL, section: section.index, voice: voice, speed: speed)
                operation = .idle
                previewURL = sample.url
                do {
                    let duration = try player.load(sample.url)
                    previewText = sample.text
                    previewDuration = sample.duration ?? duration
                    previewReady = true
                    previewPlaying = player.play()
                    presentPreviewReady()
                    if !previewPlaying { errorMessage = "The sample was created but could not play. Check your audio output." }
                } catch {
                    errorMessage = "The sample was created but could not play: \(error.localizedDescription)"
                }
            } catch {
                operation = .idle
                report(error)
            }
        }
    }

    func togglePreview() {
        guard player.isLoaded else { preview(); return }
        if player.isPlaying { player.pause(); previewPlaying = false }
        else { previewPlaying = player.play() }
    }

    func presentPreviewReady() {
        status = "Preview ready · \(Int(previewDuration.rounded())) seconds from the selected section."
        statusDescribesPreview = true
    }

    func stopPreview() {
        if previewReady && statusDescribesPreview {
            if completedURL != nil {
                status = "Your audiobook is ready. Chapters and audio have been verified."
            } else if outputURL != nil {
                status = "Output location selected. Ready to create your audiobook."
            } else {
                status = "Ready to narrate. Review the sections and choose a voice."
            }
        }
        player.stop(); previewReady = false; previewPlaying = false; previewText = ""
        if let previewURL { try? FileManager.default.removeItem(at: previewURL) }
        previewURL = nil
    }

    // MARK: Cancellation and quitting

    func cancel() {
        guard busy, operation != .cancelling, operation != .saving else { return }
        operation = .cancelling; status = "Stopping safely…"
        engine.cancel()
    }

    func forceStop() { engine.forceStop() }

    func requestQuit() -> Bool {
        guard busy else { stopPreview(); return true }
        if operation == .saving {
            let alert = NSAlert()
            alert.messageText = "Your verified audiobook is being saved."
            alert.informativeText = "Please wait for saving to finish before quitting."
            alert.runModal()
            return false
        }
        let alert = NSAlert()
        alert.messageText = "Stop this task and quit BookVoiced?"
        alert.informativeText = "Completed speech chunks are kept for a matching conversion to resume."
        alert.addButton(withTitle: "Stop and Quit"); alert.addButton(withTitle: "Keep Working")
        return alert.runModal() == .alertFirstButtonReturn
    }

    @discardableResult
    func revealOutput() -> Bool {
        guard let completedURL, FileManager.default.fileExists(atPath: completedURL.path) else {
            errorMessage = "The audiobook has been moved or removed. Choose an output location and convert again."
            return false
        }
        NSWorkspace.shared.activateFileViewerSelecting([completedURL])
        return true
    }

    // MARK: Helpers

    private var bookTitle: String {
        if let title = book?.title, !title.isEmpty { return title }
        return sourceURL?.deletingPathExtension().lastPathComponent ?? "Your book"
    }

    private func setBook(_ value: ConverterEvent?) {
        book = value
        fullText = value?.chapters?.map { "\($0.index). \($0.title)\n\n\($0.text)" }.joined(separator: "\n\n────────\n\n") ?? ""
        bookRevision = UUID()
    }

    /// The imported copy and its fallback cover live in one container folder per book.
    private func removeImportedBook() {
        if let importedBookURL { try? FileManager.default.removeItem(at: importedBookURL.deletingLastPathComponent()) }
        importedBookURL = nil
    }

    private func begin(_ operation: Operation, status: String) {
        self.operation = operation; self.status = status
        errorMessage = nil; diagnostics = ""
    }

    private func report(_ error: Error) {
        let failure = error as? NarrationFailure
        diagnostics = failure?.diagnostic ?? ""
        if failure?.cancelled == true {
            status = "Cancelled. Saved speech chunks will be reused with the same book, voice, and speed."
            return
        }
        errorMessage = error.localizedDescription
        status = "Unable to finish. Review the message below and try again."
    }

    private static func image(from base64: String?) -> NSImage? {
        guard let base64, let data = Data(base64Encoded: base64) else { return nil }
        return NSImage(data: data)
    }
}

/// Sample playback, kept apart so the model needs no Objective-C delegate conformance.
@MainActor
final class SamplePlayer: NSObject, AVAudioPlayerDelegate {
    private var player: AVAudioPlayer?
    var onFinish: (() -> Void)?
    var isLoaded: Bool { player != nil }
    var isPlaying: Bool { player?.isPlaying == true }

    func load(_ url: URL) throws -> TimeInterval {
        let player = try AVAudioPlayer(contentsOf: url)
        player.delegate = self
        player.prepareToPlay()
        self.player = player
        return player.duration
    }

    func play() -> Bool {
        guard let player else { return false }
        if player.currentTime >= player.duration { player.currentTime = 0 }
        return player.play()
    }

    func pause() { player?.pause() }
    func stop() { player?.stop(); player = nil }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in self.onFinish?() }
    }

    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        Task { @MainActor in self.onFinish?() }
    }
}

/// What a finished narration reports, independent of how it is shown.
struct NarrationNotice: Equatable {
    let title: String
    let body: String
    let succeeded: Bool
    let automatic: Bool
}

@MainActor
protocol NarrationNotifying: AnyObject {
    /// Called when a conversion starts, while the user is likely present to answer the permission prompt.
    func prepare()
    func post(_ notice: NarrationNotice)
}
