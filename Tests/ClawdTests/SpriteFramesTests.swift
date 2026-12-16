#if canImport(XCTest)
import XCTest
import AppKit
import CoreVideo
import IOSurface
@testable import Clawd

/// Decoding the bundled GIFs once into frames, their timing, and the
/// keyframe animation that plays them.
final class SpriteFramesTests: XCTestCase {

    /// Resources/sprites in the repo: next to this file's package when run by
    /// `swift test`, else under the current directory (the repo root).
    private func spritesDirectory() throws -> URL {
        let fromSource = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/sprites")
        let fromCwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("Resources/sprites")
        for dir in [fromSource, fromCwd] where FileManager.default.fileExists(atPath: dir.path) {
            return dir
        }
        throw XCTSkip("Resources/sprites not found")
    }

    private func sprite(_ path: String) throws -> URL {
        try spritesDirectory().appendingPathComponent(path)
    }

    private func allSprites() throws -> [URL] {
        let dir = try spritesDirectory()
        let states = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        return states.flatMap { state in
            ((try? FileManager.default.contentsOfDirectory(at: state, includingPropertiesForKeys: nil)) ?? [])
                .filter { $0.pathExtension == "gif" }
        }
    }

    // MARK: - Decoding

    func testDecode_typingGIF() throws {
        let sprite = try XCTUnwrap(SpriteFrames.decode(url: sprite("working/clawd-typing.gif")))
        XCTAssertEqual(sprite.frames.count, 45)
        XCTAssertEqual(sprite.delays.count, 45)
        XCTAssertEqual(sprite.pixelSize, NSSize(width: 107, height: 149))
        XCTAssertEqual(sprite.duration, 2.99, accuracy: 0.01)
        for frame in sprite.frames {
            XCTAssertEqual(frame.width, 107)
            XCTAssertEqual(frame.height, 149)
        }
    }

    func testDecode_keepsLongHoldFrames() throws {
        // The notification sprite holds its lightbulb pose for a full second.
        let frames = try XCTUnwrap(SpriteFrames.decode(url: sprite("notification/clawd-notification.gif")))
        XCTAssertEqual(frames.frames.count, 76)
        XCTAssertEqual(frames.delays.max() ?? 0, 1.0, accuracy: 0.001)
        XCTAssertEqual(frames.duration, 5.99, accuracy: 0.01)
    }

    func testDecode_everyBundledSprite() throws {
        let urls = try allSprites()
        XCTAssertEqual(urls.count, 16)
        for url in urls {
            guard let frames = SpriteFrames.decode(url: url) else {
                XCTFail("could not decode \(url.lastPathComponent)"); continue
            }
            XCTAssertGreaterThan(frames.frames.count, 1, url.lastPathComponent)
            XCTAssertEqual(frames.frames.count, frames.delays.count, url.lastPathComponent)
            XCTAssertTrue(frames.delays.allSatisfy { $0 > 0.0105 }, url.lastPathComponent)
            XCTAssertGreaterThan(frames.pixelSize.width, 0)
        }
    }

    func testDecode_framesAreBGRASurfacesWithThePixels() throws {
        // Ready for Core Animation as is: no lazy decode, no conversion.
        let sprite = try XCTUnwrap(SpriteFrames.decode(url: sprite("idle/clawd-bubble.gif")))
        let frame = try XCTUnwrap(sprite.frames.first)
        XCTAssertEqual(frame.pixelFormat, kCVPixelFormatType_32BGRA)
        XCTAssertEqual(frame.bytesPerElement, 4)
        // Something was drawn: not every pixel is transparent.
        frame.lock(options: .readOnly, seed: nil)
        defer { frame.unlock(options: .readOnly, seed: nil) }
        let bytes = frame.baseAddress.assumingMemoryBound(to: UInt8.self)
        var opaque = 0
        for y in 0..<frame.height {
            for x in 0..<frame.width where bytes[y * frame.bytesPerRow + x * 4 + 3] == 255 { opaque += 1 }
        }
        XCTAssertGreaterThan(opaque, 1000)
    }

    func testDecode_unreadableFileIsNil() {
        XCTAssertNil(SpriteFrames.decode(url: URL(fileURLWithPath: "/nonexistent/clawd.gif")))
    }

    // MARK: - Timing

    func testClamped_tinyOrMissingDelaysBecomeTheBrowserDefault() {
        XCTAssertEqual(GIFTiming.clamped(nil), 0.1)
        XCTAssertEqual(GIFTiming.clamped(0), 0.1)
        XCTAssertEqual(GIFTiming.clamped(0.01), 0.1)
        XCTAssertEqual(GIFTiming.clamped(-1), 0.1)
        XCTAssertEqual(GIFTiming.clamped(0.02), 0.02)
        XCTAssertEqual(GIFTiming.clamped(0.07), 0.07)
        XCTAssertEqual(GIFTiming.clamped(1.54), 1.54)
    }

    func testDelay_prefersTheUnclampedValue() {
        let both: [CFString: Any] = [kCGImagePropertyGIFUnclampedDelayTime: 0.02, kCGImagePropertyGIFDelayTime: 0.1]
        XCTAssertEqual(GIFTiming.delay(gifProperties: both), 0.02)
        XCTAssertEqual(GIFTiming.delay(gifProperties: [kCGImagePropertyGIFDelayTime: 0.07]), 0.07)
        XCTAssertEqual(GIFTiming.delay(gifProperties: [kCGImagePropertyGIFUnclampedDelayTime: 0.0]), 0.1)
        XCTAssertEqual(GIFTiming.delay(gifProperties: nil), 0.1)
    }

    func testKeyTimes_startOfEachFramePlusClosingOne() {
        let times = GIFTiming.keyTimes(delays: [0.1, 0.3, 0.6])
        XCTAssertEqual(times.count, 4)
        for (got, want) in zip(times, [0, 0.1, 0.4, 1]) {
            XCTAssertEqual(got, want, accuracy: 1e-9)
        }
        XCTAssertEqual(GIFTiming.keyTimes(delays: [0.5]), [0, 1])
        XCTAssertEqual(GIFTiming.keyTimes(delays: []), [0, 1])
    }

    // MARK: - Animation

    func testAnimation_discreteLoopOverEveryFrame() throws {
        let frames = try XCTUnwrap(SpriteFrames.decode(url: sprite("waking/clawd-react-double-jump.gif")))
        let animation = frames.animation()
        XCTAssertEqual(animation.keyPath, "contents")
        XCTAssertEqual(animation.calculationMode, .discrete)
        XCTAssertEqual(animation.values?.count, frames.frames.count)
        XCTAssertEqual(animation.keyTimes?.count, frames.frames.count + 1)
        XCTAssertEqual(animation.keyTimes?.first?.doubleValue, 0)
        XCTAssertEqual(animation.keyTimes?.last?.doubleValue, 1)
        XCTAssertEqual(animation.duration, frames.duration, accuracy: 1e-9)
        XCTAssertEqual(animation.repeatCount, .infinity)
        XCTAssertFalse(animation.isRemovedOnCompletion)
    }

    // MARK: - Cache

    func testCache_decodesEachFileOnce() throws {
        let cache = SpriteFrameCache()
        let typing = try sprite("working/clawd-typing.gif")
        let first = try XCTUnwrap(cache.frames(at: typing))
        let second = try XCTUnwrap(cache.frames(at: typing))
        XCTAssertEqual(cache.decodeCount, 1)
        XCTAssertTrue(first === second, "the same decoded sprite, not a copy")
        let building = try XCTUnwrap(cache.frames(at: sprite("working/clawd-building.gif")))
        XCTAssertEqual(cache.decodeCount, 2)
        XCTAssertEqual(cache.decodedBytes, first.byteCount + building.byteCount)
        XCTAssertGreaterThanOrEqual(first.byteCount, 45 * 107 * 149 * 4)
    }

    func testCache_keepsSpritesOnScreenAndDropsOldUnusedOnes() throws {
        // A budget of zero keeps only the newest sprite besides those held.
        let cache = SpriteFrameCache(recentBudget: 0)
        let typing = try sprite("working/clawd-typing.gif")
        let building = try sprite("working/clawd-building.gif")
        var shown: SpriteFrames? = try XCTUnwrap(cache.frames(at: typing))   // a mascot shows it
        _ = cache.frames(at: building)
        _ = cache.frames(at: typing)
        XCTAssertEqual(cache.decodeCount, 2, "typing is on screen, so it's reused")
        _ = cache.frames(at: building)
        XCTAssertEqual(cache.decodeCount, 3, "building was off screen and out of the budget")
        _ = cache.frames(at: building)
        XCTAssertEqual(cache.decodeCount, 3, "the most recent sprite is always kept")
        shown = nil
        _ = cache.frames(at: try sprite("idle/clawd-bubble.gif"))
        _ = cache.frames(at: typing)
        XCTAssertNil(shown)
        XCTAssertEqual(cache.decodeCount, 5, "typing left the screen, so it was freed")
    }

    // MARK: - SpriteAnimator

    private func animator(_ view: NSImageView, cache: SpriteFrameCache) throws -> SpriteAnimator {
        let resources = try spritesDirectory().deletingLastPathComponent()
        let bundle = try XCTUnwrap(Bundle(url: resources))
        return SpriteAnimator(imageView: view, frameCache: cache, bundle: bundle)
    }

    func testAnimator_playsFramesOnTheViewLayer() throws {
        let view = NSImageView()
        let animator = try animator(view, cache: SpriteFrameCache())
        animator.set(state: .working, tool: "Bash", animated: false)
        XCTAssertEqual(animator.currentSpriteSize, NSSize(width: 107, height: 149))
        XCTAssertNil(view.image)
        XCTAssertFalse(view.animates)
        let layer = try XCTUnwrap(view.layer)
        let animation = try XCTUnwrap(layer.animation(forKey: "clawd.frames") as? CAKeyframeAnimation)
        XCTAssertEqual(animation.values?.count, 45)
        XCTAssertEqual(layer.magnificationFilter, .nearest)
        XCTAssertEqual(layer.contentsGravity, .resizeAspect)
        XCTAssertNil(layer.animation(forKey: kCATransition), "first sprite doesn't fade")
    }

    func testAnimator_crossFadesOnLaterChanges() throws {
        let view = NSImageView()
        let animator = try animator(view, cache: SpriteFrameCache())
        animator.set(state: .idle, animated: false)
        animator.set(state: .asking)
        XCTAssertEqual(animator.currentSpriteSize, NSSize(width: 139, height: 149))
        let fade = try XCTUnwrap(view.layer?.animation(forKey: kCATransition) as? CATransition)
        XCTAssertEqual(fade.duration, 0.15, accuracy: 1e-9)
    }

    func testAnimators_shareOneDecodePerSprite() throws {
        let cache = SpriteFrameCache()
        let animators = try (0..<5).map { _ in try animator(NSImageView(), cache: cache) }
        for a in animators { a.set(state: .working, tool: "Edit", animated: false) }
        for a in animators { a.set(state: .asking) }
        XCTAssertEqual(cache.decodeCount, 2)
    }

    func testAnimator_poolsStillRoundRobin() throws {
        let animator = try animator(NSImageView(), cache: SpriteFrameCache())
        var sizes: [NSSize] = []
        for _ in 0..<3 {
            animator.set(state: .sleeping, animated: false)
            sizes.append(animator.currentSpriteSize)
        }
        // sleeping/: clawd-dozing (112x52), clawd-sleeping (118x134), sorted by name.
        XCTAssertEqual(sizes, [NSSize(width: 112, height: 52), NSSize(width: 118, height: 134), NSSize(width: 112, height: 52)])
    }
}
#endif
