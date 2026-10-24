import XCTest
import Darwin
@testable import BookVoiced

final class ConverterSessionTests: XCTestCase {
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
        let specification = try EngineConfiguration(root: root, useBundled: true).launch([
            "preview", input.path, "--chapter", "1", "--voice", "bm_george",
            "--output", root.appendingPathComponent("preview.wav").path, "--json-progress"
        ])
        let session = ConverterSession()
        session.start(specification, onEvent: { event in
            if event.event == "progress" { session.cancel() }
        }, onFinish: { result in
            XCTAssertTrue(result.cancelled)
            XCTAssertNotEqual(result.status, 0)
            done.fulfill()
        })
        wait(for: [done], timeout: 20)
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
