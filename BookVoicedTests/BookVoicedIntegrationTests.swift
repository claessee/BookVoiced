import XCTest
@testable import BookVoiced

final class BookVoicedIntegrationTests: XCTestCase {
    @MainActor
    func testStartupSharesCatalogWithoutLaunchingASecondHelper() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let manual = BookVoicedModel(root: root, savePreferences: false)
        let monitor = WatchFolderService(manual: manual, dataRoot: root)
        try await idle(manual, seconds: 30)
        let deadline = Date().addingTimeInterval(5)
        while !monitor.engine.ready && Date() < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(manual.engineReady)
        XCTAssertEqual(monitor.engine.voices, manual.voices)
        XCTAssertEqual(monitor.engine.languages, manual.languages)
        XCTAssertNil(monitor.engine.startedAt, "The automatic worker should reuse discovery")
        XCTAssertFalse(monitor.engine === manual.engine)
    }

    @MainActor
    func testIncludedEngineInspectionPreviewConversionAndReplacement() async throws {
        XCTAssertTrue(EngineConfiguration.hasBundledEngine, "Sandbox tests require the bundled engine")
        let input = try XCTUnwrap(Bundle.main.resourceURL?.appendingPathComponent("TestFixtures/covered-fixture.epub"))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("BookVoiced-sandbox-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let model = BookVoicedModel(root: root, savePreferences: false)
        try await idle(model, seconds: 30)
        XCTAssertTrue(model.engineReady, model.errorMessage ?? "Engine not ready")
        XCTAssertEqual(model.voices.count, 28)
        let launch = try EngineConfiguration(root: root).launch(["capabilities"])
        XCTAssertEqual(launch.environment["PATH"], "/usr/bin:/bin")
        XCTAssertNil(launch.environment["PYTHONPATH"])
        model.openBook(input)
        try await idle(model, seconds: 30)
        XCTAssertEqual(model.sections.map(\.title), ["Chapter 1", "Chapter 2"])
        XCTAssertNotNil(model.book?.coverBase64)
        XCTAssertFalse(model.hasFallbackCover, "Existing EPUB covers should not offer fallback styles")
        let originalCover = try XCTUnwrap(model.book?.coverBase64.flatMap { Data(base64Encoded: $0) })
        XCTAssertNil(model.outputURL, "An EPUB grant does not authorize a sibling output")
        model.voice = "bm_george"
        model.preview()
        try await idle(model, seconds: 90)
        XCTAssertTrue(model.previewReady, model.errorMessage ?? "Preview failed")
        XCTAssertTrue(model.previewPlaying)
        model.stopPreview()
        XCTAssertFalse(model.previewReady)
        XCTAssertFalse(model.status.contains("Preview ready"), "An invalidated sample must not remain ready in the status")
        let output = root.appendingPathComponent("story.m4b")
        model.convert(to: output, epub: input, overwrite: false)
        try await idle(model, seconds: 120)
        XCTAssertNil(model.errorMessage)
        XCTAssertEqual(model.completedURL, output)
        let embeddedCover = try await AudiobookArtwork.embeddedCover(in: output)
        XCTAssertEqual(embeddedCover, originalCover, "An EPUB's original cover must be preserved")
        // Apple Silicon Macs narrate on the GPU (MLX) inside the sandboxed helper; the CPU is only a fallback.
        let manifests = FileManager.default.enumerator(at: root.appendingPathComponent("jobs"), includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL }.filter { $0.lastPathComponent == "manifest.json" } ?? []
        let engines = try manifests.compactMap { url -> String? in
            (try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])?["engine"] as? String
        }
        XCTAssertEqual(engines, ["mlx-gpu"], "The sandboxed helper should narrate on the GPU")
        let original = try Data(contentsOf: output)
        XCTAssertGreaterThan(original.count, 1000)
        model.convert(to: output, epub: input, overwrite: false)
        try await idle(model, seconds: 120)
        XCTAssertNotNil(model.errorMessage)
        XCTAssertNil(model.completedURL)
        XCTAssertEqual(try Data(contentsOf: output), original, "Refused replacement must preserve the output")
        model.convert(to: output, epub: input, overwrite: true)
        try await idle(model, seconds: 120)
        XCTAssertNil(model.errorMessage)
        XCTAssertEqual(model.completedURL, output)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent(".venv").path))
        model.closeBook()
        XCTAssertNil(model.sourceURL)
        XCTAssertNil(model.book)
        XCTAssertNil(model.completedURL)
        XCTAssertTrue(model.engineReady)
        XCTAssertTrue(FileManager.default.fileExists(atPath: input.path), "Closing must preserve the original")
        XCTAssertTrue(FileManager.default.fileExists(atPath: output.path), "Closing must preserve the finished audiobook")
        model.openBook(input)
        try await idle(model, seconds: 30)
        XCTAssertEqual(model.sections.count, 2, "A book can be opened again after returning to the start")
    }

    @MainActor
    func testMalformedBookProducesStructuredError() async throws {
        let model = BookVoicedModel()
        try await idle(model, seconds: 30)
        let invalid = FileManager.default.temporaryDirectory.appendingPathComponent("invalid-\(UUID().uuidString).epub")
        try Data("not an epub".utf8).write(to: invalid)
        defer { try? FileManager.default.removeItem(at: invalid) }
        model.openBook(invalid)
        try await idle(model, seconds: 30)
        XCTAssertNil(model.book)
        XCTAssertTrue(model.errorMessage?.contains("valid EPUB ZIP archive") == true)
        XCTAssertFalse(model.canNarrate)
    }

    func testUnselectedEPUBIsDeniedByAppAndInheritedFFprobeSandbox() throws {
        let project = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let forbidden = project.appendingPathComponent("build/portable/covered-fixture.epub")
        if (try? Data(contentsOf: forbidden)) != nil {
            throw XCTSkip("Xcode injects a read-only / exception into XCTest hosts; the separately signed sandbox harness checks actual denial")
        }
        let process = Process()
        process.executableURL = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/Tools/ffprobe")
        process.arguments = ["-v", "error", forbidden.path]
        let errors = Pipe()
        process.standardError = errors
        try process.run()
        let diagnostic = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        XCTAssertNotEqual(process.terminationStatus, 0)
        XCTAssertTrue(diagnostic.contains("Operation not permitted"), diagnostic)
    }

    @MainActor
    private func idle(_ model: BookVoicedModel, seconds: Double) async throws {
        let deadline = Date().addingTimeInterval(seconds)
        while model.busy && Date() < deadline { try await Task.sleep(nanoseconds: 100_000_000) }
        XCTAssertFalse(model.busy, "Timed out: \(model.status)")
        if model.busy { model.cancel(); throw NSError(domain: "BookVoicedTests", code: 1) }
    }
}
