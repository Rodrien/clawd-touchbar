#if canImport(XCTest)
import XCTest
@testable import Clawd

final class MascotRegistryTests: XCTestCase {

    private final class FakeStage: MascotStage {
        var live: Set<String> = []
        var slots: [String: Int] = [:]
        var states: [String: ClawdState] = [:]
        func addMascot(id: String, colorSlot: Int, isSubagent: Bool) { live.insert(id); slots[id] = colorSlot }
        func removeMascot(id: String) { live.remove(id) }
        func set(state: ClawdState, tool: String?, mascot id: String) { states[id] = state }
    }

    private let fast = StateMachine.Timings(
        wakingToIdle: 0.05, happyToIdle: 0.05, errorToSleeping: 0.05, awaitingToSleeping: 0.05
    )
    private var stage: FakeStage!
    private var clock = Date()
    private var registry: MascotRegistry!

    override func setUp() {
        super.setUp()
        stage = FakeStage()
        clock = Date()
        registry = MascotRegistry(
            stage: stage,
            timings: .init(subagentFarewell: 0.05, machine: fast),
            now: { [unowned self] in self.clock }
        )
        registry.start()
    }

    override func tearDown() {
        registry.stop()
        super.tearDown()
    }

    private func ctx(_ session: String, _ agent: String? = nil) -> HookContext {
        HookContext(sessionId: session, agentId: agent, agentType: agent == nil ? nil : "Explore", cwd: nil)
    }
    private func pre(_ s: String, _ tool: String, _ id: String) -> HookEvent {
        .preToolUse(.init(sessionId: s, toolName: tool, toolUseId: id))
    }
    private func post(_ s: String, _ tool: String, _ id: String) -> HookEvent {
        .postToolUse(.init(sessionId: s, toolName: tool, toolUseId: id, durationMs: 1))
    }

    func testPlaceholder_isReplacedByFirstSession_andReturnsWhenLastEnds() {
        XCTAssertEqual(stage.live, [MascotRegistry.placeholderId])
        registry.handle(event: pre("A", "Bash", "t1"), context: ctx("A"))
        XCTAssertEqual(stage.live, ["A"])
        registry.handle(event: .sessionEnd(.init(sessionId: "A", reason: "clear")), context: ctx("A"))
        XCTAssertEqual(stage.live, [MascotRegistry.placeholderId])
    }

    func testSessions_haveIndependentStateAndColours() {
        registry.handle(event: pre("A", "Bash", "t1"), context: ctx("A"))
        registry.handle(event: .stop(.init(sessionId: "B", stopHookActive: nil)), context: ctx("B"))
        XCTAssertEqual(stage.states["A"], .working)
        XCTAssertEqual(stage.states["B"], .awaiting, "B's Stop must not see A's pending tool")
        XCTAssertEqual(stage.slots["A"], 0)
        XCTAssertEqual(stage.slots["B"], 1)
    }

    func testSubagent_getsOwnMascotInParentColour_andLeavesAfterHandback() {
        registry.handle(event: pre("S", "Agent", "p1"), context: ctx("S"))
        registry.handle(event: pre("S", "Bash", "x1"), context: ctx("S", "ag1"))
        XCTAssertEqual(stage.live, ["S", "S/ag1"])
        XCTAssertEqual(stage.slots["S/ag1"], stage.slots["S"])

        registry.handle(event: post("S", "SubagentHandback", "h1"), context: ctx("S", "ag1"))
        XCTAssertEqual(stage.states["S/ag1"], .happy)

        let exp = expectation(description: "farewell")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            XCTAssertEqual(self.stage.live, ["S"])
            exp.fulfill()
        }
        wait(for: [exp], timeout: 1)
    }

    func testSweep_evictsQuietMascots() {
        registry.handle(event: pre("Q", "Bash", "q1"), context: ctx("Q"))
        registry.handle(event: .userPromptSubmit(.init(sessionId: "Q", prompt: "")), context: ctx("Q", "idle"))
        registry.handle(event: pre("Q", "Bash", "q2"), context: ctx("Q", "busy"))

        clock = clock.addingTimeInterval(11 * 60)
        registry.sweep()
        XCTAssertEqual(stage.live, ["Q", "Q/busy"], "idle subagent goes, one mid-tool stays")

        clock = clock.addingTimeInterval(35 * 60)
        registry.sweep()
        XCTAssertEqual(stage.live, [MascotRegistry.placeholderId])
    }

    func testParallelTools_unfinishedOneStillCountsAsFailure() {
        var states: [ClawdState] = []
        let sm = StateMachine(timings: fast) { s, _ in states.append(s) }
        sm.handle(event: pre("x", "Bash", "a"))
        sm.handle(event: pre("x", "Bash", "b"))
        sm.handle(event: post("x", "Bash", "a"))
        XCTAssertTrue(sm.hasPendingTool)
        sm.handle(event: .stop(.init(sessionId: "x", stopHookActive: nil)))
        XCTAssertEqual(states.last, .error)
    }
}
#endif
