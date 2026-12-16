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
    /// GIF canvas size in pixels.
    let pixelSize: NSSize

    init(frames: [IOSurface], delays: [Double], pixelSize: NSSize) {
        self.frames = frames
        self.delays = delays
        self.pixelSize = pixelSize
    }

    var duration: Double { delays.reduce(0, +) }

    /// Memory the frames hold.
    var byteCount: Int { frames.reduce(0) { $0 + $1.allocationSize } }

    /// Decodes every frame of the image at `url` (GIF, or any still image
    /// ImageIO reads). nil if it can't be read.
    static func decode(url: URL) -> SpriteFrames? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let count = CGImageSourceGetCount(source)
        var frames: [IOSurface] = []
        var delays: [Double] = []
        frames.reserveCapacity(count)
        delays.reserveCapacity(count)
        for index in 0..<count {
            guard let image = CGImageSourceCreateImageAtIndex(source, index, nil),
                  let surface = surface(drawing: image) else { continue }
            frames.append(surface)
            let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
            delays.append(GIFTiming.delay(gifProperties: properties?[kCGImagePropertyGIFDictionary] as? [CFString: Any]))
        }
        guard let first = frames.first else { return nil }
        return SpriteFrames(frames: frames, delays: delays,
                            pixelSize: NSSize(width: first.width, height: first.height))
    }

    /// The image drawn into a new premultiplied BGRA sRGB surface.
    private static func surface(drawing image: CGImage) -> IOSurface? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let surface = IOSurface(properties: [
                .width: image.width, .height: image.height,
                .bytesPerElement: 4, .pixelFormat: kCVPixelFormatType_32BGRA,
              ])
        else { return nil }
        if let colorSpace = space.copyPropertyList() {
            IOSurfaceSetValue(surface, kIOSurfaceColorSpace, colorSpace)
        }
        surface.lock(options: [], seed: nil)
        defer { surface.unlock(options: [], seed: nil) }
        guard let context = CGContext(
            data: surface.baseAddress, width: image.width, height: image.height,
            bitsPerComponent: 8, bytesPerRow: surface.bytesPerRow, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        context.clear(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        context.interpolationQuality = .none
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return surface
    }

    /// Plays the frames on a layer's `contents`. Core Animation runs it in the
    /// render server, so the app does no work per frame.
    func animation() -> CAKeyframeAnimation {
        let animation = CAKeyframeAnimation(keyPath: "contents")
        animation.values = frames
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
    private var entries: [URL: WeakEntry] = [:]
    /// Strong references, most recently used last.
    private var recent: [(url: URL, frames: SpriteFrames)] = []
    /// How many times a file was actually decoded. Exposed for tests.
    private(set) var decodeCount = 0

    init(recentBudget: Int = 16 << 20) {
        self.recentBudget = recentBudget
    }

    /// The decoded sprite at `url`. Callers keep it while they show it.
    func frames(at url: URL) -> SpriteFrames? {
        let frames: SpriteFrames
        if let alive = entries[url]?.frames {
            frames = alive
        } else {
            decodeCount += 1
            guard let decoded = SpriteFrames.decode(url: url) else { return nil }
            frames = decoded
            entries[url] = WeakEntry(decoded)
        }
        touch(url, frames)
        return frames
    }

    private func touch(_ url: URL, _ frames: SpriteFrames) {
        recent.removeAll { $0.url == url }
        recent.append((url, frames))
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
