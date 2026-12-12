import XCTest
import Darwin
@testable import BookVoiced

final class ConverterSessionTests: XCTestCase {
    func testReleaseVersionComparison() throws {
        XCTAssertGreaterThan(try XCTUnwrap(ReleaseVersion("v1.10.0")), try XCTUnwrap(ReleaseVersion("1.9.9")))
        XCTAssertEqual(ReleaseVersion("1.0"), ReleaseVersion("v1.0.0"))
        XCTAssertLessThan(try XCTUnwrap(ReleaseVersion("0.9.9")), try XCTUnwrap(ReleaseVersion("1.0.0")))
        XCTAssertNil(ReleaseVersion("v1.0.0-beta"))
        XCTAssertNil(ReleaseVersion("not-a-version"))
    }

    func testTypedInspectionKeepsSectionTextAndCover() throws {
        let data = Data(#"{"event":"inspection","title":"Book","author":"Author","language":"en","character_count":7,"cover_base64":"Y292ZXI=","chapters":[{"index":1,"title":"One","title_source":"table of contents","char_count":7,"text":"Å book","href":"one.xhtml"}]}"#.utf8)
        let event = try ConverterEvent.decode(data)
        XCTAssertEqual(event.chapters?.first?.text, "Å book")
        XCTAssertEqual(event.chapters?.first?.titleSource, "table of contents")
        XCTAssertEqual(event.coverBase64, "Y292ZXI=")
    }

    func testSplitJSONLinesAndFinalLineArriveBeforeCompletion() {
        let done = expectation(description: "process drained")
        let session = ConverterSession()
        let script = #"printf '%s' '{"event":"progress","message":"Å'; sleep 0.1; printf '%s\n' ' book"}'; printf '%s' '{"event":"complete","path":"/tmp/test.m4b"}'; printf 'diagnostic' >&2"#
        let spec = LaunchSpecification(executable: URL(fileURLWithPath: "/bin/zsh"), arguments: ["-c", script], directory: FileManager.default.temporaryDirectory, environment: ProcessInfo.processInfo.environment)
        let received = EventRecorder()
        session.start(spec, onEvent: { event in received.append(event) }, onFinish: { result in
            XCTAssertEqual(received.events.map(\.event), ["progress", "complete"])
            XCTAssertEqual(received.events.first?.message, "Å book")
            XCTAssertEqual(result.status, 0)
            XCTAssertEqual(result.diagnostic, "diagnostic")
            done.fulfill()
        })
        wait(for: [done], timeout: 5)
    }

    func testLargeInspectionBetweenSmallEventsPreservesUnicodeAndOrder() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let text = String(repeating: "Ångström 📖 ", count: 100_000)
        let lines = """
        {"event":"progress"}

        {"event":"inspection","text":"\(text)"}
        {"event":"complete"}
        """
        try Data(lines.utf8).write(to: file)
        let spec = LaunchSpecification(executable: URL(fileURLWithPath: "/bin/cat"), arguments: [file.path],
                                       directory: file.deletingLastPathComponent(), environment: [:])
        let done = expectation(description: "large inspection drained")
        let received = EventRecorder()
        ConverterSession().start(spec, onEvent: { received.append($0) }, onFinish: { result in
            XCTAssertEqual(result.status, 0)
            XCTAssertTrue(result.diagnostic.isEmpty)
            XCTAssertEqual(received.events.map(\.event), ["progress", "inspection", "complete"])
            XCTAssertTrue(received.events.first { $0.event == "inspection" }?.text == text)
            done.fulfill()
        })
        wait(for: [done], timeout: 5)
    }

    func testStderrFloodCannotDeadlock() {
        let done = expectation(description: "stderr consumed")
        let session = ConverterSession()
        let script = #"/usr/bin/yes diagnostic | /usr/bin/head -c 200000 >&2; printf '%s\n' '{"event":"complete"}'"#
        let spec = LaunchSpecification(executable: URL(fileURLWithPath: "/bin/zsh"), arguments: ["-c", script], directory: FileManager.default.temporaryDirectory, environment: ProcessInfo.processInfo.environment)
        session.start(spec, onEvent: { _ in }, onFinish: { result in
            XCTAssertEqual(result.status, 0)
            XCTAssertLessThanOrEqual(result.diagnostic.utf8.count, 65536)
            done.fulfill()
        })
        wait(for: [done], timeout: 5)
    }

    func testCancellationStopsBundledNarration() throws {
        let done = expectation(description: "bundled engine stopped")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("cancel-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let input = try XCTUnwrap(Bundle.main.resourceURL?.appendingPathComponent("TestFixtures/covered-fixture.epub"))
        let specification = try EngineConfiguration(root: root).launch([
            "preview", input.path, "--chapter", "1", "--voice", "bm_george",
            "--output", root.appendingPathComponent("preview.wav").path, "--json-progress"
        ])
        let session = ConverterSession()
        session.start(specification, onEvent: { event in
            if event.event == "progress" { session.cancel() }
        }, onFinish: { result in
            // The helper can finish successfully just as its final progress event arrives.
            XCTAssertTrue(result.cancelled)
            done.fulfill()
        })
        wait(for: [done], timeout: 20)
    }

    func testForceStopKillsHelperAndItsChild() throws {
        let done = expectation(description: "helper and child stopped")
        let session = ConverterSession()
        // The child ignores graceful signals and closes its pipes, as a detached FFmpeg could.
        let script = #"trap '' INT TERM; /bin/sleep 60 >/dev/null 2>&1 & child=$!; printf '{"event":"progress","message":"%s"}\n' "$child"; wait"#
        let spec = LaunchSpecification(executable: URL(fileURLWithPath: "/bin/zsh"), arguments: ["-c", script], directory: FileManager.default.temporaryDirectory, environment: ProcessInfo.processInfo.environment)
        let childPID = ProcessIDRecorder()
        session.start(spec, onEvent: { event in
            guard let message = event.message, let pid = Int32(message) else { return }
            childPID.value = pid
            session.forceStop()
        }, onFinish: { result in
            XCTAssertTrue(result.cancelled)
            done.fulfill()
        })
        wait(for: [done], timeout: 5)
        let pid = try XCTUnwrap(childPID.value)
        defer { kill(pid, SIGKILL) }
        let deadline = Date().addingTimeInterval(2)
        while kill(pid, 0) == 0 && Date() < deadline { usleep(20_000) }
        XCTAssertEqual(kill(pid, 0), -1, "A helper descendant survived force-stop")
        XCTAssertEqual(errno, ESRCH)
    }

    func testDescendantHoldingPipesCannotDelayCompletion() throws {
        let done = expectation(description: "finished despite a lingering child")
        let session = ConverterSession()
        // The child inherits stdout and stderr; it must not keep the session waiting after the helper exits.
        let script = #"/bin/sleep 60 & printf '{"event":"progress","message":"%s"}\n' "$!"; printf '%s\n' '{"event":"complete"}'"#
        let spec = LaunchSpecification(executable: URL(fileURLWithPath: "/bin/zsh"), arguments: ["-c", script], directory: FileManager.default.temporaryDirectory, environment: ProcessInfo.processInfo.environment)
        let childPID = ProcessIDRecorder()
        session.start(spec, onEvent: { event in
            if let message = event.message, let pid = Int32(message) { childPID.value = pid }
        }, onFinish: { result in
            XCTAssertEqual(result.status, 0)
            XCTAssertFalse(result.cancelled)
            done.fulfill()
        })
        wait(for: [done], timeout: 5)
        let pid = try XCTUnwrap(childPID.value)
        defer { kill(pid, SIGKILL) }
        XCTAssertEqual(kill(pid, 0), -1, "A helper descendant survived the helper's exit")
    }

    func testStreamingDigestMatchesInMemoryDigest() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("digest-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: file) }
        let data = Data((0..<3_000_000).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        try data.write(to: file)
        XCTAssertEqual(try TextFileNames.digest(fileAt: file), TextFileNames.digest(data))
    }

    func testCancelBeforeLaunchFinishesOnce() {
        let done = expectation(description: "cancelled")
        let session = ConverterSession()
        session.cancel()
        let spec = LaunchSpecification(executable: URL(fileURLWithPath: "/bin/zsh"), arguments: ["-c", "sleep 30"], directory: FileManager.default.temporaryDirectory, environment: [:])
        session.start(spec, onEvent: { _ in XCTFail("Unexpected event") }, onFinish: { result in
            XCTAssertTrue(result.cancelled)
            done.fulfill()
        })
        wait(for: [done], timeout: 3)
    }
}

private final class EventRecorder: @unchecked Sendable {
    // Session guarantees both callbacks arrive serially on the main queue.
    var events: [ConverterEvent] = []
    func append(_ event: ConverterEvent) { events.append(event) }
}

private final class ProcessIDRecorder: @unchecked Sendable {
    // ConverterSession delivers callbacks serially on the main queue.
    var value: Int32?
}
