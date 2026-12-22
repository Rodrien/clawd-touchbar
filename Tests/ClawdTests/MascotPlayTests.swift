#if canImport(XCTest)
import XCTest
@testable import Clawd

final class MascotPlayTests: XCTestCase {

    // MARK: - Meeting

    private func walker(_ x: CGFloat, _ direction: CGFloat, reach: CGFloat = 20) -> MascotPlay.Walker {
        MascotPlay.Walker(centerX: x, direction: direction, reach: reach)
    }

    func testMeets_onlyWhenWalkingIntoEachOtherWithinReach() {
        XCTAssertTrue(MascotPlay.meets(walker(100, 1), walker(140, -1)))
        XCTAssertTrue(MascotPlay.meets(walker(140, -1), walker(100, 1)), "order doesn't matter")
        XCTAssertFalse(MascotPlay.meets(walker(100, 1), walker(141, -1)), "hands not touching yet")
        XCTAssertFalse(MascotPlay.meets(walker(100, -1), walker(120, 1)), "walking apart")
        XCTAssertFalse(MascotPlay.meets(walker(100, 1), walker(120, 1)), "one behind the other")
    }

    // MARK: - Flying

    func testFly_dropFallsAndLands() {
        var flight = MascotPlay.Flight(x: 100, y: 300, vx: 0, vy: 0)
        var landed = false
        for _ in 0..<200 where !landed {
            (flight, landed) = MascotPlay.fly(flight, dt: 0.03, xRange: 0...1000, maxY: 800)
        }
        XCTAssertTrue(landed)
        XCTAssertEqual(flight, MascotPlay.Flight(x: 100, y: 0, vx: 0, vy: 0))
    }

    func testFly_hardThrowBouncesBeforeLanding() {
        let (flight, landed) = MascotPlay.fly(MascotPlay.Flight(x: 100, y: 5, vx: 0, vy: -1500),
                                              dt: 0.03, xRange: 0...1000, maxY: 800)
        XCTAssertFalse(landed)
        XCTAssertEqual(flight.y, 0)
        XCTAssertGreaterThan(flight.vy, MascotPlay.landingSpeed, "bounced back up")
    }

    func testFly_bouncesOffWallsAndCeiling() {
        let (wall, _) = MascotPlay.fly(MascotPlay.Flight(x: 990, y: 400, vx: 1000, vy: 0),
                                       dt: 0.03, xRange: 0...1000, maxY: 800)
        XCTAssertEqual(wall.x, 1000)
        XCTAssertLessThan(wall.vx, 0)
        let (ceiling, _) = MascotPlay.fly(MascotPlay.Flight(x: 500, y: 790, vx: 0, vy: 2000),
                                          dt: 0.03, xRange: 0...1000, maxY: 800)
        XCTAssertEqual(ceiling.y, 800)
        XCTAssertLessThan(ceiling.vy, 0)
    }

    func testThrowVelocity_fromRecentSamples_capped() {
        XCTAssertEqual(MascotPlay.throwVelocity(samples: []), .zero)
        let flick = MascotPlay.throwVelocity(samples: [
            (0.00, NSPoint(x: 0, y: 0)),       // too old to count
            (0.50, NSPoint(x: 100, y: 0)),
            (0.55, NSPoint(x: 120, y: 10)),
        ])
        XCTAssertEqual(flick.dx, 400, accuracy: 0.01)
        XCTAssertEqual(flick.dy, 200, accuracy: 0.01)
        let wild = MascotPlay.throwVelocity(samples: [(0, NSPoint(x: 0, y: 0)), (0.01, NSPoint(x: 500, y: 0))])
        XCTAssertEqual(hypot(wild.dx, wild.dy), MascotPlay.maxThrowSpeed, accuracy: 0.01)
        let heldStill = MascotPlay.throwVelocity(samples: [(0, NSPoint(x: 0, y: 0)), (1, NSPoint(x: 50, y: 0))])
        XCTAssertEqual(heldStill, .zero, "paused before letting go: just drop")
    }

    func testLandingLane_theOneUnderfootElseTheNearest() {
        let lanes: [ClosedRange<CGFloat>] = [8...400, 1040...1432]
        XCTAssertEqual(MascotPlay.landingLane(x: 100, width: 36, lanes: lanes), 0)
        XCTAssertEqual(MascotPlay.landingLane(x: 1100, width: 36, lanes: lanes), 1)
        XCTAssertEqual(MascotPlay.landingLane(x: 500, width: 36, lanes: lanes), 0, "on the Dock, nearer the left")
        XCTAssertEqual(MascotPlay.landingLane(x: 900, width: 36, lanes: lanes), 1)
        XCTAssertNil(MascotPlay.landingLane(x: 0, width: 36, lanes: []))
    }

    func testSquash_keepsTheBottomCentreInPlace() {
        let size = CGSize(width: 60, height: 40)
        for anchor in [CGPoint(x: 0, y: 0), CGPoint(x: 0.5, y: 0.5)] {
            let t = MascotPlay.squash(sx: 1.3, sy: 0.6, size: size, anchor: anchor)
            // Bottom centre relative to the anchor, through the transform.
            let p = CGPoint(x: size.width / 2 - anchor.x * size.width, y: -anchor.y * size.height)
            let x = p.x * t.m11 + p.y * t.m21 + t.m41
            let y = p.x * t.m12 + p.y * t.m22 + t.m42
            XCTAssertEqual(x, p.x, accuracy: 0.001, "anchor \(anchor)")
            XCTAssertEqual(y, p.y, accuracy: 0.001, "anchor \(anchor)")
        }
    }
}

final class MascotTroupePlayTests: XCTestCase {

    private let metrics = MascotTroupe.Metrics(
        pointsPerSpritePixel: 0.5, footprint: NSSize(width: 36, height: 32),
        subagentScale: 0.75, speeds: 1...1, restingStates: [.sleeping])
    private var now: TimeInterval = 100
    private var playful = true

    private func troupe(lanes: [ClosedRange<CGFloat>] = [8...1432]) -> MascotTroupe {
        MascotTroupe(view: NSView(frame: NSRect(x: 0, y: 0, width: 1440, height: 800)),
                     metrics: metrics, lanes: lanes,
                     playful: { [unowned self] in self.playful }, clock: { [unowned self] in self.now })
    }

    /// Two Clawds in one lane, `gap` apart centre to centre, walking towards each other.
    private func pair(_ t: MascotTroupe, gap: CGFloat, states: (ClawdState, ClawdState) = (.idle, .idle)) {
        t.add(id: "a", colorSlot: 0, isSubagent: false)
        t.add(id: "b", colorSlot: 1, isSubagent: false)
        t.set(state: states.0, tool: nil, id: "a")
        t.set(state: states.1, tool: nil, id: "b")
        let a = t.mascots["a"]!, b = t.mascots["b"]!
        a.x = 500; a.direction = 1
        b.x = 500 + gap; b.direction = -1
    }

    private func isHighFiving(_ mascot: MascotTroupe.Mascot?) -> Bool {
        if case .highFive = mascot?.activity { return true }
        return false
    }

    func testHighFive_whenTwoIdleClawdsMeet_thenTheyWalkApart() {
        let t = troupe()
        pair(t, gap: 60)   // reach is 88 px × 0.5 = 44 pt
        t.tick()
        XCTAssertFalse(isHighFiving(t.mascots["a"]))
        for _ in 0..<10 { t.tick() }
        XCTAssertTrue(isHighFiving(t.mascots["a"]))
        XCTAssertTrue(isHighFiving(t.mascots["b"]))

        let x = t.mascots["a"]!.x
        t.tick()
        XCTAssertEqual(t.mascots["a"]!.x, x, "stopped for the high-five")

        now += MascotPlay.highFiveDuration
        t.tick()
        XCTAssertEqual(t.mascots["a"]!.activity, .none)
        XCTAssertEqual(t.mascots["a"]!.direction, -1, "left one heads back left")
        XCTAssertEqual(t.mascots["b"]!.direction, 1)
    }

    func testHighFive_cooldown_busyClawds_andTheSwitch() {
        let t = troupe()
        pair(t, gap: 40)
        t.tick()
        XCTAssertTrue(isHighFiving(t.mascots["a"]))
        now += MascotPlay.highFiveDuration
        t.tick()
        // Turned straight back into each other: still cooling down.
        t.mascots["a"]!.direction = 1
        t.mascots["b"]!.direction = -1
        t.mascots["b"]!.x = t.mascots["a"]!.x + 40
        t.tick()
        XCTAssertFalse(isHighFiving(t.mascots["a"]))

        let busy = troupe()
        pair(busy, gap: 40, states: (.idle, .working))
        busy.tick()
        XCTAssertFalse(isHighFiving(busy.mascots["a"]), "a working Clawd walks on by")

        playful = false
        let off = troupe()
        pair(off, gap: 40)
        off.tick()
        XCTAssertFalse(isHighFiving(off.mascots["a"]))
    }

    func testHighFive_endsAtOnceWhenTheSessionMovesOn() {
        let t = troupe()
        pair(t, gap: 40)
        t.tick()
        XCTAssertTrue(isHighFiving(t.mascots["a"]))
        t.set(state: .asking, tool: nil, id: "a")
        XCTAssertEqual(t.mascots["a"]!.activity, .none)
        XCTAssertTrue(isHighFiving(t.mascots["b"]), "the other one finishes alone")
    }

    func testCompaction_squeezesUntilDone_thenPops() throws {
        let t = troupe()
        t.add(id: "a", colorSlot: 0, isSubagent: false)
        let layer = try XCTUnwrap(t.mascots["a"]?.view.layer)
        t.set(state: .working, tool: StateMachine.compactTool, id: "a")
        XCTAssertNotNil(layer.animation(forKey: MascotPlay.squeezeKey))
        t.set(state: .working, tool: StateMachine.compactTool, id: "a")   // a repeat changes nothing
        XCTAssertNotNil(layer.animation(forKey: MascotPlay.squeezeKey))
        t.set(state: .happy, tool: nil, id: "a")
        XCTAssertNil(layer.animation(forKey: MascotPlay.squeezeKey))
        XCTAssertNotNil(layer.animation(forKey: MascotPlay.springKey))

        t.set(state: .working, tool: "Bash", id: "a")
        XCTAssertNil(layer.animation(forKey: MascotPlay.squeezeKey), "ordinary work doesn't squeeze")
    }

    func testThrow_heldClawdStaysPut_thenFliesLandsAndWalksHome() throws {
        let t = troupe(lanes: [8...400, 1040...1432])
        t.add(id: "a", colorSlot: 0, isSubagent: false)
        let a = try XCTUnwrap(t.mascots["a"])
        XCTAssertTrue(t.beginHold(id: "a"))
        XCTAssertTrue(t.hasAirborne)
        t.moveHeld(id: "a", to: NSPoint(x: 600, y: 300))
        t.tick()
        XCTAssertEqual(a.x, 600)
        XCTAssertEqual(a.y, 300)
        XCTAssertEqual(t.mascot(at: NSPoint(x: 610, y: 310)), "a", "clickable where it is")

        t.release(id: "a", velocity: CGVector(dx: 300, dy: 400))
        var ticks = 0
        while t.hasAirborne && ticks < 500 { t.tick(); ticks += 1 }
        XCTAssertFalse(t.hasAirborne, "landed")
        XCTAssertEqual(a.y, 0)
        XCTAssertGreaterThan(a.x, 600, "carried on sideways")
        XCTAssertEqual(a.lane, 1, "the nearer lane")

        // Landed on the Dock (between lanes): walks home, even if asleep.
        t.set(state: .sleeping, tool: nil, id: "a")
        for _ in 0..<500 { t.tick() }
        let home = MascotWalk.bounds(width: a.size.width, lane: t.lanes[1])
        XCTAssertTrue(home.contains(a.x))
    }

    func testThrow_stateChangesWhileAirborne_showOnLanding() throws {
        let t = troupe()
        t.add(id: "a", colorSlot: 0, isSubagent: false)
        t.beginHold(id: "a")
        t.set(state: .working, tool: StateMachine.compactTool, id: "a")
        let layer = try XCTUnwrap(t.mascots["a"]?.view.layer)
        XCTAssertNil(layer.animation(forKey: MascotPlay.squeezeKey), "no squeezing in mid-air")
        t.release(id: "a", velocity: .zero)
        t.tick()
        XCTAssertFalse(t.hasAirborne)
        XCTAssertEqual(t.mascots["a"]?.state, .working)
        XCTAssertNotNil(layer.animation(forKey: MascotPlay.squeezeKey), "squeezing once down")
    }
}
#endif
