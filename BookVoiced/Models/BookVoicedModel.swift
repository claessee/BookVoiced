import AppKit
import AVFoundation
import Combine
import UniformTypeIdentifiers

@MainActor
final class BookVoicedModel: NSObject, ObservableObject, AVAudioPlayerDelegate {
    enum Operation: String { case idle, connecting, inspecting, previewing, converting, saving, cancelling }
    @Published var engineRoot: URL?
    @Published var usesBundledEngine = false
    @Published var voices: [NarrationVoice] = []
    @Published var languages: [String] = []
    @Published var book: ConverterEvent?
    @Published private(set) var fallbackCoverStyle: FallbackCoverStyle = .automatic
    @Published var sourceURL: URL?
    @Published private(set) var sourceIsPastedText = false
    @Published var outputURL: URL?
    @Published var completedURL: URL?
    @Published var selectedSection: Int?
    @Published var ignoredSections: Set<Int> = []
    @Published var voice = "" { didSet { if savesNarrationPreferences { preferences.set(voice, forKey: "narrationVoice") } } }
    @Published var speed = 1.0 { didSet { if savesNarrationPreferences { preferences.set(speed, forKey: "narrationSpeed") } } }
    @Published var backgroundNarrationActive = false
    @Published var showTextEditor = false
    @Published var showAutomaticNarration = false
    @Published var operation: Operation = .idle
    @Published var status = "Choose a book to begin."
    @Published var phase = ""
    @Published var progress: Double?
    @Published var errorMessage: String?
    @Published var diagnostics = ""
    @Published var contentNotices: [String] = []
    @Published var showEngineSetup = false
    @Published var previewReady = false
    @Published var previewPlaying = false
    @Published var previewText = ""
    @Published var previewDuration = 0.0
    @Published var startedAt: Date?
    private var session: ConverterSession?
    private var player: AVAudioPlayer?
    private var previewURL: URL?
    private var pendingBook: URL?
    private var terminalEvent: ConverterEvent?
    private var importedBookURL: URL?
    private var fallbackCoverURL: URL?
    private var pendingBookAccess: DocumentAccess?
    private var outputAccess: DocumentAccess?
    private let preferences: UserDefaults
    private let savesNarrationPreferences: Bool

    var busy: Bool { operation != .idle }
    var sections: [BookSection] { book?.chapters ?? [] }
    var hasFallbackCover: Bool { book != nil && fallbackCoverURL != nil }
    var section: BookSection? { sections.first { $0.index == selectedSection } }
    var engineReady: Bool { engineRoot != nil && !voices.isEmpty }
    var includedCharacterCount: Int { sections.filter { !ignoredSections.contains($0.index) }.reduce(0) { $0 + $1.charCount } }
    var canNarrate: Bool { !sections.isEmpty && sections.contains { !ignoredSections.contains($0.index) } && engineReady && !voice.isEmpty && !busy && !backgroundNarrationActive }
    var languageName: String { Locale.current.localizedString(forLanguageCode: book?.language ?? "en") ?? book?.language ?? "English" }
    var languageNotice: String? {
        guard let language = book?.language, !languages.contains(language.lowercased().components(separatedBy: "-")[0]) else { return nil }
        return "This book is marked \(languageName). The current local voices speak English; narration of other languages may be inaccurate."
    }
    var notices: [String] { (book?.warnings ?? []) + (book?.excluded ?? []).map { "Excluded from narration: " + $0 } + contentNotices }

    init(root: URL = EngineConfiguration.defaultDataRoot, preferences: UserDefaults = .standard,
         autoConnect: Bool = true, savePreferences: Bool = true) {
        self.preferences = preferences
        self.savesNarrationPreferences = savePreferences
        super.init()
        voice = preferences.string(forKey: "narrationVoice") ?? "bm_george"
        let savedSpeed = preferences.double(forKey: "narrationSpeed")
        speed = (0.5...2).contains(savedSpeed) ? savedSpeed : 1
        usesBundledEngine = true
        if autoConnect { connectEngine(root, bundled: true) }
    }

    func chooseBook() {
        guard !busy else { return }
        let panel = NSOpenPanel()
        panel.title = "Choose an EPUB or text file"
        panel.message = "Open a DRM-free EPUB or a plain-text .txt file. Review the text before narration."
        panel.allowedContentTypes = [UTType(filenameExtension: "epub") ?? .data, .plainText]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.begin { [weak self] response in
            let selectedURL = panel.url
            Task { @MainActor in
                if response == .OK, let url = selectedURL { self?.openBook(url) }
            }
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
        guard let engineRoot else { return }
        let imported: URL
        do { imported = try SandboxDocuments.importBook(url, into: engineRoot) }
        catch { errorMessage = "The file could not be opened: \(error.localizedDescription)"; return }
        stopPreview()
        if let previous = importedBookURL { try? FileManager.default.removeItem(at: previous.deletingLastPathComponent()) }
        importedBookURL = imported
        fallbackCoverURL = nil
        fallbackCoverStyle = .automatic
        book = nil; sourceURL = url; sourceIsPastedText = false; completedURL = nil; selectedSection = nil; ignoredSections = []
        outputURL = nil; outputAccess = nil
        contentNotices = []
        begin(.inspecting, status: "Reading your text…")
        launch(["inspect", imported.path, "--json"]) { [weak self] event in
            if event.event == "inspection" { self?.book = event }
        } finish: { [weak self] result in
            guard let self else { return }
            if result.status == 0, !self.sections.isEmpty {
                do {
                    if self.book?.coverBase64 == nil {
                        let cover = try AudiobookArtwork.png(title: self.book?.title ?? url.deletingPathExtension().lastPathComponent,
                                                             author: self.book?.author)
                        let coverURL = imported.deletingLastPathComponent().appendingPathComponent("fallback-cover.png")
                        try cover.write(to: coverURL, options: .atomic)
                        self.fallbackCoverURL = coverURL
                        self.book?.coverBase64 = cover.base64EncodedString()
                    }
                } catch {
                    self.book = nil
                    self.errorMessage = "The audiobook cover could not be prepared: \(error.localizedDescription)"
                    self.status = "Open the text again to retry."
                    return
                }
                self.selectedSection = self.sections.first?.index
                self.status = "Ready to narrate. Review the sections and choose a voice."
            } else if result.cancelled {
                self.book = nil
            } else {
                self.fail(result, fallback: "This file could not be read. Choose a DRM-free EPUB or a plain-text .txt file.")
                self.book = nil
            }
        }
    }

    /// Keep the displayed fallback and the file passed to the converter in sync.
    @discardableResult
    func setFallbackCoverStyle(_ style: FallbackCoverStyle) -> Bool {
        guard !busy, let coverURL = fallbackCoverURL, let book else { return false }
        if style == fallbackCoverStyle { return true }
        do {
            let title = book.title ?? sourceURL?.deletingPathExtension().lastPathComponent ?? "Untitled text"
            let cover = try AudiobookArtwork.png(title: title, author: book.author, style: style)
            try cover.write(to: coverURL, options: .atomic)
            self.book?.coverBase64 = cover.base64EncodedString()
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
        guard !busy, engineReady, let engineRoot else { return false }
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
        book = nil; sourceURL = nil; sourceIsPastedText = false; selectedSection = nil
        outputURL = nil; outputAccess = nil; completedURL = nil
        pendingBook = nil; pendingBookAccess = nil; fallbackCoverURL = nil
        errorMessage = nil; diagnostics = ""; contentNotices = []
        progress = nil; phase = ""; startedAt = nil; terminalEvent = nil
        status = "Choose a book to begin."
    }

    func chooseEngine() {
        guard !busy else { return }
        let panel = NSOpenPanel()
        panel.title = "Connect the local engine"
        panel.message = "Select the epub-to-m4b folder containing your prepared .venv, models, and saved jobs."
        panel.canChooseFiles = false; panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.begin { [weak self] response in
            let selectedURL = panel.url
            Task { @MainActor in
                if response == .OK, let url = selectedURL { self?.connectEngine(url) }
            }
        }
    }

    func connectEngine(_ root: URL, bundled: Bool = false) {
        guard !busy else { return }
        engineRoot = root
        usesBundledEngine = bundled
        voices = []; languages = []
        begin(.connecting, status: "Connecting the local engine…")
        launch(["capabilities"]) { [weak self] event in
            guard event.event == "capabilities" else { return }
            self?.voices = event.voices ?? []
            self?.languages = event.languages ?? []
        } finish: { [weak self] result in
            guard let self else { return }
            if result.status == 0, !self.voices.isEmpty {
                if !bundled { UserDefaults.standard.set(root.path, forKey: "engineRoot") }
                if !self.voices.contains(where: { $0.id == self.voice }) { self.voice = self.voices.first(where: { $0.id == "bm_george" })?.id ?? self.voices[0].id }
                self.showEngineSetup = false
                self.status = "Local engine connected. Open an EPUB, a text file, or paste text."
                if let pending = self.pendingBook {
                    self.pendingBook = nil
                    self.openBook(pending)
                    self.pendingBookAccess = nil
                }
            } else if !result.cancelled {
                self.fail(result, fallback: "The selected folder could not connect to the local engine.")
                self.showEngineSetup = true
            }
        }
    }

    func chooseOutput() {
        guard let sourceURL, !busy else { return }
        let panel = NSSavePanel()
        panel.title = "Save your audiobook"
        panel.allowedContentTypes = [UTType(filenameExtension: "m4b") ?? .audio]
        panel.nameFieldStringValue = outputURL?.lastPathComponent ?? sourceURL.deletingPathExtension().lastPathComponent + ".m4b"
        panel.directoryURL = outputURL?.deletingLastPathComponent() ?? (sourceURL.path.contains("/drafts/") ? nil : sourceURL.deletingLastPathComponent())
        panel.canCreateDirectories = true; panel.isExtensionHidden = false
        // NSSavePanel runs its native modal event loop; conversion remains off-main.
        guard panel.runModal() == .OK, let url = panel.url else { return }
        outputURL = url.pathExtension.lowercased() == "m4b" ? url : url.appendingPathExtension("m4b")
        outputAccess = DocumentAccess(outputURL!)
        completedURL = nil
        status = "Output location selected. Ready to create your audiobook."
    }

    func convert() {
        guard canNarrate, let sourceURL else { return }
        if outputURL == nil { chooseOutput() }
        guard let outputURL else { return }
        var overwrite = false
        if let notice = languageNotice {
            let alert = NSAlert()
            alert.messageText = "Use an English voice for this book?"
            alert.informativeText = notice
            alert.addButton(withTitle: "Continue"); alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        if FileManager.default.fileExists(atPath: outputURL.path) {
            let alert = NSAlert()
            alert.messageText = "Replace the existing audiobook?"
            alert.informativeText = "\(outputURL.lastPathComponent) will be replaced only after the new M4B passes verification."
            alert.addButton(withTitle: "Replace on Success"); alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            overwrite = true
        }
        convert(to: outputURL, epub: sourceURL, overwrite: overwrite)
    }

    // Used by integration tests as well as the confirmed native save workflow.
    func convert(to destination: URL, epub: URL, overwrite: Bool) {
        guard !busy, !backgroundNarrationActive, book != nil, let importedBookURL, let engineRoot,
              epub.standardizedFileURL == sourceURL?.standardizedFileURL else { return }
        stopPreview(); completedURL = nil; outputURL = destination; contentNotices = []
        begin(.converting, status: "Preparing your audiobook…")
        let staged = engineRoot.appendingPathComponent("jobs/exports/\(UUID().uuidString).m4b")
        var arguments = ["convert", importedBookURL.path, "--output", staged.path, "--voice", voice,
                         "--speed", String(speed), "--yes", "--json-progress"]
        for index in ignoredSections.sorted() { arguments += ["--ignore-section", String(index)] }
        if let fallbackCoverURL { arguments += ["--fallback-cover", fallbackCoverURL.path] }
        if overwrite { arguments.append("--overwrite") }
        launch(arguments) { [weak self] event in
            if event.event == "complete" { self?.terminalEvent = event }
        } finish: { [weak self] result in
            guard let self else { return }
            if result.status == 0, self.terminalEvent?.event == "complete",
               self.terminalEvent?.path.map({ URL(fileURLWithPath: $0).resolvingSymlinksInPath() }) == staged.resolvingSymlinksInPath(),
               FileManager.default.fileExists(atPath: staged.path) {
                self.operation = .saving
                self.status = "Saving your verified audiobook…"
                let access = self.outputAccess ?? DocumentAccess(destination)
                Task {
                    do {
                        try await Task.detached(priority: .userInitiated) {
                            try SandboxDocuments.publish(staged, to: destination, overwrite: overwrite)
                        }.value
                        await AudiobookArtwork.applyFinderIcon(to: destination)
                        withExtendedLifetime(access) {}
                        try? FileManager.default.removeItem(at: staged)
                        self.completedURL = destination
                        self.progress = 1; self.phase = "complete"
                        self.status = "Your audiobook is ready. Chapters and audio have been verified."
                    } catch {
                        self.errorMessage = "The verified audiobook could not be saved: \(error.localizedDescription) It is retained at \(staged.path)."
                        self.status = "Choose an output location and try saving again."
                        self.progress = nil
                    }
                    self.operation = .idle
                }
            } else if !result.cancelled {
                self.fail(result, fallback: "Conversion did not finish. No unverified audiobook was published.")
            }
        }
    }

    func preview() {
        guard canNarrate, let importedBookURL, let section, let engineRoot else { return }
        stopPreview()
        let output = engineRoot.appendingPathComponent("jobs/previews/bookvoiced-\(UUID().uuidString).wav")
        previewURL = output
        begin(.previewing, status: "Preparing a sample from section \(section.index)…")
        launch(["preview", importedBookURL.path, "--chapter", String(section.index), "--voice", voice,
                "--speed", String(speed), "--output", output.path, "--json-progress"]) { [weak self] event in
            if event.event == "preview_ready" { self?.terminalEvent = event }
        } finish: { [weak self] result in
            guard let self else { return }
            if result.status == 0, let event = self.terminalEvent, event.event == "preview_ready", let path = event.path {
                do {
                    let player = try AVAudioPlayer(contentsOf: URL(fileURLWithPath: path))
                    self.player = player; player.delegate = self; player.prepareToPlay()
                    self.previewText = event.text ?? ""
                    self.previewDuration = event.durationSeconds ?? player.duration
                    self.previewReady = true
                    self.previewPlaying = player.play()
                    self.status = "Preview ready · \(Int(self.previewDuration.rounded())) seconds from the selected section."
                } catch {
                    self.errorMessage = "The sample was created but could not play: \(error.localizedDescription)"
                }
            } else if !result.cancelled {
                self.fail(result, fallback: "The voice sample could not be created.")
            }
        }
    }

    func togglePreview() {
        guard let player else { preview(); return }
        if player.isPlaying { player.pause(); previewPlaying = false }
        else {
            if player.currentTime >= player.duration { player.currentTime = 0 }
            previewPlaying = player.play()
        }
    }

    func stopPreview() {
        if previewReady && status.hasPrefix("Preview ready ·") {
            if completedURL != nil {
                status = "Your audiobook is ready. Chapters and audio have been verified."
            } else if outputURL != nil {
                status = "Output location selected. Ready to create your audiobook."
            } else {
                status = "Ready to narrate. Review the sections and choose a voice."
            }
        }
        player?.stop(); player = nil; previewReady = false; previewPlaying = false; previewText = ""
        if let previewURL { try? FileManager.default.removeItem(at: previewURL) }
        previewURL = nil
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor [weak self] in self?.previewPlaying = false }
    }

    func cancel() {
        guard busy, operation != .cancelling, operation != .saving else { return }
        operation = .cancelling; status = "Stopping safely…"; progress = nil
        session?.cancel()
    }

    var helperProcessID: Int32? { session?.processID }

    func forceStop() { session?.forceStop() }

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

    private func begin(_ operation: Operation, status: String) {
        self.operation = operation; self.status = status; progress = nil; phase = ""
        errorMessage = nil; diagnostics = ""; terminalEvent = nil; startedAt = Date()
    }

    private func launch(_ arguments: [String], onEvent: @escaping (ConverterEvent) -> Void,
                        finish: @escaping (ProcessResult) -> Void) {
        do {
            guard let engineRoot else { throw EngineError.missingPython }
            let specification = try EngineConfiguration(root: engineRoot, useBundled: usesBundledEngine).launch(arguments)
            let runner = ConverterSession(); session = runner
            runner.start(specification, onEvent: { [weak self] event in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.consume(event); onEvent(event)
                }
            }, onFinish: { [weak self] result in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.session = nil; self.operation = .idle
                    self.diagnostics = result.diagnostic
                    if result.cancelled {
                        self.progress = nil
                        self.status = "Cancelled. Saved speech chunks will be reused with the same book, voice, and speed."
                    }
                    finish(result)
                }
            })
        } catch {
            operation = .idle; session = nil
            errorMessage = error.localizedDescription
            finish(ProcessResult(status: -1, diagnostic: error.localizedDescription, cancelled: false))
        }
    }

    private func consume(_ event: ConverterEvent) {
        if event.event == "error" { errorMessage = event.message ?? "The converter reported an error." }
        if event.event == "content_notice", let message = event.message { contentNotices.append(message) }
        guard event.event == "progress", operation != .cancelling else { return }
        if let message = event.message { status = message }
        phase = event.phase ?? ""
        progress = nil
        if let current = event.current, let total = event.total, total > 0 {
            progress = min(max(current / total, 0), 1)
        }
    }

    private func fail(_ result: ProcessResult, fallback: String) {
        progress = nil
        if errorMessage == nil { errorMessage = result.diagnostic.isEmpty ? fallback : result.diagnostic }
        status = "Unable to finish. Review the message below and try again."
    }
}
