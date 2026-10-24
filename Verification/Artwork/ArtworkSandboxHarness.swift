import AppKit
import Darwin

@main
struct SandboxHarness {
    @MainActor
    static func main() async {
        do {
            let project = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            let forbidden = project.appendingPathComponent("build/portable/covered-fixture.epub")
            try require((try? Data(contentsOf: forbidden)) == nil, "unselected EPUB denied to app")
            let probe = Process()
            probe.executableURL = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/Tools/ffprobe")
            probe.arguments = ["-v", "error", forbidden.path]
            let errors = Pipe(); probe.standardError = errors
            try probe.run()
            let diagnostic = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            probe.waitUntilExit()
            try require(probe.terminationStatus != 0 && diagnostic.contains("Operation not permitted"), "unselected EPUB denied to inherited ffprobe: \(diagnostic.trimmingCharacters(in: .whitespacesAndNewlines))")
            let model = BookVoicedModel()
            try await idle(model)
            try require(model.engineReady && model.voices.count == 28, "bundled capabilities: 28 voices")
            let input = Bundle.main.resourceURL!.appendingPathComponent("TestFixtures/covered-fixture.epub")
            model.openBook(input)
            try await idle(model)
            try require(model.sections.count == 2 && model.book?.coverBase64 != nil, "EPUB inspection: two chapters and cover")
            try require(model.outputURL == nil, "explicit output selection required")
            model.voice = "bm_george"
            model.preview()
            try await idle(model)
            try require(model.previewReady && model.previewPlaying, "sandboxed synthesis and AVAudioPlayer preview")
            model.stopPreview()
            let output = EngineConfiguration.defaultDataRoot.appendingPathComponent("harness-output.m4b")
            try? FileManager.default.removeItem(at: output)
            model.convert(to: output, epub: input, overwrite: false)
            try await idle(model)
            try require(model.completedURL == output, "verified conversion published in container")
            let original = try Data(contentsOf: output)
            model.convert(to: output, epub: input, overwrite: false)
            try await idle(model)
            try require(model.completedURL == nil && model.errorMessage != nil && (try Data(contentsOf: output)) == original, "unapproved overwrite refused and original preserved")
            model.convert(to: output, epub: input, overwrite: true)
            try await idle(model)
            try require(model.completedURL == output, "confirmed replacement published")
            model.preview()
            let cancellationDeadline = Date().addingTimeInterval(15)
            while model.busy && model.phase.isEmpty && Date() < cancellationDeadline {
                try await Task.sleep(nanoseconds: 50_000_000)
            }
            try require(model.busy && !model.phase.isEmpty, "bundled narration reached progress before cancellation")
            model.cancel()
            try await idle(model)
            try require(model.status.hasPrefix("Cancelled"), "bundled narration cancellation completed")
            try require(model.importText("A short note with its own automatic cover.", title: "Sandbox artwork"), "plain text imported in sandbox")
            try await idle(model)
            let expectedCover = Data(base64Encoded: model.book?.coverBase64 ?? "")
            try require(expectedCover != nil, "fallback artwork rendered during text inspection")
            let textOutput = EngineConfiguration.defaultDataRoot.appendingPathComponent("artwork-output.m4b")
            model.convert(to: textOutput, epub: model.sourceURL!, overwrite: true)
            try await idle(model)
            try require(model.completedURL == textOutput, "text with fallback artwork published in sandbox")
            let embedded = try await AudiobookArtwork.embeddedCover(in: textOutput)
            try require(embedded == expectedCover, "the M4B embeds the rendered fallback cover")
            var finderInfo = [UInt8](repeating: 0, count: 32)
            let count = getxattr(textOutput.path, "com.apple.FinderInfo", &finderInfo, finderInfo.count, 0, 0)
            try require(count == 32 && finderInfo[8] & 0x04 != 0, "Finder custom icon set inside the sandbox")
            print("PASS: all sandbox and artwork harness checks")
            exit(0)
        } catch {
            print("FAIL: \(error.localizedDescription)")
            exit(1)
        }
    }

    @MainActor
    static func idle(_ model: BookVoicedModel) async throws {
        let deadline = Date().addingTimeInterval(120)
        while model.busy && Date() < deadline { try await Task.sleep(nanoseconds: 100_000_000) }
        if model.busy { model.cancel(); throw NSError(domain: "Timeout: \(model.status)", code: 1) }
        print("STATE: \(model.status) \(model.errorMessage ?? "")")
    }

    static func require(_ condition: Bool, _ message: String) throws {
        guard condition else { throw NSError(domain: message, code: 1, userInfo: [NSLocalizedDescriptionKey: message]) }
        print("PASS: \(message)")
    }
}
