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

    private func ctx(_ session: String, _ agent: String? = nil, cwd: String? = nil) -> HookContext {
        HookContext(sessionId: session, agentId: agent, agentType: agent == nil ? nil : "Explore", cwd: cwd)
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

    // MARK: - Tap to jump

    func testFocusTarget_tappedMascotResolvesToItsSession_subagentToParent() {
        registry.handle(event: pre("A", "Bash", "a1"), context: ctx("A", cwd: "/repo/a"))
        registry.handle(event: pre("B", "Bash", "b1"), context: ctx("B", cwd: "/repo/b"))
        registry.handle(event: pre("B", "Read", "x1"), context: ctx("B", "ag", cwd: "/repo/b/.worktrees/w"))
        XCTAssertEqual(registry.focusTarget(tappedMascot: "A"), SessionFocuser.Target(sessionId: "A", cwd: "/repo/a"))
        XCTAssertEqual(registry.focusTarget(tappedMascot: "B/ag")?.cwd, "/repo/b", "subagent cwd must not replace parent's")
        XCTAssertEqual(registry.focusTarget(tappedMascot: "B/ag")?.sessionId, "B", "subagent jumps to its parent session")
    }

    func testFocusTarget_missPrefersSessionAskingForInput() {
        registry.handle(event: pre("A", "Bash", "a1"), context: ctx("A", cwd: "/repo/a"))
        registry.handle(event: .stop(.init(sessionId: "B", stopHookActive: nil)), context: ctx("B", cwd: "/repo/b"))
        registry.handle(event: .permissionRequest(.init(sessionId: "C", toolName: "Bash")), context: ctx("C", cwd: "/repo/c"))
        XCTAssertEqual(registry.focusTarget(tappedMascot: nil)?.cwd, "/repo/c")
        XCTAssertEqual(registry.focusTarget(tappedMascot: MascotRegistry.placeholderId)?.cwd, "/repo/c")
    }

    func testFocusTarget_missWithNothingWaiting_onlyResolvesALoneSession() {
        XCTAssertNil(registry.focusTarget(tappedMascot: nil))
        registry.handle(event: pre("A", "Bash", "a1"), context: ctx("A", cwd: "/repo/a"))
        XCTAssertEqual(registry.focusTarget(tappedMascot: nil)?.cwd, "/repo/a")
        registry.handle(event: pre("B", "Bash", "b1"), context: ctx("B", cwd: "/repo/b"))
        XCTAssertNil(registry.focusTarget(tappedMascot: nil), "two busy sessions: ambiguous")
    }

    // MARK: - Menu bar summary

    func testSessions_summariseEachSessionWithSubagentCountAndAttention() {
        var changes = 0
        registry.onChange = { changes += 1 }
        registry.handle(event: pre("A", "Bash", "a1"), context: ctx("A", cwd: "/repo/a"))
        registry.handle(event: pre("A", "Read", "x1"), context: ctx("A", "ag1", cwd: "/repo/a"))
        registry.handle(event: pre("A", "Read", "x2"), context: ctx("A", "ag2", cwd: "/repo/a"))
        registry.handle(event: .permissionRequest(.init(sessionId: "B", toolName: "Edit")), context: ctx("B", cwd: "/repo/b"))

        XCTAssertEqual(registry.sessions, [
            .init(mascotId: "A", cwd: "/repo/a", state: .working, tool: "Bash", colorSlot: 0, subagents: 2),
            .init(mascotId: "B", cwd: "/repo/b", state: .asking, tool: "Edit", colorSlot: 1, subagents: 0),
        ])
        XCTAssertTrue(registry.needsAttention)
        XCTAssertGreaterThan(changes, 0)

        let before = changes
        registry.handle(event: .sessionEnd(.init(sessionId: "B", reason: nil)), context: ctx("B"))
        XCTAssertFalse(registry.needsAttention)
        XCTAssertGreaterThan(changes, before, "removal must notify the menu")
    }

    func testDescribe_readsNaturallyForMenu() {
        XCTAssertEqual(StatusMenu.describe(.working, tool: "Bash"), "working · Bash")
        XCTAssertEqual(StatusMenu.describe(.working, tool: StateMachine.compactTool), "compacting")
        XCTAssertEqual(StatusMenu.describe(.asking, tool: nil), "needs you")
        XCTAssertEqual(StatusMenu.describe(.awaiting, tool: nil), "your turn")
    }

    // MARK: - Menu-bar-only mode

    func testSyncStage_rebuildsEveryMascotWithCurrentState_afterStageWasEmptied() {
        registry.handle(event: pre("A", "Bash", "a1"), context: ctx("A", cwd: "/repo/a"))
        registry.handle(event: pre("A", "Read", "x1"), context: ctx("A", "ag", cwd: "/repo/a"))
        registry.handle(event: .permissionRequest(.init(sessionId: "B", toolName: "Edit")), context: ctx("B", cwd: "/repo/b"))

        // Menu-bar-only: the stage is torn down while the registry keeps going.
        stage.live.removeAll(); stage.states.removeAll(); stage.slots.removeAll()
        registry.syncStage()

        XCTAssertEqual(stage.live, ["A", "A/ag", "B"])
        XCTAssertEqual(stage.states["A"], .working)
        XCTAssertEqual(stage.states["B"], .asking)
        XCTAssertEqual(stage.slots["A/ag"], stage.slots["A"], "subagent keeps its parent's colour")
        XCTAssertEqual(registry.attentionCount, 1)
    }

    func testSyncStage_restoresPlaceholderWhenNothingIsLive() {
        stage.live.removeAll(); stage.states.removeAll()
        registry.syncStage()
        XCTAssertEqual(stage.live, [MascotRegistry.placeholderId])
        XCTAssertEqual(stage.states[MascotRegistry.placeholderId], .sleeping)
    }

    func testShowOn_defaultsCarryOverAndPersist() {
        let keys = ["displayMode", "showOnTouchBar", "showInMenuBar"]
        let saved = keys.map { UserDefaults.standard.object(forKey: $0) }
        defer {
            for (key, value) in zip(keys, saved) {
                if let value { UserDefaults.standard.set(value, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
            }
        }
        keys.forEach(UserDefaults.standard.removeObject(forKey:))
        XCTAssertTrue(Preferences.showOnTouchBar, "Touch Bar on by default")
        XCTAssertTrue(Preferences.showInMenuBar, "menu bar icon on by default")
        // The old single choice carries over until the new setting is saved.
        UserDefaults.standard.set("menuBarOnly", forKey: "displayMode")
        XCTAssertFalse(Preferences.showOnTouchBar)
        UserDefaults.standard.set("touchBar", forKey: "displayMode")
        XCTAssertTrue(Preferences.showOnTouchBar)
        Preferences.showOnTouchBar = false
        Preferences.showInMenuBar = false
        XCTAssertFalse(Preferences.showOnTouchBar)
        XCTAssertFalse(Preferences.showInMenuBar)
    }

    func testDisplayPlaces_clawdNeverDisappears() {
        func resolve(_ hasTouchBar: Bool, _ touchBar: Bool, _ menuBar: Bool) -> DisplayPlaces {
            .resolve(hasTouchBar: hasTouchBar, showOnTouchBar: touchBar, showInMenuBar: menuBar)
        }
        XCTAssertEqual(resolve(true, true, true), DisplayPlaces(touchBar: true, menuBar: true))
        XCTAssertEqual(resolve(true, true, false), DisplayPlaces(touchBar: true, menuBar: false))
        XCTAssertEqual(resolve(true, false, true), DisplayPlaces(touchBar: false, menuBar: true))
        XCTAssertEqual(resolve(true, false, false), DisplayPlaces(touchBar: false, menuBar: true), "both off: menu bar stays")
        XCTAssertEqual(resolve(false, true, false), DisplayPlaces(touchBar: false, menuBar: true), "no Touch Bar: menu bar stays")
    }
}
#endif
