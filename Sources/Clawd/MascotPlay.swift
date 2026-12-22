import AppKit
import QuartzCore

/// Clawds playing: high-fives when two meet, being thrown around the desktop,
/// and the squash-and-stretch that goes with compaction and landings. Rules
/// here are free of views so tests can drive them; `MascotTroupe` applies them.
enum MascotPlay {

    // MARK: - High-fives

    /// States in which a Clawd is free to play. Busy ones (thinking, working,
    /// asking, error) walk past each other so their state stays readable.
    static let socialStates: Set<ClawdState> = [.idle, .awaiting]

    /// How long a high-five lasts: both stop and jump with the happy sprite.
    static let highFiveDuration: TimeInterval = 1.6
    /// A Clawd who just high-fived won't again for this long, so a crowded
    /// lane doesn't turn into nonstop clapping.
    static let highFiveCooldown: TimeInterval = 30

    /// Clawd's body with arms out, in GIF pixels: two Clawds this far apart
    /// (centre to centre) are touching hands.
    static let reachPixels: CGFloat = 88

    /// One walker on a lane, as far as meeting goes.
    struct Walker {
        var centerX: CGFloat
        var direction: CGFloat
        /// Points from the centre to the fingertips.
        var reach: CGFloat
    }

    /// Whether `a` and `b` are walking into each other and close enough to
    /// touch hands. Order doesn't matter.
    static func meets(_ a: Walker, _ b: Walker) -> Bool {
        let (left, right) = a.centerX <= b.centerX ? (a, b) : (b, a)
        guard left.direction > 0, right.direction < 0 else { return false }
        return right.centerX - left.centerX <= left.reach + right.reach
    }

    // MARK: - Throwing

    /// Points per second squared. A Clawd thrown from the Dock to the middle
    /// of a laptop screen is airborne for about a second.
    static let gravity: CGFloat = 2600
    /// Share of the speed kept when bouncing off the ground, walls or ceiling.
    static let bounciness: CGFloat = 0.45
    /// Share of the sideways speed kept on each bounce off the ground.
    static let groundGrip: CGFloat = 0.7
    /// Below this upward speed after a bounce, Clawd stays down.
    static let landingSpeed: CGFloat = 160
    /// Fastest throw, in points per second, so a flick can't fling him into
    /// a blur.
    static let maxThrowSpeed: CGFloat = 3200

    /// A Clawd in the air. `x` is the walking box's left edge, `y` its bottom
    /// above the ground, both in stage points.
    struct Flight: Equatable {
        var x: CGFloat
        var y: CGFloat
        var vx: CGFloat
        var vy: CGFloat
    }

    /// One physics step. `xRange` holds the box's left edge on the stage and
    /// `maxY` its bottom under the ceiling. Returns where it ended up and
    /// whether it came to rest on the ground.
    static func fly(_ f: Flight, dt: CGFloat, xRange: ClosedRange<CGFloat>,
                    maxY: CGFloat) -> (flight: Flight, landed: Bool) {
        var f = f
        f.vy -= gravity * dt
        f.x += f.vx * dt
        f.y += f.vy * dt
        if f.x < xRange.lowerBound {
            f.x = xRange.lowerBound
            f.vx = abs(f.vx) * bounciness
        } else if f.x > xRange.upperBound {
            f.x = xRange.upperBound
            f.vx = -abs(f.vx) * bounciness
        }
        if f.y > maxY, maxY > 0 {
            f.y = maxY
            f.vy = -abs(f.vy) * bounciness
        }
        guard f.y <= 0 else { return (f, false) }
        f.y = 0
        f.vy = abs(f.vy) * bounciness
        f.vx *= groundGrip
        if f.vy < landingSpeed {
            f.vy = 0
            f.vx = 0
            return (f, true)
        }
        return (f, false)
    }

    /// Release speed from recent pointer positions (oldest first): the
    /// distance covered over the last `window` seconds, capped at
    /// `maxThrowSpeed`. Holding still before letting go drops him in place.
    static func throwVelocity(samples: [(time: TimeInterval, point: NSPoint)],
                              window: TimeInterval = 0.08) -> CGVector {
        guard let last = samples.last else { return .zero }
        let recent = samples.filter { last.time - $0.time <= window }
        guard let first = recent.first, last.time - first.time > 0.005 else { return .zero }
        let dt = CGFloat(last.time - first.time)
        var v = CGVector(dx: (last.point.x - first.point.x) / dt, dy: (last.point.y - first.point.y) / dt)
        let speed = hypot(v.dx, v.dy)
        if speed > maxThrowSpeed {
            v.dx *= maxThrowSpeed / speed
            v.dy *= maxThrowSpeed / speed
        }
        return v
    }

    /// The lane a Clawd landing with its box at `x` belongs to: the one it
    /// stands in, else the nearest.
    static func landingLane(x: CGFloat, width: CGFloat, lanes: [ClosedRange<CGFloat>]) -> Int? {
        let center = x + width / 2
        return lanes.indices.min { a, b in
            distance(center, lanes[a]) < distance(center, lanes[b])
        }
    }

    private static func distance(_ x: CGFloat, _ range: ClosedRange<CGFloat>) -> CGFloat {
        x < range.lowerBound ? range.lowerBound - x : x > range.upperBound ? x - range.upperBound : 0
    }

    // MARK: - Squash and stretch

    /// Animation keys on a mascot's view layer.
    static let squeezeKey = "clawd.squeeze"
    static let springKey = "clawd.spring"

    /// A transform scaling a layer of `size` by (sx, sy) about its
    /// bottom centre, so Clawd stays standing where he is, wherever the
    /// layer's anchor point is.
    static func squash(sx: CGFloat, sy: CGFloat, size: CGSize, anchor: CGPoint) -> CATransform3D {
        let dx = size.width / 2 - anchor.x * size.width
        let dy = -anchor.y * size.height
        return CATransform3DConcat(CATransform3DMakeScale(sx, sy, 1),
                                   CATransform3DMakeTranslation((1 - sx) * dx, (1 - sy) * dy, 0))
    }

    /// Compaction: Clawd squeezes down like an accordion and springs back,
    /// over and over, while the conversation is being compacted.
    static func squeeze(for layer: CALayer) -> CAAnimation {
        keyframes(for: layer, [(1, 1), (1.16, 0.66), (1.16, 0.66), (0.94, 1.1), (1, 1), (1, 1)],
                  times: [0, 0.3, 0.55, 0.72, 0.85, 1], duration: 1.4, repeats: true)
    }

    /// Compaction done: one big boing.
    static func pop(for layer: CALayer) -> CAAnimation {
        keyframes(for: layer, [(1.16, 0.66), (0.86, 1.22), (1.06, 0.94), (1, 1)],
                  times: [0, 0.35, 0.7, 1], duration: 0.5, repeats: false)
    }

    /// Touching down after a throw: a quick squash that wobbles out.
    static func landing(for layer: CALayer) -> CAAnimation {
        keyframes(for: layer, [(1.28, 0.68), (0.94, 1.1), (1.03, 0.97), (1, 1)],
                  times: [0, 0.4, 0.75, 1], duration: 0.4, repeats: false)
    }

    private static func keyframes(for layer: CALayer, _ scales: [(CGFloat, CGFloat)], times: [NSNumber],
                                  duration: CFTimeInterval, repeats: Bool) -> CAAnimation {
        let animation = CAKeyframeAnimation(keyPath: "transform")
        animation.values = scales.map {
            NSValue(caTransform3D: squash(sx: $0.0, sy: $0.1, size: layer.bounds.size, anchor: layer.anchorPoint))
        }
        animation.keyTimes = times
        animation.timingFunctions = Array(repeating: CAMediaTimingFunction(name: .easeInEaseOut),
                                          count: max(0, scales.count - 1))
        animation.duration = duration
        animation.repeatCount = repeats ? .infinity : 1
        animation.isRemovedOnCompletion = true
        return animation
    }
}

extension Preferences {
    private static let playfulClawdsKey = "playfulClawds"

    /// Whether Clawds high-five when they meet (on by default).
    static var playfulClawds: Bool {
        get { UserDefaults.standard.object(forKey: playfulClawdsKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: playfulClawdsKey) }
    }
}
