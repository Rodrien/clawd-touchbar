import AppKit
import CoreVideo
import ImageIO
import IOSurface
import QuartzCore

/// One sprite GIF decoded into ready-to-show frames and how long each shows.
///
/// Each frame is drawn once into an IOSurface in premultiplied BGRA, the
/// format Core Animation shows as is. The render server reads IOSurfaces in
/// place, so frames are held once; CGImage contents would be copied into
/// Core Animation's own memory, doubling it. Nothing decodes the GIF again
/// while it's cached: not per frame, not per mascot.
final class SpriteFrames {
    let frames: [IOSurface]
    /// Seconds each frame shows, already clamped (see `GIFTiming.delay`).
    let delays: [Double]
    /// Canvas size in pixels: the GIF's, plus any room an outfit needs above it.
    let pixelSize: NSSize
    /// The outfit alone, one image per frame on the same canvas, for a layer
    /// over the sprite that the session's tint doesn't reach (a Santa hat
    /// stays red on a purple Clawd). Frames where it sits in the same spot
    /// share one image. nil when decoded without an outfit.
    let overlays: [IOSurface]?

    init(frames: [IOSurface], delays: [Double], pixelSize: NSSize, overlays: [IOSurface]? = nil) {
        self.frames = frames
        self.delays = delays
        self.pixelSize = pixelSize
        self.overlays = overlays
    }

    var duration: Double { delays.reduce(0, +) }

    /// Memory the frames and overlays hold.
    var byteCount: Int {
        var seen = Set<ObjectIdentifier>()
        return (frames + (overlays ?? []))
            .filter { seen.insert(ObjectIdentifier($0)).inserted }
            .reduce(0) { $0 + $1.allocationSize }
    }

    /// Decodes every frame of the image at `url` (GIF, or any still image
    /// ImageIO reads), dressed in `outfit` if given. nil if it can't be read.
    static func decode(url: URL, outfit: Outfit? = nil) -> SpriteFrames? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let count = CGImageSourceGetCount(source)
        var images: [CGImage] = []
        var delays: [Double] = []
        images.reserveCapacity(count)
        delays.reserveCapacity(count)
        for index in 0..<count {
            guard let image = CGImageSourceCreateImageAtIndex(source, index, nil) else { continue }
            images.append(image)
            let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
            delays.append(GIFTiming.delay(gifProperties: properties?[kCGImagePropertyGIFDictionary] as? [CFString: Any]))
        }
        guard let first = images.first else { return nil }

        // Where the hat goes in each frame, and the room it needs above the GIF.
        var placements: [SantaHat.Placement]?
        var headroom = 0
        if outfit == .santaHat {
            placements = SantaHat.fillGaps(images.map(headPlacement))
            if let tops = placements?.map(\.top), let highest = tops.min() {
                headroom = max(0, SantaHat.heightAboveHead - highest)
            }
        }
        let width = first.width
        let height = first.height + headroom

        // Headgear the sprite already has comes off under the Santa hat.
        let sprite = url.deletingPathExtension().lastPathComponent
        let headgear = placements == nil ? nil : SantaHat.headgear[sprite]

        var frames: [IOSurface] = []
        frames.reserveCapacity(images.count)
        for (index, image) in images.enumerated() {
            guard let surface = surface(width: width, height: height, draw: { context in
                context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
                if let headgear, let placement = placements?[index], let data = context.data {
                    SantaHat.eraseHeadgear(
                        headgear, in: data.assumingMemoryBound(to: UInt8.self), width: width, height: height,
                        bytesPerRow: context.bytesPerRow, bgra: true,
                        placement: SantaHat.Placement(centerX: placement.centerX, top: placement.top + headroom))
                }
            }) else { return nil }
            frames.append(surface)
        }

        var overlays: [IOSurface]?
        if let placements {
            var drawn: [SantaHat.Placement: IOSurface] = [:]
            overlays = []
            for placement in placements {
                let shifted = SantaHat.Placement(centerX: placement.centerX, top: placement.top + headroom)
                if drawn[shifted] == nil {
                    drawn[shifted] = surface(width: width, height: height) { context in
                        SantaHat.draw(in: context, placement: shifted, canvasHeight: height)
                    }
                }
                guard let overlay = drawn[shifted] else { return nil }
                overlays?.append(overlay)
            }
        }
        return SpriteFrames(frames: frames, delays: delays,
                            pixelSize: NSSize(width: width, height: height), overlays: overlays)
    }

    /// Where Clawd's head is in a frame, if it shows.
    private static func headPlacement(_ image: CGImage) -> SantaHat.Placement? {
        let width = image.width, height = image.height
        var buffer = [UInt8](repeating: 0, count: width * height * 4)
        return buffer.withUnsafeMutableBytes { raw -> SantaHat.Placement? in
            guard let base = raw.baseAddress,
                  let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(
                    data: base, width: width, height: height, bitsPerComponent: 8,
                    bytesPerRow: width * 4, space: space,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return nil }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            let pixels = SantaHat.pixels(of: base.assumingMemoryBound(to: UInt8.self),
                                         width: width, height: height,
                                         bytesPerRow: width * 4, bgra: false)
            return SantaHat.placement(pixels: pixels, width: width, height: height)
        }
    }

    /// A new, clear premultiplied BGRA sRGB surface with `draw` drawn into
    /// it, in a context whose origin is the bottom left.
    private static func surface(width: Int, height: Int, draw: (CGContext) -> Void) -> IOSurface? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let surface = IOSurface(properties: [
                .width: width, .height: height,
                .bytesPerElement: 4, .pixelFormat: kCVPixelFormatType_32BGRA,
              ])
        else { return nil }
        if let colorSpace = space.copyPropertyList() {
            IOSurfaceSetValue(surface, kIOSurfaceColorSpace, colorSpace)
        }
        surface.lock(options: [], seed: nil)
        defer { surface.unlock(options: [], seed: nil) }
        guard let context = CGContext(
            data: surface.baseAddress, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: surface.bytesPerRow, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        context.clear(CGRect(x: 0, y: 0, width: width, height: height))
        context.interpolationQuality = .none
        draw(context)
        return surface
    }

    /// Plays the frames on a layer's `contents`. Core Animation runs it in the
    /// render server, so the app does no work per frame.
    func animation() -> CAKeyframeAnimation {
        animation(of: frames)
    }

    /// Plays `values` (the frames, or the overlays) with the frames' timing.
    func animation(of values: [IOSurface]) -> CAKeyframeAnimation {
        let animation = CAKeyframeAnimation(keyPath: "contents")
        animation.values = values
        animation.keyTimes = GIFTiming.keyTimes(delays: delays).map { NSNumber(value: $0) }
        animation.calculationMode = .discrete
        animation.duration = duration
        animation.repeatCount = .infinity
        // Keep looping if the layer leaves and rejoins a window (Touch Bar
        // pause and resume) instead of freezing on the model frame.
        animation.isRemovedOnCompletion = false
        return animation
    }
}

/// GIF frame timing, as browsers play it.
enum GIFTiming {
    /// What browsers substitute for a frame delay of 10 ms or less; many GIFs
    /// say 0 and mean "the default".
    static let defaultDelay = 0.1

    /// A frame's delay from its GIF properties: the unclamped value when
    /// present (ImageIO's `DelayTime` is clamped its own way), with tiny or
    /// missing delays replaced by `defaultDelay`.
    static func delay(gifProperties: [CFString: Any]?) -> Double {
        let raw = (gifProperties?[kCGImagePropertyGIFUnclampedDelayTime] as? Double)
            ?? (gifProperties?[kCGImagePropertyGIFDelayTime] as? Double)
        return clamped(raw)
    }

    static func clamped(_ delay: Double?) -> Double {
        guard let delay, delay > 0.0105 else { return defaultDelay }
        return delay
    }

    /// Key times for a discrete keyframe animation: when each frame starts as
    /// a fraction of the loop, plus a closing 1. Discrete mode wants one more
    /// key time than values.
    static func keyTimes(delays: [Double]) -> [Double] {
        let total = delays.reduce(0, +)
        guard total > 0 else { return [0, 1] }
        var times: [Double] = [0]
        var elapsed = 0.0
        for delay in delays.dropLast() {
            elapsed += delay
            times.append(elapsed / total)
        }
        times.append(1)
        return times
    }
}

/// Decoded sprites, shared by every mascot on every stage. A sprite any
/// mascot shows is never decoded twice; once no mascot shows it, it stays
/// among the recently used until they outgrow `recentBudget`, then is freed
/// (decoding again takes ~10-20 ms). Main thread only, like the views.
final class SpriteFrameCache {
    static let shared = SpriteFrameCache()

    private final class WeakEntry {
        weak var frames: SpriteFrames?
        init(_ frames: SpriteFrames) { self.frames = frames }
    }

    /// Bytes of recently used sprites kept on top of those on screen. 16 MB
    /// is about five sprites; all sixteen bundled ones take ~60 MB.
    let recentBudget: Int
    /// A sprite and the outfit it was decoded in.
    private struct Key: Hashable {
        let url: URL
        let outfit: Outfit?
    }

    private var entries: [Key: WeakEntry] = [:]
    /// Strong references, most recently used last.
    private var recent: [(key: Key, frames: SpriteFrames)] = []
    /// How many times a file was actually decoded. Exposed for tests.
    private(set) var decodeCount = 0

    init(recentBudget: Int = 16 << 20) {
        self.recentBudget = recentBudget
    }

    /// The decoded sprite at `url`, dressed in `outfit`. Callers keep it
    /// while they show it.
    func frames(at url: URL, outfit: Outfit? = nil) -> SpriteFrames? {
        let key = Key(url: url, outfit: outfit)
        let frames: SpriteFrames
        if let alive = entries[key]?.frames {
            frames = alive
        } else {
            decodeCount += 1
            guard let decoded = SpriteFrames.decode(url: url, outfit: outfit) else { return nil }
            frames = decoded
            entries[key] = WeakEntry(decoded)
        }
        touch(key, frames)
        return frames
    }

    private func touch(_ key: Key, _ frames: SpriteFrames) {
        recent.removeAll { $0.key == key }
        recent.append((key, frames))
        var bytes = recent.reduce(0) { $0 + $1.frames.byteCount }
        // Always keep the newest, even if it alone is over budget.
        while bytes > recentBudget, recent.count > 1 {
            bytes -= recent.removeFirst().frames.byteCount
        }
        entries = entries.filter { $0.value.frames != nil }
    }

    /// Bytes held by every decoded sprite still alive (recent or on screen).
    var decodedBytes: Int {
        entries.values.reduce(0) { $0 + ($1.frames?.byteCount ?? 0) }
    }
}
