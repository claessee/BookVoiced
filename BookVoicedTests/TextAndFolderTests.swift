import AppKit
import Darwin
import XCTest
@testable import BookVoiced

final class TextAndFolderTests: XCTestCase {
    @MainActor
    func testCloseBookPreservesActiveWork() {
        let model = BookVoicedModel(autoConnect: false, savePreferences: false)
        let input = URL(fileURLWithPath: "/tmp/book.epub")
        model.sourceURL = input
        model.operation = .converting
        model.closeBook()
        XCTAssertEqual(model.sourceURL, input)
        model.operation = .idle
        model.backgroundNarrationActive = true
        model.closeBook()
        XCTAssertNil(model.sourceURL)
        XCTAssertTrue(model.backgroundNarrationActive)
        XCTAssertEqual(model.status, "Choose a book to begin.")
    }

    @MainActor
    func testInvalidatingPreviewRestoresRelevantStatus() {
        let model = BookVoicedModel(autoConnect: false, savePreferences: false)
        model.previewReady = true
        model.presentPreviewReady()
        model.stopPreview()
        XCTAssertFalse(model.previewReady)
        XCTAssertEqual(model.status, "Ready to narrate. Review the sections and choose a voice.")

        model.outputURL = URL(fileURLWithPath: "/tmp/example.m4b")
        model.previewReady = true
        model.presentPreviewReady()
        model.stopPreview()
        XCTAssertEqual(model.status, "Output location selected. Ready to create your audiobook.")

        model.completedURL = model.outputURL
        model.previewReady = true
        model.presentPreviewReady()
        model.stopPreview()
        XCTAssertEqual(model.status, "Your audiobook is ready. Chapters and audio have been verified.")

        model.previewReady = true
        model.presentPreviewReady()
        model.status = "A different operation needs attention."
        model.stopPreview()
        XCTAssertEqual(model.status, "A different operation needs attention.")
    }

    private func temporaryRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("BookVoiced-text-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    func testScannerWaitsForStableFilesAndIgnoresOtherInputs() throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let text = root.appendingPathComponent("Article.TXT")
        try Data("First paragraph.".utf8).write(to: text)
        try Data("ignored".utf8).write(to: root.appendingPathComponent(".hidden.txt"))
        try Data("ignored".utf8).write(to: root.appendingPathComponent("report.pdf"))
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("link.txt"), withDestinationURL: text)
        let now = Date()
        let first = try TextFolderScanner.scan(root, previous: [:], now: now)
        XCTAssertTrue(first.files.isEmpty)
        XCTAssertEqual(first.observations.count, 1)
        try Data("First paragraph. This is still being saved.".utf8).write(to: text)
        let changed = try TextFolderScanner.scan(root, previous: first.observations, now: now.addingTimeInterval(4))
        XCTAssertTrue(changed.files.isEmpty, "A changing file must settle again")
        let ready = try TextFolderScanner.scan(root, previous: changed.observations, now: now.addingTimeInterval(8))
        XCTAssertEqual(ready.files.map(\.name), ["Article.TXT"])
        XCTAssertEqual(String(decoding: try XCTUnwrap(ready.files.first).data, as: UTF8.self), "First paragraph. This is still being saved.")
        let repeated = try TextFolderScanner.scan(root, previous: ready.observations, now: now.addingTimeInterval(20))
        XCTAssertTrue(repeated.files.isEmpty)
    }

    @MainActor
    func testQueuePersistsDeduplicatesAndSnapshotsChangedVersions() async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let inbox = root.appendingPathComponent("Inbox"), output = root.appendingPathComponent("Audio")
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let manual = BookVoicedModel(autoConnect: false, savePreferences: false)
        let monitor = WatchFolderService(manual: manual, dataRoot: root, connectWorker: false)
        try monitor.setFolder(inbox, input: true)
        try monitor.setFolder(output, input: false)
        monitor.setCoverStyle(.moss)
        monitor.setEnabled(true)
        let input = inbox.appendingPathComponent("Article.txt")
        try Data("Original text.".utf8).write(to: input)
        let now = Date()
        await monitor.scanOnce(now: now)
        await monitor.scanOnce(now: now.addingTimeInterval(4))
        XCTAssertEqual(monitor.jobs.count, 1, monitor.errorMessage ?? "Missing queued file")
        let first = try XCTUnwrap(monitor.jobs.first)
        XCTAssertEqual(first.characterCount, "Original text.".unicodeScalars.count)
        XCTAssertEqual(first.coverStyle, .moss)
        XCTAssertEqual(monitor.lastSuccessfulScan, now.addingTimeInterval(4))
        let snapshot = monitor.root.appendingPathComponent("Sources/\(first.id.uuidString)/Article.txt")
        monitor.setCoverStyle(.teal)
        try Data("Revised text, saved while the original is queued.".utf8).write(to: input)
        XCTAssertEqual(try String(contentsOf: snapshot, encoding: .utf8), "Original text.")
        await monitor.scanOnce(now: now.addingTimeInterval(5))
        await monitor.scanOnce(now: now.addingTimeInterval(9))
        XCTAssertEqual(monitor.jobs.count, 2)
        XCTAssertEqual(monitor.jobs.last?.coverStyle, .teal)
        let restored = WatchFolderService(manual: manual, dataRoot: root, connectWorker: false)
        XCTAssertTrue(restored.configuration.enabled)
        XCTAssertEqual(restored.jobs.count, 2)
        XCTAssertEqual(restored.jobs.first?.characterCount, first.characterCount)
        XCTAssertEqual(restored.jobs.first?.coverStyle, .moss)
        XCTAssertEqual(restored.configuration.coverStyle, .teal)
        await restored.scanOnce(now: now.addingTimeInterval(12))
        await restored.scanOnce(now: now.addingTimeInterval(16))
        XCTAssertEqual(restored.jobs.count, 2, "Relaunch must not duplicate an already queued source version")
    }

    @MainActor
    func testBatchScanPersistsEverySnapshotOnceAcrossRelaunch() async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let inbox = root.appendingPathComponent("Inbox"), output = root.appendingPathComponent("Audio")
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let manual = BookVoicedModel(autoConnect: false, savePreferences: false)
        let monitor = WatchFolderService(manual: manual, dataRoot: root, connectWorker: false)
        try monitor.setFolder(inbox, input: true)
        try monitor.setFolder(output, input: false)
        monitor.setEnabled(true)
        let names = (0..<67).map { "Story-\($0).txt" }.sorted()
        for name in names { try Data(name.utf8).write(to: inbox.appendingPathComponent(name)) }
        let now = Date()
        await monitor.scanOnce(now: now)
        await monitor.scanOnce(now: now.addingTimeInterval(4))
        XCTAssertEqual(monitor.jobs.map(\.sourceName), names)
        let restored = WatchFolderService(manual: manual, dataRoot: root, connectWorker: false)
        await restored.scanOnce(now: now.addingTimeInterval(5))
        await restored.scanOnce(now: now.addingTimeInterval(9))
        XCTAssertEqual(restored.jobs.map(\.id), monitor.jobs.map(\.id))
        for job in restored.jobs {
            let snapshot = restored.root.appendingPathComponent("Sources/\(job.id.uuidString)/\(job.sourceName)")
            XCTAssertEqual(try Data(contentsOf: snapshot), Data(job.sourceName.utf8))
        }
    }

    @MainActor
    func testRenewFolderGrantsWithPausedQueuedSnapshots() async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let inbox = root.appendingPathComponent("Inbox"), output = root.appendingPathComponent("Audio")
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let manual = BookVoicedModel(autoConnect: false, savePreferences: false)
        let monitor = WatchFolderService(manual: manual, dataRoot: root, connectWorker: false)
        try monitor.setFolder(inbox, input: true)
        try monitor.setFolder(output, input: false)
        monitor.setEnabled(true)
        try Data("Saved snapshot".utf8).write(to: inbox.appendingPathComponent("Note.txt"))
        let now = Date()
        await monitor.scanOnce(now: now)
        await monitor.scanOnce(now: now.addingTimeInterval(4))
        monitor.setEnabled(false)
        let job = try XCTUnwrap(monitor.jobs.first)
        let snapshot = monitor.root.appendingPathComponent("Sources/\(job.id.uuidString)/Note.txt")

        // Model expired grants in persisted state without relying on macOS bookmark expiry timing.
        let stateURL = monitor.root.appendingPathComponent("state.json")
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        var state = try decoder.decode(WatchFolderState.self, from: Data(contentsOf: stateURL))
        let expiredGrant = Data("expired bookmark".utf8)
        state.configuration.inputBookmark = expiredGrant
        state.configuration.outputBookmark = expiredGrant
        state.jobs[0].outputBookmark = expiredGrant
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(state).write(to: stateURL, options: .atomic)

        let restored = WatchFolderService(manual: manual, dataRoot: root, connectWorker: false)
        XCTAssertTrue(restored.canConfigure)
        try restored.setFolder(inbox, input: true)
        try restored.setFolder(output, input: false)
        let renewed = try XCTUnwrap(restored.configuration.outputBookmark)
        XCTAssertNotEqual(renewed, expiredGrant)
        XCTAssertEqual(restored.jobs.first?.outputBookmark, renewed)
        XCTAssertEqual(restored.jobs.first?.identity, job.identity)
        XCTAssertEqual(try String(contentsOf: snapshot, encoding: .utf8), "Saved snapshot")
        _ = try FolderBookmarks.resolve(renewed)
        let reloaded = WatchFolderService(manual: manual, dataRoot: root, connectWorker: false)
        XCTAssertEqual(reloaded.jobs.first?.outputBookmark, renewed)
        reloaded.setEnabled(true)
        await reloaded.scanOnce(now: now.addingTimeInterval(8))
        await reloaded.scanOnce(now: now.addingTimeInterval(12))
        XCTAssertEqual(reloaded.jobs.count, 1)
    }

    func testListeningEstimatesAndOlderQueueRecords() throws {
        XCTAssertEqual(NarrationEstimate.label(characters: 900, speed: 1), "1 min")
        XCTAssertEqual(NarrationEstimate.label(characters: 2700, speed: 1.5), "2 min")
        XCTAssertEqual(NarrationEstimate.label(characters: 100, speed: 1), "under 1 min")
        XCTAssertNil(NarrationEstimate.label(characters: 100, speed: 0))
        XCTAssertEqual(NarrationEstimate.characterCount(in: Data("A🙂".utf8)), 2)
        XCTAssertEqual(NarrationEstimate.characterCount(in: Data([0xFF, 0xFE, 0x41, 0x00])), 1)
        XCTAssertNil(NarrationEstimate.characterCount(in: Data([0xFF, 0xFF])))

        let oldJob = WatchFolderJob(identity: "old", sourceName: "Old.txt", sourceDigest: "digest",
                                    outputBookmark: Data(), voice: "bm_george", speed: 1)
        let encoded = try JSONEncoder().encode(oldJob)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        object.removeValue(forKey: "characterCount")
        object.removeValue(forKey: "coverStyle")
        let legacyData = try JSONSerialization.data(withJSONObject: object)
        let legacyJob = try JSONDecoder().decode(WatchFolderJob.self, from: legacyData)
        XCTAssertNil(legacyJob.characterCount)
        XCTAssertNil(legacyJob.coverStyle)
        let oldConfiguration = try JSONEncoder().encode(WatchFolderConfiguration())
        XCTAssertNil(try JSONDecoder().decode(WatchFolderConfiguration.self, from: oldConfiguration).coverStyle)
    }

    @MainActor
    func testFallbackArtworkUsesStableDistinctPalettes() throws {
        let titles = ["A", "C", "Morning note"]
        let covers = try titles.map { try AudiobookArtwork.png(title: $0) }
        XCTAssertEqual(covers[0], try AudiobookArtwork.png(title: titles[0]))
        let backgrounds = try covers.map { data -> String in
            let bitmap = try XCTUnwrap(NSBitmapImageRep(data: data))
            let color = try XCTUnwrap(bitmap.colorAt(x: 20, y: 20)?.usingColorSpace(.deviceRGB))
            return String(format: "%.3f,%.3f,%.3f", color.redComponent, color.greenComponent, color.blueComponent)
        }
        XCTAssertEqual(Set(backgrounds).count, 3, "The fallback styles should have visibly different backgrounds")
        let selected = try [FallbackCoverStyle.teal, .slate, .moss].map {
            try AudiobookArtwork.png(title: "The same title", style: $0)
        }
        XCTAssertEqual(Set(selected).count, 3, "A chosen style must change the cover for the same title")
    }

    func testInterruptedPublicationReusesItsPlannedOutputAndPreservesCollisions() throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let unrelated = root.appendingPathComponent("Article.m4b")
        try Data("an existing audiobook".utf8).write(to: unrelated)
        let bytes = Data("verified artifact".utf8)
        let digest = TextFileNames.digest(bytes)
        let next = try WatchFolderService.destination(in: root, sourceName: "Article.txt", planned: nil, digest: digest)
        XCTAssertEqual(next.lastPathComponent, "Article (2).m4b")
        try bytes.write(to: next)
        let recovered = try WatchFolderService.destination(in: root, sourceName: "Article.txt", planned: next.lastPathComponent, digest: digest)
        XCTAssertEqual(recovered, next)
        let collision = try WatchFolderService.destination(in: root, sourceName: "Article.txt", planned: "Article.m4b", digest: digest)
        XCTAssertEqual(collision.lastPathComponent, "Article (3).m4b")
        XCTAssertEqual(try Data(contentsOf: unrelated), Data("an existing audiobook".utf8))
    }

    @MainActor
    func testCorruptHistoryIsPreservedAndMonitoringStaysOff() throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let history = root.appendingPathComponent("AutomaticNarration/state.json")
        try FileManager.default.createDirectory(at: history.deletingLastPathComponent(), withIntermediateDirectories: true)
        let corrupt = Data("incomplete history".utf8)
        try corrupt.write(to: history)
        let monitor = WatchFolderService(manual: BookVoicedModel(autoConnect: false), dataRoot: root, connectWorker: false)
        XCTAssertFalse(monitor.canEnable)
        XCTAssertNotNil(monitor.errorMessage)
        XCTAssertEqual(try Data(contentsOf: history), corrupt)
        monitor.setVoice("af_heart")
        monitor.setSpeed(1.5)
        monitor.setCoverStyle(.slate)
        monitor.setEnabled(false)
        XCTAssertEqual(try Data(contentsOf: history), corrupt, "Settings changes must never replace an unreadable history")
    }

    @MainActor
    func testFailedSnapshotIsRetriedOnTheNextScan() async throws {
        let root = try temporaryRoot()
        let sources = root.appendingPathComponent("AutomaticNarration/Sources")
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: sources.path)
            try? FileManager.default.removeItem(at: root)
        }
        let inbox = root.appendingPathComponent("Inbox"), output = root.appendingPathComponent("Audio")
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let monitor = WatchFolderService(manual: BookVoicedModel(autoConnect: false, savePreferences: false),
                                         dataRoot: root, connectWorker: false)
        try monitor.setFolder(inbox, input: true)
        try monitor.setFolder(output, input: false)
        monitor.setEnabled(true)
        try Data("First".utf8).write(to: inbox.appendingPathComponent("A.txt"))
        try Data("Second".utf8).write(to: inbox.appendingPathComponent("B.txt"))
        try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: sources.path)
        let now = Date()
        await monitor.scanOnce(now: now)
        await monitor.scanOnce(now: now.addingTimeInterval(4))
        XCTAssertTrue(monitor.jobs.isEmpty)
        XCTAssertNotNil(monitor.errorMessage)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: sources.path)
        await monitor.scanOnce(now: now.addingTimeInterval(8))
        XCTAssertEqual(monitor.jobs.map(\.sourceName), ["A.txt", "B.txt"], "Files from a failed scan must be queued later")
    }

    @MainActor
    func testPastedTextInspectionAndRealM4BConversion() async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let model = BookVoicedModel(root: root, savePreferences: false)
        try await idle(model, seconds: 30)
        let text = "A short listening note.\n\nThe second paragraph is here, with café and naïve preserved."
        XCTAssertTrue(model.importText(text, title: "Morning / note"))
        try await idle(model, seconds: 30)
        XCTAssertNil(model.errorMessage)
        XCTAssertTrue(model.sourceIsPastedText)
        XCTAssertEqual(model.book?.title, "Morning note")
        XCTAssertEqual(model.sections.count, 1)
        XCTAssertEqual(model.sections.first?.text, text)
        XCTAssertTrue(model.hasFallbackCover)
        XCTAssertTrue(model.setFallbackCoverStyle(.slate))
        XCTAssertNil(model.narrationBlockedReason)
        model.ignoredSections = Set(model.sections.map(\.index))
        XCTAssertFalse(model.canNarrate)
        XCTAssertEqual(model.narrationBlockedReason, "Include at least one section to create an audiobook.")
        model.ignoredSections = []
        model.backgroundNarrationActive = true
        XCTAssertFalse(model.canNarrate)
        XCTAssertNotNil(model.narrationBlockedReason)
        model.backgroundNarrationActive = false
        XCTAssertTrue(model.canNarrate)
        let expectedCover = try XCTUnwrap(model.book?.coverBase64.flatMap { Data(base64Encoded: $0) })
        XCTAssertEqual(expectedCover, try AudiobookArtwork.png(title: "Morning note", style: .slate))
        let source = try XCTUnwrap(model.sourceURL)
        let output = root.appendingPathComponent("pasted.m4b")
        model.convert(to: output, epub: source, overwrite: false)
        try await idle(model, seconds: 120)
        XCTAssertNil(model.errorMessage)
        XCTAssertEqual(model.completedURL, output)
        XCTAssertGreaterThan(try Data(contentsOf: output).count, 1000)
        try await assertArtwork(in: output, expected: expectedCover)
        model.closeBook()
        XCTAssertFalse(model.sourceIsPastedText)
        XCTAssertNil(model.sourceURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: output.path))
    }

    @MainActor
    func testQuitStopsAutomaticConversionAndForegroundInspection() async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let inbox = root.appendingPathComponent("Inbox"), output = root.appendingPathComponent("Audio")
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let source = inbox.appendingPathComponent("Long.txt")
        try String(repeating: "A long sentence for automatic narration. ", count: 2000).write(to: source, atomically: true, encoding: .utf8)
        let foreground = root.appendingPathComponent("Inspection.txt")
        try String(repeating: "Foreground inspection text. ", count: 10000).write(to: foreground, atomically: true, encoding: .utf8)
        let manual = BookVoicedModel(root: root, savePreferences: false)
        let monitor = WatchFolderService(manual: manual, dataRoot: root)
        try await idle(manual, seconds: 30)
        let engineConnected = await monitor.engine.connect()
        XCTAssertTrue(engineConnected, monitor.engine.connectionError ?? "Automatic engine not ready")
        try monitor.setFolder(inbox, input: true)
        try monitor.setFolder(output, input: false)
        monitor.setEnabled(true)
        let now = Date()
        await monitor.scanOnce(now: now)
        await monitor.scanOnce(now: now.addingTimeInterval(4))
        let conversion = Task { await monitor.processNextIfPossible() }
        let deadline = Date().addingTimeInterval(30)
        while (monitor.engine.activity != .converting || monitor.engine.processID == nil) && Date() < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        let automaticPID = try XCTUnwrap(monitor.engine.processID)
        XCTAssertEqual(monitor.engine.activity, .converting)
        manual.openBook(foreground)
        while manual.helperProcessID == nil && manual.busy && Date() < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        let foregroundPID = try XCTUnwrap(manual.helperProcessID)
        XCTAssertEqual(manual.operation, .inspecting)
        let stopped = await BookVoicedDelegate.stopForQuit(model: manual, monitor: monitor)
        XCTAssertTrue(stopped)
        await conversion.value
        XCTAssertEqual(kill(automaticPID, 0), -1)
        XCTAssertEqual(kill(foregroundPID, 0), -1)
    }

    @MainActor
    func testWatchedTextCreatesRealAudioWithoutOverwritingAndRelaunchDoesNotDuplicate() async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let inbox = root.appendingPathComponent("Inbox"), output = root.appendingPathComponent("Audio")
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let existing = output.appendingPathComponent("Morning.m4b")
        let sentinel = Data("Keep this existing audiobook".utf8)
        try sentinel.write(to: existing)
        let source = inbox.appendingPathComponent("Morning.txt")
        let text = Data("Good morning. This text became an audiobook automatically.".utf8)
        try text.write(to: source)
        let manual = BookVoicedModel(root: root, savePreferences: false)
        let monitor = WatchFolderService(manual: manual, dataRoot: root)
        try await idle(manual, seconds: 30)
        let engineConnected = await monitor.engine.connect()
        XCTAssertTrue(engineConnected, monitor.engine.connectionError ?? "Automatic engine not ready")
        try monitor.setFolder(inbox, input: true)
        try monitor.setFolder(output, input: false)
        monitor.setCoverStyle(.moss)
        monitor.setEnabled(true)
        let now = Date()
        await monitor.scanOnce(now: now)
        await monitor.scanOnce(now: now.addingTimeInterval(4))
        monitor.setCoverStyle(.teal)
        let conversion = Task { await monitor.processNextIfPossible() }
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertTrue(manual.backgroundNarrationActive, "Automatic narration must reserve the voice engine")
        XCTAssertFalse(manual.canNarrate)
        await conversion.value
        XCTAssertFalse(manual.backgroundNarrationActive)
        XCTAssertEqual(monitor.jobs.first?.state, .completed, monitor.jobs.first?.message ?? "No completed job")
        XCTAssertEqual(try Data(contentsOf: source), text)
        XCTAssertEqual(try Data(contentsOf: existing), sentinel)
        let generated = output.appendingPathComponent("Morning (2).m4b")
        XCTAssertGreaterThan(try Data(contentsOf: generated).count, 1000)
        try await assertArtwork(in: generated, expected: AudiobookArtwork.png(title: "Morning", style: .moss))
        let restored = WatchFolderService(manual: manual, dataRoot: root, connectWorker: false)
        await restored.scanOnce(now: now.addingTimeInterval(10))
        await restored.scanOnce(now: now.addingTimeInterval(14))
        XCTAssertEqual(restored.jobs.count, 1)
        XCTAssertEqual(restored.pendingCount, 0)
    }

    @MainActor
    func testFailedPublicationRetriesVerifiedAudioWithoutNarratingAgain() async throws {
        let root = try temporaryRoot()
        let inbox = root.appendingPathComponent("Inbox"), output = root.appendingPathComponent("Audio")
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: output.path)
            try? FileManager.default.removeItem(at: root)
        }
        try Data("A short note for the publication recovery test.".utf8).write(to: inbox.appendingPathComponent("Recovery.txt"))
        let manual = BookVoicedModel(root: root, savePreferences: false)
        let monitor = WatchFolderService(manual: manual, dataRoot: root)
        try await idle(manual, seconds: 30)
        let engineConnected = await monitor.engine.connect()
        XCTAssertTrue(engineConnected, monitor.engine.connectionError ?? "Automatic engine not ready")
        try monitor.setFolder(inbox, input: true)
        try monitor.setFolder(output, input: false)
        monitor.setEnabled(true)
        await monitor.scanOnce()
        await monitor.scanOnce(now: Date().addingTimeInterval(4))
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: output.path)
        await monitor.processNextIfPossible()
        let failed = try XCTUnwrap(monitor.jobs.first)
        XCTAssertEqual(failed.state, .failed)
        XCTAssertNotNil(failed.verifiedDigest, failed.message ?? "Missing retained audio")
        let narrationStarted = monitor.engine.startedAt
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: output.path)
        monitor.retry(failed.id)
        await monitor.processNextIfPossible()
        XCTAssertEqual(monitor.jobs.first?.state, .completed, monitor.jobs.first?.message ?? "Retry failed")
        XCTAssertEqual(monitor.engine.startedAt, narrationStarted, "Publication retry must reuse verified audio")
        XCTAssertGreaterThan(try Data(contentsOf: output.appendingPathComponent("Recovery.m4b")).count, 1000)
        try await assertArtwork(in: output.appendingPathComponent("Recovery.m4b"))
    }

    @MainActor
    private func assertArtwork(in url: URL, expected: Data? = nil) async throws {
        let embedded = try await AudiobookArtwork.embeddedCover(in: url)
        let data = try XCTUnwrap(embedded, "The completed M4B must contain portable artwork")
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: data))
        XCTAssertEqual(bitmap.pixelsWide, 1200)
        XCTAssertEqual(bitmap.pixelsHigh, 1200)
        if let expected { XCTAssertEqual(data, expected, "The embedded cover must match the inspection preview") }
        var finderInfo = [UInt8](repeating: 0, count: 32)
        let count = getxattr(url.path, "com.apple.FinderInfo", &finderInfo, finderInfo.count, 0, 0)
        XCTAssertEqual(count, 32, "The published file must have Finder icon metadata")
        XCTAssertNotEqual(finderInfo[8] & 0x04, 0, "The Finder custom-icon flag must be set")
    }

    func testRecoveryQueuesOnlyInterruptedJobs() {
        let states: [WatchFolderJob.State] = [.queued, .converting, .saving, .completed, .failed]
        var saved = WatchFolderState(jobs: states.map { state in
            var job = WatchFolderJob(identity: UUID().uuidString, sourceName: "Article.txt", sourceDigest: "digest",
                                     outputBookmark: Data(), voice: "bm_george", speed: 1)
            job.state = state
            return job
        })
        saved.recoverInterruptedJobs()
        XCTAssertEqual(saved.jobs.map(\.state), [.queued, .queued, .queued, .completed, .failed])
    }

    @MainActor
    func testWorkspaceWindowReopensAndClosingKeepsAppAlive() async throws {
        let delegate = BookVoicedDelegate()
        try await idle(delegate.model, seconds: 30)
        delegate.showWindow(false)
        try await Task.sleep(for: .milliseconds(100))
        // A locked session has no key window. Inspect this delegate's workspace,
        // which is distinct from the test host's own BookVoiced window.
        let window = try XCTUnwrap(NSApp.windows.first { $0.delegate === delegate })
        XCTAssertTrue(window.isVisible)
        if NSApp.isActive { XCTAssertTrue(window.isKeyWindow) }
        XCTAssertEqual(window.title, "BookVoiced")
        let minimumFrame = window.frameRect(forContentRect: NSRect(origin: .zero, size: window.contentMinSize))
        XCTAssertEqual(minimumFrame.width, BookVoicedWindow.minimumSize.width)
        XCTAssertLessThanOrEqual(minimumFrame.height, 720, "Fits a 13-inch MacBook Air at its larger-text setting")
        XCTAssertEqual(NSApp.activationPolicy(), .regular, "An open workspace appears in the Dock and Cmd-Tab")
        window.close()
        XCTAssertFalse(window.isVisible)
        XCTAssertEqual(NSApp.activationPolicy(), .accessory, "Closing the workspace returns to a menu-bar app")
        XCTAssertFalse(delegate.applicationShouldTerminateAfterLastWindowClosed(NSApp))
        delegate.showWindow(true)
        XCTAssertTrue(window.isVisible)
        XCTAssertTrue(delegate.model.showAutomaticNarration)
        let root = try temporaryRoot()
        defer { window.close(); try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("Finder note.txt")
        try Data("Opened through the application document handler.".utf8).write(to: source)
        delegate.application(NSApp, open: [source])
        try await idle(delegate.model, seconds: 30)
        XCTAssertFalse(delegate.model.showAutomaticNarration)
        XCTAssertEqual(delegate.model.book?.title, "Finder note")
        await delegate.monitor.engine.connect()
    }

    @MainActor
    private func idle(_ model: BookVoicedModel, seconds: Double) async throws {
        let deadline = Date().addingTimeInterval(seconds)
        while model.busy && Date() < deadline { try await Task.sleep(for: .milliseconds(100)) }
        if model.busy { model.cancel(); XCTFail("Timed out: \(model.status)"); throw NSError(domain: "TextTests", code: 1) }
    }
}
