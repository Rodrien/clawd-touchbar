#if canImport(XCTest)
import XCTest
@testable import Clawd

final class DockGeometryTests: XCTestCase {

    /// 1440x900 laptop screen, 25pt menu bar.
    private let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
    private func visible(bottom: CGFloat = 0, left: CGFloat = 0, right: CGFloat = 0, in frame: CGRect? = nil) -> CGRect {
        let f = frame ?? screen
        return CGRect(x: f.minX + left, y: f.minY + bottom,
                      width: f.width - left - right, height: f.height - bottom - 25)
    }
    private var prefs: DockPrefs {
        var p = DockPrefs()
        p.tileSize = 44
        p.pinnedApps = 10
        p.pinnedOthers = 1
        return p
    }

    func testBottomDock_thicknessFromVisibleFrame_andSpanCentred() {
        let dock = DockGeometry.detect(frame: screen, visibleFrame: visible(bottom: 64), prefs: prefs)
        XCTAssertEqual(dock.edge, .bottom)
        XCTAssertEqual(dock.thickness, 64)
        XCTAssertFalse(dock.autohide)
        XCTAssertTrue(dock.isVisibleAtBottom)
        let span = try? XCTUnwrap(dock.span)
        XCTAssertEqual(span.map { ($0.lowerBound + $0.upperBound) / 2 } ?? 0, 720, accuracy: 0.001)
        let expected = DockGeometry.estimatedLength(prefs: prefs, thickness: 64)
        XCTAssertEqual(span.map { $0.upperBound - $0.lowerBound } ?? 0, expected, accuracy: 0.001)
    }

    func testLeftAndRightDocks_haveNoSpan() {
        let left = DockGeometry.detect(frame: screen, visibleFrame: visible(left: 70), prefs: prefs)
        XCTAssertEqual(left.edge, .left)
        XCTAssertEqual(left.thickness, 70)
        XCTAssertNil(left.span)
        XCTAssertFalse(left.isVisibleAtBottom)

        let right = DockGeometry.detect(frame: screen, visibleFrame: visible(right: 58), prefs: prefs)
        XCTAssertEqual(right.edge, .right)
        XCTAssertEqual(right.thickness, 58)
        XCTAssertNil(right.span)
    }

    func testAutohide_reservesNothing() {
        var p = prefs
        p.autohide = true
        // An autohiding Dock leaves a sliver reserved; it doesn't count.
        let dock = DockGeometry.detect(frame: screen, visibleFrame: visible(bottom: 4), prefs: p)
        XCTAssertEqual(dock.edge, .bottom)
        XCTAssertEqual(dock.thickness, 0)
        XCTAssertTrue(dock.autohide)
        XCTAssertNil(dock.span)
        XCTAssertFalse(dock.isVisibleAtBottom)
    }

    func testNoReservedStrip_fallsBackToOrientationPreference() {
        var p = prefs
        p.orientation = "right"
        // e.g. the Dock is on another display, or hidden in a full-screen Space.
        let dock = DockGeometry.detect(frame: screen, visibleFrame: visible(), prefs: p)
        XCTAssertEqual(dock.edge, .right)
        XCTAssertEqual(dock.thickness, 0)

        p.orientation = nil
        XCTAssertEqual(DockGeometry.detect(frame: screen, visibleFrame: visible(), prefs: p).edge, .bottom)
    }

    func testReservedStripWins_overStaleOrientationPreference() {
        var p = prefs
        p.orientation = "left"
        let dock = DockGeometry.detect(frame: screen, visibleFrame: visible(bottom: 64), prefs: p)
        XCTAssertEqual(dock.edge, .bottom)
    }

    func testSecondaryScreenWithOffsetOrigin_spanCentredOnThatScreen() {
        let external = CGRect(x: -238, y: 900, width: 1920, height: 1080)
        let dock = DockGeometry.detect(frame: external, visibleFrame: visible(bottom: 80, in: external), prefs: prefs)
        let span = dock.span ?? 0...0
        XCTAssertEqual((span.lowerBound + span.upperBound) / 2, external.midX, accuracy: 0.001)
    }

    func testEstimatedLength_growsWithIconsSizeAndMagnification() {
        let base = DockGeometry.estimatedLength(prefs: prefs, thickness: 64)
        var more = prefs
        more.pinnedApps += 5
        XCTAssertGreaterThan(DockGeometry.estimatedLength(prefs: more, thickness: 64), base)

        var running = prefs
        running.runningUnpinned = 2
        XCTAssertGreaterThan(DockGeometry.estimatedLength(prefs: running, thickness: 64), base)

        var bigger = prefs
        bigger.tileSize = 64
        XCTAssertGreaterThan(DockGeometry.estimatedLength(prefs: bigger, thickness: 84), base)

        var magnified = prefs
        magnified.magnification = true
        magnified.largeSize = 128
        XCTAssertEqual(DockGeometry.estimatedLength(prefs: magnified, thickness: 64), base + 2 * (128 - 44), accuracy: 0.001)

        // Magnifying to a size smaller than the icons doesn't grow the Dock.
        magnified.largeSize = 38
        XCTAssertEqual(DockGeometry.estimatedLength(prefs: magnified, thickness: 64), base, accuracy: 0.001)
    }

    func testEstimatedLength_recentsCountOnlyWhenShown() {
        var p = prefs
        p.recentApps = 3
        let shown = DockGeometry.estimatedLength(prefs: p, thickness: 64)
        p.showRecents = false
        XCTAssertLessThan(DockGeometry.estimatedLength(prefs: p, thickness: 64), shown)
        XCTAssertEqual(DockGeometry.estimatedLength(prefs: p, thickness: 64),
                       DockGeometry.estimatedLength(prefs: prefs, thickness: 64), accuracy: 0.001)
    }

    func testEstimatedLength_isNotShorterThanTheIconsThemselves() {
        // 1 Finder + 10 apps + 1 folder + Trash at 44pt each.
        XCTAssertGreaterThan(DockGeometry.estimatedLength(prefs: prefs, thickness: 64), 13 * 44)
    }

    func testHugeDock_spanClampedToScreen() {
        var p = prefs
        p.pinnedApps = 80
        let dock = DockGeometry.detect(frame: screen, visibleFrame: visible(bottom: 64), prefs: p)
        XCTAssertEqual(dock.span, 0...1440)
    }

    func testDockScreenIndex_picksTheScreenWithTheDockStrip() {
        let main = (frame: screen, visible: visible())
        let external = CGRect(x: 1440, y: 0, width: 1920, height: 1080)
        let withDock = (frame: external, visible: visible(bottom: 70, in: external))
        XCTAssertEqual(PetLayout.dockScreenIndex(frames: [main, withDock]), 1)

        let leftDocked = (frame: external, visible: visible(left: 70, in: external))
        XCTAssertEqual(PetLayout.dockScreenIndex(frames: [main, leftDocked]), 1)
    }

    func testDockScreenIndex_fallsBackToPrimary() {
        let autohidden = (frame: screen, visible: visible(bottom: 4))
        let other = (frame: CGRect(x: 1440, y: 0, width: 800, height: 600),
                     visible: CGRect(x: 1440, y: 0, width: 800, height: 575))
        XCTAssertEqual(PetLayout.dockScreenIndex(frames: [autohidden, other]), 0)
        XCTAssertNil(PetLayout.dockScreenIndex(frames: []))
    }
}

final class PetLayoutTests: XCTestCase {

    private let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
    private let height: CGFloat = 176
    private let footprint: CGFloat = 72

    private func bottomDock(thickness: CGFloat = 64, span: ClosedRange<CGFloat>? = 420...1020) -> DockGeometry {
        DockGeometry(edge: .bottom, thickness: thickness, autohide: false, span: span)
    }
    private func layout(_ placement: DesktopPetPlacement, _ dock: DockGeometry, screen: CGRect? = nil) -> PetLayout? {
        PetLayout.compute(placement: placement, screen: screen ?? self.screen, dock: dock,
                          height: height, footprint: footprint, edgeMargin: 8, dockGap: 16)
    }

    func testOff_hasNoLayout() {
        XCTAssertNil(layout(.off, bottomDock()))
    }

    func testAlong_standsOnTopOfAVisibleBottomDock() {
        let l = layout(.alongDock, bottomDock())
        XCTAssertEqual(l?.windowFrame, CGRect(x: 0, y: 64, width: 1440, height: height))
        XCTAssertEqual(l?.lanes, [8...1432])
    }

    func testAlong_standsOnTheScreenEdgeWhenTheDockHidesOrIsOnASide() {
        let hidden = DockGeometry(edge: .bottom, thickness: 0, autohide: true, span: nil)
        XCTAssertEqual(layout(.alongDock, hidden)?.windowFrame.minY, 0)
        let left = DockGeometry(edge: .left, thickness: 70, autohide: false, span: nil)
        XCTAssertEqual(layout(.alongDock, left)?.windowFrame, CGRect(x: 0, y: 0, width: 1440, height: height))
        XCTAssertEqual(layout(.alongDock, left)?.lanes, [8...1432])
    }

    func testBeside_twoStripsClearOfTheDock() {
        let l = layout(.besideDock, bottomDock())
        XCTAssertEqual(l?.windowFrame, CGRect(x: 0, y: 0, width: 1440, height: height))
        XCTAssertEqual(l?.lanes, [8...404, 1036...1432])
    }

    func testBeside_lanesAreInWindowCoordinatesOnAnOffsetScreen() {
        let external = CGRect(x: -238, y: 900, width: 1920, height: 1080)
        // A 600pt Dock centred on the external screen: 422...1022 in screen x, 660...1260 in the window.
        let dock = bottomDock(span: (external.midX - 300)...(external.midX + 300))
        let l = layout(.besideDock, dock, screen: external)
        XCTAssertEqual(l?.windowFrame, CGRect(x: -238, y: 900, width: 1920, height: height))
        XCTAssertEqual(l?.lanes, [8...644, 1276...1912])
    }

    func testBeside_aDockTooWideForStrips_fallsBackToStandingOnIt() {
        let l = layout(.besideDock, bottomDock(span: 60...1380))
        XCTAssertEqual(l?.windowFrame.minY, 64)
        XCTAssertEqual(l?.lanes, [8...1432])
    }

    func testBeside_stripsNarrowerThanOneClawdAreDropped() {
        // Left strip: 8...(100 - 16) = 76pt wide, one footprint (72) fits.
        XCTAssertEqual(layout(.besideDock, bottomDock(span: 100...1340))?.lanes, [8...84, 1356...1432])
        // Off-centre Dock (a stale estimate): only the right strip fits.
        XCTAssertEqual(layout(.besideDock, bottomDock(span: 90...900))?.lanes, [916...1432])
    }

    func testBeside_withNoBottomDock_walksTheWholeBottomEdge() {
        let hidden = DockGeometry(edge: .bottom, thickness: 0, autohide: true, span: nil)
        XCTAssertEqual(layout(.besideDock, hidden), layout(.alongDock, hidden))
        XCTAssertEqual(layout(.besideDock, hidden)?.lanes, [8...1432])
        let right = DockGeometry(edge: .right, thickness: 70, autohide: false, span: nil)
        XCTAssertEqual(layout(.besideDock, right)?.windowFrame.minY, 0)
    }

    func testTinyScreen_hasNoLanesButDoesNotCrash() {
        let tiny = CGRect(x: 0, y: 0, width: 60, height: 400)
        XCTAssertEqual(layout(.alongDock, bottomDock(span: nil), screen: tiny)?.lanes, [])
        XCTAssertEqual(layout(.besideDock, bottomDock(span: 10...50), screen: tiny)?.lanes, [])
    }
}

final class MascotWalkTests: XCTestCase {

    func testBounds_keepTheWholeBoxInTheLane() {
        XCTAssertEqual(MascotWalk.bounds(width: 60, lane: 0...600), 0...540)
        XCTAssertEqual(MascotWalk.bounds(width: 72, lane: 1036...1432), 1036...1360)
    }

    func testBounds_narrowLanePinsTheMascotToItsCentre() {
        XCTAssertEqual(MascotWalk.bounds(width: 80, lane: 100...160), 90...90)
    }

    func testStep_walksAndTurnsAroundAtBothEnds() {
        var s = MascotWalk.step(x: 10, direction: 1, speed: 2, width: 60, lane: 0...600)
        XCTAssertEqual(s.x, 12); XCTAssertEqual(s.direction, 1)

        s = MascotWalk.step(x: 539, direction: 1, speed: 2, width: 60, lane: 0...600)
        XCTAssertEqual(s.x, 540); XCTAssertEqual(s.direction, -1)

        s = MascotWalk.step(x: 1037, direction: -1, speed: 2, width: 72, lane: 1036...1432)
        XCTAssertEqual(s.x, 1036); XCTAssertEqual(s.direction, 1)
    }

    func testStep_neverLeavesTheLane() {
        var x: CGFloat = 1100, direction: CGFloat = 1
        for _ in 0..<2000 {
            (x, direction) = MascotWalk.step(x: x, direction: direction, speed: 1.3, width: 72, lane: 1036...1432)
            XCTAssertGreaterThanOrEqual(x, 1036)
            XCTAssertLessThanOrEqual(x + 72, 1432)
        }
    }

    func testSpriteFrame_centredOnTheBoxAndKeptInTheLane() {
        let middle = MascotWalk.spriteFrame(boxX: 200, boxWidth: 72, spriteSize: NSSize(width: 110, height: 100), lane: 0...600)
        XCTAssertEqual(middle, NSRect(x: 181, y: 0, width: 110, height: 100))

        // A wide sprite near the Dock end of a strip doesn't spill over the Dock.
        let edge = MascotWalk.spriteFrame(boxX: 332, boxWidth: 72, spriteSize: NSSize(width: 193, height: 170), lane: 8...404)
        XCTAssertEqual(edge.maxX, 404)
        XCTAssertEqual(edge.minY, 0)
    }

    func testSpriteFrame_widerThanTheLaneStaysCentred() {
        let f = MascotWalk.spriteFrame(boxX: 10, boxWidth: 60, spriteSize: NSSize(width: 100, height: 50), lane: 0...80)
        XCTAssertEqual(f.midX, 40)
    }

    func testSpriteFrame_widerThanTheLaneIsStillKeptOnStage() {
        // A narrow strip at the screen's left edge: the sprite can't fit the
        // strip, but it shouldn't be cut off by the edge either.
        let f = MascotWalk.spriteFrame(boxX: 8, boxWidth: 72, spriteSize: NSSize(width: 193, height: 170),
                                       lane: 8...115, stage: 0...1440)
        XCTAssertEqual(f.minX, 0)
    }

    func testHitX_usesSlopAndPrefersTheClosestCentre() {
        let frames = ["a": NSRect(x: 100, y: 0, width: 30, height: 15),
                      "b": NSRect(x: 140, y: 0, width: 30, height: 15)]
        XCTAssertEqual(MascotWalk.hit(x: 110, frames: frames, slop: 14), "a")
        XCTAssertEqual(MascotWalk.hit(x: 90, frames: frames, slop: 14), "a")     // in a's slop
        XCTAssertEqual(MascotWalk.hit(x: 152, frames: frames, slop: 14), "b")
        XCTAssertEqual(MascotWalk.hit(x: 136, frames: frames, slop: 14), "b")    // both, b closer
        XCTAssertNil(MascotWalk.hit(x: 50, frames: frames, slop: 14))
        XCTAssertNil(MascotWalk.hit(x: 110, frames: [:], slop: 14))
    }

    func testHitPoint_onlyInsideABox() {
        let boxes = ["a": NSRect(x: 100, y: 0, width: 72, height: 64),
                     "sub": NSRect(x: 150, y: 0, width: 54, height: 48)]
        XCTAssertEqual(MascotWalk.hit(point: NSPoint(x: 110, y: 30), boxes: boxes), "a")
        XCTAssertEqual(MascotWalk.hit(point: NSPoint(x: 200, y: 10), boxes: boxes), "sub")
        XCTAssertEqual(MascotWalk.hit(point: NSPoint(x: 172, y: 24), boxes: boxes), "sub")  // overlap: closer centre
        XCTAssertNil(MascotWalk.hit(point: NSPoint(x: 110, y: 100), boxes: boxes))          // above him: click-through
        XCTAssertNil(MascotWalk.hit(point: NSPoint(x: 20, y: 10), boxes: boxes))
    }

    func testPickLane_prefersTheRoomiestLane() {
        let lanes: [ClosedRange<CGFloat>] = [8...404, 1036...1432]
        XCTAssertEqual(MascotWalk.pickLane(lanes: lanes, counts: [0, 0]), 0)
        XCTAssertEqual(MascotWalk.pickLane(lanes: lanes, counts: [1, 0]), 1)
        XCTAssertEqual(MascotWalk.pickLane(lanes: [0...100, 0...400], counts: [0, 2]), 1)  // 400/3 > 100/1
        XCTAssertNil(MascotWalk.pickLane(lanes: [], counts: []))
    }
}

final class MascotTroupeTests: XCTestCase {

    private let metrics = MascotTroupe.Metrics(
        pointsPerSpritePixel: 1, footprint: NSSize(width: 72, height: 64),
        subagentScale: 0.75, speeds: 1...1.5, restingStates: [.sleeping])

    private func troupe(lanes: [ClosedRange<CGFloat>]) -> MascotTroupe {
        MascotTroupe(view: NSView(frame: NSRect(x: 0, y: 0, width: 1440, height: 176)), metrics: metrics, lanes: lanes)
    }

    func testAdd_spreadsMascotsOverLanesAndIgnoresDuplicates() {
        let t = troupe(lanes: [8...404, 1036...1432])
        XCTAssertTrue(t.add(id: "a", colorSlot: 0, isSubagent: false))
        XCTAssertTrue(t.add(id: "b", colorSlot: 1, isSubagent: false))
        XCTAssertFalse(t.add(id: "a", colorSlot: 0, isSubagent: false))
        XCTAssertEqual(Set(t.mascots.values.map(\.lane)), [0, 1])
        for m in t.mascots.values {
            let lane = t.lanes[m.lane]
            XCTAssertTrue(m.x >= lane.lowerBound && m.x + m.size.width <= lane.upperBound)
        }
    }

    func testAdd_withNoLanesDoesNothing() {
        let t = troupe(lanes: [])
        XCTAssertFalse(t.add(id: "a", colorSlot: 0, isSubagent: false))
        XCTAssertTrue(t.mascots.isEmpty)
    }

    func testSubagents_areSmaller() {
        let t = troupe(lanes: [8...1432])
        t.add(id: "s", colorSlot: 0, isSubagent: true)
        XCTAssertEqual(t.mascots["s"]?.size, NSSize(width: 54, height: 48))
    }

    func testTick_walksAwakeMascotsAndLeavesSleepersInPlace() {
        let t = troupe(lanes: [8...1432])
        t.add(id: "awake", colorSlot: 0, isSubagent: false)
        t.add(id: "asleep", colorSlot: 1, isSubagent: false)
        t.set(state: .sleeping, tool: nil, id: "asleep")
        let awakeX = t.mascots["awake"]!.x, asleepX = t.mascots["asleep"]!.x
        t.tick()
        XCTAssertNotEqual(t.mascots["awake"]!.x, awakeX)
        XCTAssertEqual(t.mascots["asleep"]!.x, asleepX)
    }

    func testOnTick_runsEveryTick() {
        let t = troupe(lanes: [8...1432])
        var ticks = 0
        t.onTick = { ticks += 1 }
        t.tick(); t.tick()
        XCTAssertEqual(ticks, 2)
    }

    func testChangingLanes_movesMascotsBackInside() {
        let t = troupe(lanes: [8...404, 1036...1432])
        t.add(id: "a", colorSlot: 0, isSubagent: false)
        t.add(id: "b", colorSlot: 1, isSubagent: false)
        t.lanes = [8...300]   // e.g. the Dock grew; only one narrower strip left
        for m in t.mascots.values {
            XCTAssertEqual(m.lane, 0)
            XCTAssertTrue(m.x >= 8 && m.x + m.size.width <= 300)
        }
    }

    func testHitBoxes_followTheMascots() {
        let t = troupe(lanes: [8...1432])
        t.add(id: "a", colorSlot: 0, isSubagent: false)
        let m = t.mascots["a"]!
        XCTAssertEqual(t.hitBoxes()["a"], NSRect(x: m.x, y: 0, width: 72, height: 64))
        XCTAssertEqual(t.mascot(at: NSPoint(x: m.x + 36, y: 20)), "a")
        XCTAssertNil(t.mascot(at: NSPoint(x: m.x + 36, y: 120)))
    }

    func testRemove_andRemoveAll() {
        let t = troupe(lanes: [8...1432])
        t.add(id: "a", colorSlot: 0, isSubagent: false)
        t.add(id: "b", colorSlot: 0, isSubagent: false)
        XCTAssertTrue(t.remove(id: "a"))
        XCTAssertFalse(t.remove(id: "a"))
        t.removeAll()
        XCTAssertTrue(t.mascots.isEmpty)
    }
}

final class MascotStageGroupTests: XCTestCase {

    private final class Recorder: MascotStage {
        var calls: [String] = []
        func addMascot(id: String, colorSlot: Int, isSubagent: Bool) { calls.append("+\(id)") }
        func removeMascot(id: String) { calls.append("-\(id)") }
        func set(state: ClawdState, tool: String?, mascot id: String) { calls.append("\(id)=\(state.rawValue)") }
    }

    func testRegistryEventsReachEveryStage() {
        let a = Recorder(), b = Recorder()
        let group = MascotStageGroup([a, b])
        let registry = MascotRegistry(stage: group)
        registry.start()
        defer { registry.stop() }
        registry.handle(event: .stop(.init(sessionId: "S", stopHookActive: nil)),
                        context: HookContext(sessionId: "S", agentId: nil, agentType: nil, cwd: "/tmp"))
        XCTAssertEqual(a.calls, b.calls)
        XCTAssertTrue(a.calls.contains("+placeholder"))
        XCTAssertTrue(a.calls.contains("-placeholder"))
        XCTAssertTrue(a.calls.contains("+S"))
    }
}

final class LaneSpreadTests: XCTestCase {

    private let beside: [ClosedRange<CGFloat>] = [8...234, 1205...1432]

    func testDistribute_splitsEveryoneOverBothStrips() {
        // Five Clawds that were all on the left half (Along the Dock -> Beside).
        let lanes = MascotWalk.distribute(xs: [10, 50, 90, 130, 170], lanes: beside)
        let left = lanes.filter { $0 == 0 }.count
        XCTAssertEqual(Set([left, lanes.count - left]), [2, 3], "five Clawds split 3/2")
        XCTAssertEqual(MascotWalk.distribute(xs: [5], lanes: [0...100]), [0])
        XCTAssertEqual(MascotWalk.distribute(xs: [], lanes: beside), [])
    }

    func testHop_onlyTowardsAFullerNeighbour() {
        XCTAssertEqual(MascotWalk.hop(from: 0, upper: true, counts: [1, 0]), 1, "a lone Clawd crosses")
        XCTAssertEqual(MascotWalk.hop(from: 1, upper: false, counts: [0, 1]), 0, "and comes back")
        XCTAssertNil(MascotWalk.hop(from: 0, upper: true, counts: [1, 1]), "balanced strips stay put")
        XCTAssertNil(MascotWalk.hop(from: 0, upper: false, counts: [2, 0]), "screen edge: no lane there")
        XCTAssertNil(MascotWalk.hop(from: 0, upper: true, counts: [1]), "one lane: nowhere to go")
    }

    func testTroupe_switchingToTwoLanes_usesBoth_andALoneClawdCrosses() {
        let metrics = MascotTroupe.Metrics(pointsPerSpritePixel: 0.5, footprint: NSSize(width: 36, height: 32),
                                           speeds: 40...40)
        let troupe = MascotTroupe(view: NSView(frame: NSRect(x: 0, y: 0, width: 1440, height: 88)),
                                  metrics: metrics, lanes: [8...1432])
        for id in ["a", "b", "c", "d"] { troupe.add(id: id, colorSlot: 0, isSubagent: false) }
        troupe.lanes = beside
        let byLane = Dictionary(grouping: troupe.mascots.values, by: \.lane).mapValues(\.count)
        XCTAssertEqual(byLane[0], 2)
        XCTAssertEqual(byLane[1], 2)
        for mascot in troupe.mascots.values {
            let lane = beside[mascot.lane]
            XCTAssertTrue(mascot.x >= lane.lowerBound && mascot.x + mascot.size.width <= lane.upperBound)
        }

        for id in ["b", "c", "d"] { troupe.remove(id: id) }
        let lone = troupe.mascots.values.first!
        lone.lane = 0
        lone.x = 234 - 36 - 1
        lone.direction = 1
        troupe.tick()
        XCTAssertEqual(lone.lane, 1, "reaching the Dock, it carries on in the right strip")
        XCTAssertEqual(lone.x, 1205)
        XCTAssertEqual(lone.direction, 1)
    }
}

final class DesktopPetPreferenceTests: XCTestCase {

    func testSize_defaultsToMedium_andRoundTrips() {
        let key = "desktopPetSize"
        let saved = UserDefaults.standard.object(forKey: key)
        defer { UserDefaults.standard.set(saved, forKey: key) }

        UserDefaults.standard.removeObject(forKey: key)
        XCTAssertEqual(Preferences.desktopPetSize, .medium)
        Preferences.desktopPetSize = .extraSmall
        XCTAssertEqual(Preferences.desktopPetSize, .extraSmall)
        UserDefaults.standard.set("nonsense", forKey: key)
        XCTAssertEqual(Preferences.desktopPetSize, .medium)
    }

    func testSizes_runFromTouchBarScaleUp_inOrder() {
        let scales = DesktopPetSize.allCases.map(\.pointsPerSpritePixel)
        XCTAssertEqual(scales.first, 0.25, "smallest matches the Touch Bar")
        XCTAssertEqual(scales, scales.sorted(), "menu lists sizes small to large")
        XCTAssertEqual(DesktopPetSize.medium.pointsPerSpritePixel, 0.5)
        XCTAssertEqual(DesktopPetSize.medium.approximateHeight, 30)
    }

    func testMetrics_scaleWithSize() {
        let small = DesktopPetController.metrics(for: .extraSmall)
        let large = DesktopPetController.metrics(for: .extraLarge)
        XCTAssertEqual(small.pointsPerSpritePixel, 0.25)
        XCTAssertEqual(large.footprint.width, small.footprint.width * 4, accuracy: 0.001)
        XCTAssertEqual(large.speeds.upperBound, small.speeds.upperBound * 4, accuracy: 0.001)
        XCTAssertEqual(DesktopPetController.windowHeight(for: .medium), 96)
        // The tallest sprite (187 GIF pixels with a Santa hat) fits at every size.
        for size in DesktopPetSize.allCases {
            XCTAssertGreaterThanOrEqual(DesktopPetController.windowHeight(for: size), 187 * size.pointsPerSpritePixel)
        }
    }

    func testDefaultsToOff_andRoundTrips() {
        let key = "desktopPet"
        let saved = UserDefaults.standard.object(forKey: key)
        defer { UserDefaults.standard.set(saved, forKey: key) }

        UserDefaults.standard.removeObject(forKey: key)
        XCTAssertEqual(Preferences.desktopPetPlacement, .off)
        Preferences.desktopPetPlacement = .besideDock
        XCTAssertEqual(Preferences.desktopPetPlacement, .besideDock)
        UserDefaults.standard.set("nonsense", forKey: key)
        XCTAssertEqual(Preferences.desktopPetPlacement, .off)
    }
}
#endif
