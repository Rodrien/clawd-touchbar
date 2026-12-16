#if canImport(XCTest)
import XCTest
@testable import Clawd

/// HookDeduplicator drops the second copy of an event that arrives when the
/// Clawd hooks are installed both as a plugin and in settings.json.
final class HookDeduplicatorTests: XCTestCase {

    private var clock = Date()
    private var dedup: HookDeduplicator!

    override func setUp() {
        super.setUp()
        clock = Date()
        dedup = HookDeduplicator(window: 2.0, now: { [unowned self] in self.clock })
    }

    private func body(_ json: String) -> Data { Data(json.utf8) }

    private let stop = #"{"session_id":"A","hook_event_name":"Stop","stop_hook_active":false}"#

    func testSecondCopyWithinWindow_isDuplicate() {
        XCTAssertFalse(dedup.isDuplicate(body: body(stop)))
        clock += 0.01
        XCTAssertTrue(dedup.isDuplicate(body: body(stop)))
    }

    func testSameBodyAfterWindow_isNew() {
        XCTAssertFalse(dedup.isDuplicate(body: body(stop)))
        clock += 2.5
        XCTAssertFalse(dedup.isDuplicate(body: body(stop)))
    }

    func testWindowCountsFromFirstCopy() {
        XCTAssertFalse(dedup.isDuplicate(body: body(stop)))
        clock += 1.5
        XCTAssertTrue(dedup.isDuplicate(body: body(stop)))
        clock += 1.0   // 2.5s after the first copy
        XCTAssertFalse(dedup.isDuplicate(body: body(stop)))
    }

    func testDifferentToolUseIds_areBothKept() {
        let a = #"{"session_id":"A","hook_event_name":"PreToolUse","tool_name":"Bash","tool_use_id":"t1"}"#
        let b = #"{"session_id":"A","hook_event_name":"PreToolUse","tool_name":"Bash","tool_use_id":"t2"}"#
        XCTAssertFalse(dedup.isDuplicate(body: body(a)))
        XCTAssertFalse(dedup.isDuplicate(body: body(b)))
    }

    func testSameEventInDifferentSessions_areBothKept() {
        XCTAssertFalse(dedup.isDuplicate(body: body(stop)))
        XCTAssertFalse(dedup.isDuplicate(body: body(stop.replacingOccurrences(of: #""A""#, with: #""B""#))))
    }

    func testKeyOrderAndWhitespace_doNotMatter() {
        let compact = #"{"session_id":"A","hook_event_name":"Stop","stop_hook_active":false}"#
        let reordered = """
        { "stop_hook_active": false,
          "hook_event_name": "Stop",  "session_id": "A" }
        """
        XCTAssertFalse(dedup.isDuplicate(body: body(compact)))
        XCTAssertTrue(dedup.isDuplicate(body: body(reordered)))
    }

    func testNonJSONBody_comparesRawBytes() {
        XCTAssertFalse(dedup.isDuplicate(body: body("not json")))
        XCTAssertTrue(dedup.isDuplicate(body: body("not json")))
        XCTAssertFalse(dedup.isDuplicate(body: body("not json either")))
    }

    /// The case that motivated the dedupe: a Stop with a tool still pending
    /// should leave Clawd in `.error`; an undeduped copy flips it to `.awaiting`.
    func testDuplicateStop_wouldOverwriteInferredError() throws {
        let machine = StateMachine { _, _ in }
        machine.handle(event: .preToolUse(.init(sessionId: "A", toolName: "Bash", toolUseId: "t1")))

        let deliver = { (data: Data) throws in
            if !self.dedup.isDuplicate(body: data) {
                machine.handle(event: try HookEvent.parse(json: data))
            }
        }
        try deliver(body(stop))
        try deliver(body(stop))
        XCTAssertEqual(machine.currentState, .error)

        // Without the dedupe, the copy wins.
        machine.handle(event: try HookEvent.parse(json: body(stop)))
        XCTAssertEqual(machine.currentState, .awaiting)
    }
}
#endif
