import AppKit
import CoreImage

/// Walking and hit-testing rules shared by every stage, free of views so
/// tests can drive them. All x values are a mascot's walking-box left edge.
enum MascotWalk {
    /// Where a mascot `width` wide may stand in `lane`. A lane narrower than
    /// the mascot pins it to the lane's centre.
    static func bounds(width: CGFloat, lane: ClosedRange<CGFloat>) -> ClosedRange<CGFloat> {
        let maxX = lane.upperBound - width
        if maxX >= lane.lowerBound { return lane.lowerBound...maxX }
        let centred = (lane.lowerBound + lane.upperBound - width) / 2
        return centred...centred
    }

    /// One walking step, turning around at the lane's ends.
    static func step(x: CGFloat, direction: CGFloat, speed: CGFloat, width: CGFloat,
                     lane: ClosedRange<CGFloat>) -> (x: CGFloat, direction: CGFloat) {
        let range = bounds(width: width, lane: lane)
        let next = x + speed * direction
        if next >= range.upperBound { return (range.upperBound, -1) }
        if next <= range.lowerBound { return (range.lowerBound, 1) }
        return (next, direction)
    }

    /// The sprite's frame: centred on the walking box, standing on `groundY`,
    /// and kept inside the lane when it fits (props such as bubbles and
    /// confetti make some sprites much wider than the box), else at least
    /// inside `stage`, so it isn't cut off at the screen edge.
    static func spriteFrame(boxX: CGFloat, boxWidth: CGFloat, spriteSize: NSSize,
                            lane: ClosedRange<CGFloat>, stage: ClosedRange<CGFloat>? = nil,
                            groundY: CGFloat = 0) -> NSRect {
        var x = boxX + boxWidth / 2 - spriteSize.width / 2
        for bounds in [lane, stage].compactMap({ $0 })
        where spriteSize.width <= bounds.upperBound - bounds.lowerBound {
            x = min(max(x, bounds.lowerBound), bounds.upperBound - spriteSize.width)
            break
        }
        return NSRect(x: x, y: groundY, width: spriteSize.width, height: spriteSize.height)
    }

    /// Touch Bar taps only have an x that matters: the mascot whose frame,
    /// widened by `slop`, covers it. The closest centre wins.
    static func hit(x: CGFloat, frames: [String: NSRect], slop: CGFloat) -> String? {
        frames
            .filter { _, frame in frame.minX - slop <= x && x <= frame.maxX + slop }
            .min { abs($0.value.midX - x) < abs($1.value.midX - x) }?
            .key
    }

    /// The mascot whose box contains `point`; the closest centre wins.
    static func hit(point: NSPoint, boxes: [String: NSRect]) -> String? {
        func distance(_ r: NSRect) -> CGFloat { hypot(r.midX - point.x, r.midY - point.y) }
        return boxes
            .filter { $0.value.contains(point) }
            .min { distance($0.value) < distance($1.value) }?
            .key
    }

    /// Lanes for mascots standing at `xs` when the lanes change: everyone is
    /// dealt out again, left to right, each to the lane with the most room per
    /// mascot so far. Keeping old lane numbers instead piled everyone into
    /// lane 0 after switching from one lane (Along the Dock) to two.
    static func distribute(xs: [CGFloat], lanes: [ClosedRange<CGFloat>]) -> [Int] {
        guard !lanes.isEmpty else { return xs.map { _ in 0 } }
        var counts = Array(repeating: 0, count: lanes.count)
        var result = Array(repeating: 0, count: xs.count)
        for i in xs.indices.sorted(by: { xs[$0] < xs[$1] }) {
            let lane = pickLane(lanes: lanes, counts: counts) ?? 0
            counts[lane] += 1
            result[i] = lane
        }
        return result
    }

    /// The neighbouring lane a mascot that just reached the `upper` (or lower)
    /// end of `lane` hops to, as if walking behind the Dock: only when that
    /// lane has fewer mascots, so lanes even out and a lone Clawd roams both
    /// sides. Lanes are ordered left to right.
    static func hop(from lane: Int, upper: Bool, counts: [Int]) -> Int? {
        let target = upper ? lane + 1 : lane - 1
        guard counts.indices.contains(target), counts.indices.contains(lane),
              counts[target] < counts[lane] else { return nil }
        return target
    }

    /// Lane for a newcomer: the one with the most room per mascot.
    static func pickLane(lanes: [ClosedRange<CGFloat>], counts: [Int]) -> Int? {
        lanes.indices.max { a, b in
            let roomA = (lanes[a].upperBound - lanes[a].lowerBound) / CGFloat((counts.indices.contains(a) ? counts[a] : 0) + 1)
            let roomB = (lanes[b].upperBound - lanes[b].lowerBound) / CGFloat((counts.indices.contains(b) ? counts[b] : 0) + 1)
            return roomA < roomB
        }
    }
}

/// The walking Clawds inside one view: sprites, tints, walking and
/// hit-testing. The Touch Bar stage and the desktop pet window each own one,
/// with their own `Metrics`; everything else is shared.
final class MascotTroupe {

    struct Metrics {
        /// Every sprite is drawn at this many points per GIF pixel. All
        /// upstream sprites draw Clawd at the same pixel size, so one fixed
        /// scale keeps him the same size in every state.
        var pointsPerSpritePixel: CGFloat
        /// A session mascot's walking box: spacing, walking bounds, and the
        /// click target on the desktop. The sprite is centred on it.
        var footprint: NSSize
        /// Subagent mascots render at this fraction of a session mascot's size.
        var subagentScale: CGFloat = 0.75
        /// Points per tick. Slightly different speeds keep several mascots
        /// from marching in lockstep.
        var speeds: ClosedRange<CGFloat>
        var tickInterval: TimeInterval = 0.03
        /// States in which a mascot stands still instead of walking.
        var restingStates: Set<ClawdState> = []
        /// Tick interval while every mascot rests, to save energy. nil keeps
        /// `tickInterval`.
        var restingTickInterval: TimeInterval?
        /// Nearest-neighbour scaling and frames on the pixel grid, for pixel
        /// art blown up on a desktop.
        var crisp = false
    }

    /// CIHueAdjust angles (radians) per colour slot. Slot 0 keeps Clawd's own
    /// orange; the rest are spread so neighbouring slots read as distinct.
    static let hueAngles: [CGFloat] = [0, 2.4, -2.0, 1.2, -0.9, 3.1, 0.6, -1.4]

    /// Shows an outfit over the sprite. Its layer's contents belong to
    /// SpriteAnimator, so AppKit is told it draws nothing; clicks go to the
    /// stage, as they do for the sprite.
    final class OutfitView: NSView {
        override var wantsUpdateLayer: Bool { true }
        override func updateLayer() {}
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    final class Mascot {
        /// What the stage moves, fades and hit-tests: the sprite (tinted) with
        /// its outfit (never tinted) on top, both filling it.
        let view = NSView()
        let imageView: NSImageView
        let outfitView: OutfitView
        let animator: SpriteAnimator
        /// The tool behind the current sprite, to pick it again when re-dressing.
        var tool: String?
        let size: NSSize
        var x: CGFloat
        var direction: CGFloat
        let speed: CGFloat
        var lane: Int
        var state: ClawdState = .idle
        /// Height of the box's bottom above the ground: 0 unless thrown.
        var y: CGFloat = 0
        /// What the Clawd is doing besides showing its session's state.
        var activity: Activity = .none
        /// No high-fives before this time (`MascotTroupe.clock`).
        var nextPlay: TimeInterval = 0
        /// The compaction squeeze is running.
        var compacting = false

        enum Activity: Equatable {
            case none
            /// Stopped, jumping with a neighbour, until this time.
            case highFive(until: TimeInterval)
            /// Being dragged around the desktop.
            case held
            /// Thrown, with this velocity in points per second.
            case flying(vx: CGFloat, vy: CGFloat)
        }

        var isAirborne: Bool {
            switch activity {
            case .held, .flying: return true
            case .none, .highFive: return false
            }
        }

        init(size: NSSize, x: CGFloat, direction: CGFloat, speed: CGFloat, lane: Int,
             outfit: @escaping () -> Outfit? = { Outfit.current() }, spriteBundle: Bundle = .main) {
            let imageView = NSImageView(), outfitView = OutfitView()
            self.imageView = imageView
            self.outfitView = outfitView
            animator = SpriteAnimator(imageView: imageView, overlayView: outfitView,
                                      outfit: outfit, bundle: spriteBundle)
            self.size = size
            self.x = x
            self.direction = direction
            self.speed = speed
            self.lane = lane
            view.wantsLayer = true
            for subview in [imageView, outfitView] as [NSView] {
                subview.frame = view.bounds
                subview.autoresizingMask = [.width, .height]
                view.addSubview(subview)
            }
        }
    }

    let view: NSView
    let metrics: Metrics
    private(set) var mascots: [String: Mascot] = [:]
    /// Called after every tick, once mascots have moved.
    var onTick: (() -> Void)?
    private var timer: Timer?
    private var running = false
    private var outfitObserver: NSObjectProtocol?
    /// What the Clawd with this id wears; asked on every sprite change.
    private let outfit: (String) -> Outfit?
    /// Where the sprites come from (tests point it at the repo).
    private let spriteBundle: Bundle
    /// Whether Clawds high-five when they meet; asked every tick.
    private let playful: () -> Bool
    /// Seconds, for high-five timing (tests drive their own).
    private let clock: () -> TimeInterval

    /// Walkable x ranges in `view`. Mascots are spread over them and stay in
    /// theirs; changing the lanes moves anyone left outside.
    var lanes: [ClosedRange<CGFloat>] {
        didSet { if lanes != oldValue { relane(redistribute: lanes.count != oldValue.count) } }
    }

    /// `outfit`, `spriteBundle`, `playful` and `clock` are for tests; the app
    /// uses the defaults.
    init(view: NSView, metrics: Metrics, lanes: [ClosedRange<CGFloat>],
         outfit: @escaping (String) -> Outfit? = { Outfit.current(for: $0) }, spriteBundle: Bundle = .main,
         playful: @escaping () -> Bool = { Preferences.playfulClawds },
         clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.view = view
        self.outfit = outfit
        self.spriteBundle = spriteBundle
        self.playful = playful
        self.clock = clock
        self.metrics = metrics
        self.lanes = lanes
        outfitObserver = NotificationCenter.default.addObserver(
            forName: Outfit.didChange, object: nil, queue: .main
        ) { [weak self] _ in self?.redress() }
    }

    deinit {
        outfitObserver.map(NotificationCenter.default.removeObserver)
    }

    // MARK: - Mascots

    /// Adds a mascot unless one with this id is already here. Returns whether it did.
    @discardableResult
    func add(id: String, colorSlot: Int, isSubagent: Bool) -> Bool {
        guard mascots[id] == nil, !lanes.isEmpty else { return false }
        let scale = isSubagent ? metrics.subagentScale : 1
        let size = NSSize(width: metrics.footprint.width * scale, height: metrics.footprint.height * scale)
        let lane = MascotWalk.pickLane(lanes: lanes, counts: laneCounts()) ?? 0
        let range = MascotWalk.bounds(width: size.width, lane: lanes[lane])
        let mascot = Mascot(
            size: size,
            x: CGFloat.random(in: range),
            direction: Bool.random() ? 1 : -1,
            speed: CGFloat.random(in: metrics.speeds),
            lane: lane,
            outfit: { [outfit] in outfit(id) },
            spriteBundle: spriteBundle
        )
        let angle = Self.hueAngles[colorSlot % Self.hueAngles.count]
        if angle != 0, let filter = CIFilter(name: "CIHueAdjust") {
            filter.setValue(angle, forKey: kCIInputAngleKey)
            mascot.imageView.layerUsesCoreImageFilters = true
            mascot.imageView.contentFilters = [filter]
        }
        mascot.animator.set(state: .idle, animated: false)
        layout(mascot)
        mascot.view.alphaValue = 0
        view.addSubview(mascot.view)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.3
            mascot.view.animator().alphaValue = 1
        }
        mascots[id] = mascot
        updateTimer()
        return true
    }

    /// Fades a mascot out. Returns whether there was one.
    @discardableResult
    func remove(id: String) -> Bool {
        guard let mascot = mascots.removeValue(forKey: id) else { return false }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.3
            mascot.view.animator().alphaValue = 0
        }, completionHandler: {
            mascot.view.removeFromSuperview()
        })
        updateTimer()
        return true
    }

    /// Drops every mascot at once, with no fade.
    func removeAll() {
        for mascot in mascots.values { mascot.view.removeFromSuperview() }
        mascots.removeAll()
        updateTimer()
    }

    /// `tool` is the Claude Code tool name from PreToolUse; the animator uses
    /// it to pick a tool-specific sprite.
    ///
    /// A new state ends a high-five (the session needs showing). A Clawd in
    /// the air keeps flailing and shows it on landing.
    func set(state: ClawdState, tool: String?, id: String) {
        guard let mascot = mascots[id] else { return }
        mascot.state = state
        mascot.tool = tool
        if case .highFive = mascot.activity { mascot.activity = .none }
        if !mascot.isAirborne { showSprite(mascot) }
        updateTimer()
    }

    func setAll(state: ClawdState) {
        for mascot in mascots.values {
            mascot.state = state
            mascot.tool = nil
            if case .highFive = mascot.activity { mascot.activity = .none }
            if !mascot.isAirborne { showSprite(mascot) }
        }
        updateTimer()
    }

    /// Shows every mascot's sprite again, in whatever Clawd wears now.
    func redress() {
        for mascot in mascots.values { showSprite(mascot) }
    }

    /// The sprite for what the mascot is doing: flailing in the air, jumping
    /// in a high-five, else its session's state. Then the size it needs
    /// (resting mascots don't move, but a new sprite may be another size)
    /// and the compaction squeeze.
    private func showSprite(_ mascot: Mascot) {
        switch mascot.activity {
        case .held, .flying: mascot.animator.set(state: .waking, tool: nil)
        case .highFive: mascot.animator.set(state: .happy, tool: nil)
        case .none: mascot.animator.set(state: mascot.state, tool: mascot.tool)
        }
        layout(mascot)
        updateSqueeze(mascot)
    }

    /// Compaction (PreCompact) squeezes Clawd like an accordion until it's
    /// over, then he springs back up.
    private func updateSqueeze(_ mascot: Mascot) {
        let compacting = mascot.activity == .none
            && mascot.state == .working && mascot.tool == StateMachine.compactTool
        guard compacting != mascot.compacting, let layer = mascot.view.layer else { return }
        mascot.compacting = compacting
        if compacting {
            layer.add(MascotPlay.squeeze(for: layer), forKey: MascotPlay.squeezeKey)
        } else {
            layer.removeAnimation(forKey: MascotPlay.squeezeKey)
            if mascot.activity == .none {
                layer.add(MascotPlay.pop(for: layer), forKey: MascotPlay.springKey)
            }
        }
    }

    // MARK: - Walking

    /// Starts moving mascots. Combined with each GIF's own frame animation
    /// (SpriteAnimator plays it with Core Animation), it gives the impression of Clawd strolling
    /// left and right. Pattern adapted from avatsaev/touchbar_nyancat.
    func start() {
        running = true
        updateTimer()
    }

    func stop() {
        running = false
        updateTimer()
    }

    /// Standing still in its lane: nothing to move it until the state changes.
    private func isResting(_ mascot: Mascot) -> Bool {
        mascot.activity == .none && metrics.restingStates.contains(mascot.state) && isHome(mascot)
    }

    /// Inside its lane (a thrown Clawd may land outside and walk back).
    private func isHome(_ mascot: Mascot) -> Bool {
        guard lanes.indices.contains(mascot.lane) else { return true }
        return MascotWalk.bounds(width: mascot.size.width, lane: lanes[mascot.lane]).contains(mascot.x)
    }

    /// Runs the timer at walking speed while anyone walks, slower (if
    /// configured) while everyone rests, and not at all when stopped.
    private func updateTimer() {
        let interval: TimeInterval? = if !running {
            nil
        } else if let slow = metrics.restingTickInterval, mascots.values.allSatisfy(isResting) {
            slow
        } else {
            metrics.tickInterval
        }
        if timer?.timeInterval == interval, timer?.isValid == true { return }
        timer?.invalidate()
        timer = nil
        guard let interval else { return }
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in self?.tick() }
        timer.tolerance = interval * 0.1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// Exposed for tests: one step for every walking mascot, a physics step
    /// for thrown ones, and high-fives for any that meet.
    func tick() {
        let now = clock()
        var counts = laneCounts()
        for mascot in mascots.values {
            switch mascot.activity {
            case .held:
                continue
            case .flying(let vx, let vy):
                fly(mascot, vx: vx, vy: vy)
                continue
            case .highFive(let until):
                guard now >= until else { continue }
                mascot.activity = .none
                showSprite(mascot)
            case .none:
                break
            }
            guard lanes.indices.contains(mascot.lane), !isResting(mascot) else { continue }
            if !isHome(mascot) {
                walkHome(mascot)
                continue
            }
            let heading = mascot.direction
            (mascot.x, mascot.direction) = MascotWalk.step(
                x: mascot.x, direction: heading, speed: mascot.speed,
                width: mascot.size.width, lane: lanes[mascot.lane])
            // Turned at a lane end next to another lane: maybe carry on there.
            if lanes.count > 1, mascot.direction != heading,
               let target = MascotWalk.hop(from: mascot.lane, upper: heading > 0, counts: counts) {
                counts[mascot.lane] -= 1
                counts[target] += 1
                mascot.lane = target
                let range = MascotWalk.bounds(width: mascot.size.width, lane: lanes[target])
                mascot.x = heading > 0 ? range.lowerBound : range.upperBound
                mascot.direction = heading
            }
            layout(mascot)
        }
        if playful() { startHighFives(now: now) }
        onTick?()
    }

    /// Back to its lane, a little faster than strolling, after landing
    /// outside it (on the Dock, say).
    private func walkHome(_ mascot: Mascot) {
        let range = MascotWalk.bounds(width: mascot.size.width, lane: lanes[mascot.lane])
        let heading: CGFloat = mascot.x < range.lowerBound ? 1 : -1
        let next = mascot.x + mascot.speed * 1.5 * heading
        mascot.direction = heading
        mascot.x = heading > 0 ? min(next, range.lowerBound) : max(next, range.upperBound)
        layout(mascot)
    }

    // MARK: - High-fives

    /// Neighbours in a lane walking into each other, both free to play, stop
    /// and high-five, then walk off the way they came.
    private func startHighFives(now: TimeInterval) {
        let free = mascots.values.filter { mascot in
            mascot.activity == .none && MascotPlay.socialStates.contains(mascot.state)
                && !isResting(mascot) && isHome(mascot) && now >= mascot.nextPlay
        }
        for (_, group) in Dictionary(grouping: free, by: \.lane) where group.count > 1 {
            let sorted = group.sorted { $0.x < $1.x }
            var i = 0
            while i + 1 < sorted.count {
                let (a, b) = (sorted[i], sorted[i + 1])
                if MascotPlay.meets(walker(a), walker(b)) {
                    for (mascot, away) in [(a, CGFloat(-1)), (b, 1)] {
                        mascot.activity = .highFive(until: now + MascotPlay.highFiveDuration)
                        mascot.nextPlay = now + MascotPlay.highFiveDuration + MascotPlay.highFiveCooldown
                        mascot.direction = away
                        showSprite(mascot)
                    }
                    i += 2
                } else {
                    i += 1
                }
            }
        }
    }

    private func walker(_ mascot: Mascot) -> MascotPlay.Walker {
        let scale = mascot.size.height / metrics.footprint.height
        return MascotPlay.Walker(centerX: mascot.x + mascot.size.width / 2, direction: mascot.direction,
                                 reach: MascotPlay.reachPixels / 2 * metrics.pointsPerSpritePixel * scale)
    }

    // MARK: - Throwing

    /// Picks a Clawd up: it flails and stops walking until `release`. Also
    /// catches one in mid-air. Returns whether there was one.
    @discardableResult
    func beginHold(id: String) -> Bool {
        guard let mascot = mascots[id] else { return false }
        let wasAirborne = mascot.isAirborne
        mascot.activity = .held
        mascot.view.layer?.removeAnimation(forKey: MascotPlay.springKey)
        if !wasAirborne { showSprite(mascot) }
        updateTimer()
        return true
    }

    /// Moves a held Clawd's box (bottom-left corner) to `origin`, kept on stage.
    func moveHeld(id: String, to origin: NSPoint) {
        guard let mascot = mascots[id], mascot.activity == .held else { return }
        mascot.x = min(max(origin.x, 0), max(0, view.bounds.width - mascot.size.width))
        mascot.y = max(0, origin.y)
        layout(mascot)
    }

    /// Lets go of a held Clawd with `velocity` (points per second). It falls,
    /// bounces, and walks back to its lane once it lands.
    func release(id: String, velocity: CGVector) {
        guard let mascot = mascots[id], mascot.activity == .held else { return }
        mascot.activity = .flying(vx: velocity.dx, vy: velocity.dy)
        updateTimer()
    }

    /// Some Clawd is held or flying.
    var hasAirborne: Bool { mascots.values.contains(where: \.isAirborne) }

    private func fly(_ mascot: Mascot, vx: CGFloat, vy: CGFloat) {
        let (flight, landed) = MascotPlay.fly(
            MascotPlay.Flight(x: mascot.x, y: mascot.y, vx: vx, vy: vy),
            dt: CGFloat(metrics.tickInterval),
            xRange: 0...max(0, view.bounds.width - mascot.size.width),
            maxY: max(0, view.bounds.height - mascot.view.frame.height))
        mascot.x = flight.x
        mascot.y = flight.y
        guard landed else {
            mascot.activity = .flying(vx: flight.vx, vy: flight.vy)
            layout(mascot)
            return
        }
        // Down: join the lane it landed in (or the nearest), squash, carry on.
        mascot.activity = .none
        mascot.y = 0
        if let lane = MascotPlay.landingLane(x: mascot.x, width: mascot.size.width, lanes: lanes) {
            mascot.lane = lane
        }
        showSprite(mascot)
        if let layer = mascot.view.layer {
            layer.add(MascotPlay.landing(for: layer), forKey: MascotPlay.springKey)
        }
        updateTimer()
    }

    private func laneCounts() -> [Int] {
        var counts = Array(repeating: 0, count: lanes.count)
        for mascot in mascots.values where counts.indices.contains(mascot.lane) { counts[mascot.lane] += 1 }
        return counts
    }

    /// After the lanes change, pull every mascot back inside its lane. When the
    /// number of lanes changed, deal everyone out again so they spread over
    /// all of them; otherwise (the Dock's ends moved a little) each keeps its
    /// lane unless it's gone.
    private func relane(redistribute: Bool) {
        guard !lanes.isEmpty else { return }
        if redistribute {
            let all = Array(mascots.values)
            for (mascot, lane) in zip(all, MascotWalk.distribute(xs: all.map(\.x), lanes: lanes)) {
                mascot.lane = lane
            }
        }
        for mascot in mascots.values {
            if !lanes.indices.contains(mascot.lane) {
                mascot.lane = MascotWalk.pickLane(lanes: lanes, counts: laneCounts()) ?? 0
            }
            let range = MascotWalk.bounds(width: mascot.size.width, lane: lanes[mascot.lane])
            if redistribute && !range.contains(mascot.x) {
                // Dealt to another lane: a random spot, not a pile-up at its end.
                mascot.x = CGFloat.random(in: range)
            } else {
                mascot.x = min(max(mascot.x, range.lowerBound), range.upperBound)
            }
            layout(mascot)
        }
    }

    /// Sprite at fixed scale, standing on the ground (y = 0), centred on the
    /// mascot's walking box and kept in its lane. The image view matches the
    /// GIF's aspect exactly, so there is no letterbox padding to compensate for.
    /// A Clawd in the air or walking home is kept on stage, not in its lane.
    private func layout(_ mascot: Mascot) {
        guard lanes.indices.contains(mascot.lane) else { return }
        let scale = mascot.size.height / metrics.footprint.height   // 1, or subagentScale
        let pixels = mascot.animator.currentSpriteSize
        let sprite = NSSize(width: pixels.width * metrics.pointsPerSpritePixel * scale,
                            height: pixels.height * metrics.pointsPerSpritePixel * scale)
        let stage = 0...max(0, view.bounds.width)
        let lane = mascot.isAirborne || !isHome(mascot) ? stage : lanes[mascot.lane]
        var frame = MascotWalk.spriteFrame(boxX: mascot.x, boxWidth: mascot.size.width,
                                           spriteSize: sprite, lane: lane,
                                           stage: stage, groundY: mascot.y)
        if metrics.crisp {
            if view.window != nil {
                frame = view.backingAlignedRect(frame, options: .alignAllEdgesNearest)
            }
            mascot.view.layer.map(Self.useNearestFilter)
        }
        mascot.view.frame = frame
    }

    /// SpriteAnimator plays frames on the image view's own layer; the walk
    /// also covers any sublayers AppKit adds, checked each layout. Setting a
    /// filter only when different keeps ticks cheap.
    ///
    /// Enlarging uses nearest-neighbour so pixels stay square. Shrinking (the
    /// smaller desktop sizes, below one device pixel per sprite pixel) uses
    /// linear filtering: nearest would drop whole rows and columns of pixels.
    private static func useNearestFilter(_ layer: CALayer) {
        if layer.magnificationFilter != .nearest { layer.magnificationFilter = .nearest }
        if layer.minificationFilter != .linear { layer.minificationFilter = .linear }
        for sublayer in layer.sublayers ?? [] { useNearestFilter(sublayer) }
    }

    // MARK: - Hit-testing

    /// The mascot under `x`, judged by sprite frames widened by `slop`
    /// (Touch Bar taps: mascots are small and moving).
    func mascot(atX x: CGFloat, slop: CGFloat) -> String? {
        MascotWalk.hit(x: x, frames: mascots.mapValues { $0.view.frame }, slop: slop)
    }

    /// The mascot whose walking box (on the ground, or wherever it was
    /// thrown) contains `point`.
    func mascot(at point: NSPoint) -> String? {
        MascotWalk.hit(point: point, boxes: hitBoxes())
    }

    func hitBoxes() -> [String: NSRect] {
        mascots.mapValues { NSRect(x: $0.x, y: $0.y, width: $0.size.width, height: $0.size.height) }
    }

    /// Quick dip in opacity so the tap visibly registered.
    func flash(id: String) {
        guard let mascot = mascots[id] else { return }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.1
            mascot.view.animator().alphaValue = 0.35
        }, completionHandler: {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.2
                mascot.view.animator().alphaValue = 1
            }
        })
    }
}
