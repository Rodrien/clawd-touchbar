#if canImport(XCTest)
import XCTest
import AppKit
import IOSurface
@testable import Clawd

/// The season's outfit, finding Clawd's head, and dressing sprites in a
/// Santa hat.
final class SantaHatTests: XCTestCase {

    // MARK: - Season

    private func date(_ month: Int, _ day: Int) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: 12))!
    }

    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    func testSeason_decemberToTwelfthNight() {
        XCTAssertNil(Outfit.inSeason(on: date(11, 30), calendar: utc))
        XCTAssertEqual(Outfit.inSeason(on: date(12, 1), calendar: utc), .santaHat)
        XCTAssertEqual(Outfit.inSeason(on: date(12, 25), calendar: utc), .santaHat)
        XCTAssertEqual(Outfit.inSeason(on: date(1, 1), calendar: utc), .santaHat)
        XCTAssertEqual(Outfit.inSeason(on: date(1, 6), calendar: utc), .santaHat)
        XCTAssertNil(Outfit.inSeason(on: date(1, 7), calendar: utc))
        XCTAssertNil(Outfit.inSeason(on: date(7, 4), calendar: utc))
    }

    func testCurrent_respectsSettingAndOverride() {
        let christmas = date(12, 25), summer = date(7, 4)
        XCTAssertEqual(Outfit.current(date: christmas, environment: [:], enabled: true), .santaHat)
        XCTAssertNil(Outfit.current(date: christmas, environment: [:], enabled: false))
        XCTAssertNil(Outfit.current(date: summer, environment: [:], enabled: true))
        XCTAssertEqual(Outfit.current(date: summer, environment: ["CLAWD_OUTFIT": "santaHat"], enabled: false), .santaHat)
        XCTAssertNil(Outfit.current(date: christmas, environment: ["CLAWD_OUTFIT": "none"], enabled: true))
    }

    // MARK: - Finding the head

    /// A canvas with body-coloured rectangles (x, y from the top, w, h) and
    /// prop rectangles.
    private func canvas(width: Int = 160, height: Int = 120,
                        body: [(Int, Int, Int, Int)], props: [(Int, Int, Int, Int)] = []) -> [SantaHat.Pixel] {
        var pixels = [SantaHat.Pixel](repeating: .clear, count: width * height)
        for (rects, kind) in [(body, SantaHat.Pixel.body), (props, .other)] {
            for (x, y, w, h) in rects {
                for yy in y..<(y + h) { for xx in x..<(x + w) { pixels[yy * width + xx] = kind } }
            }
        }
        return pixels
    }

    func testPlacement_topCentreOfTheHead() {
        // Head 74 wide at x 20..93, top row 40; legs below.
        let pixels = canvas(body: [(20, 40, 74, 47), (27, 87, 7, 13), (80, 87, 7, 13)])
        XCTAssertEqual(SantaHat.placement(pixels: pixels, width: 160, height: 120),
                       SantaHat.Placement(centerX: 57, top: 40))
    }

    func testPlacement_ignoresArmsAndSparkles() {
        let pixels = canvas(body: [
            (20, 40, 74, 47),
            (6, 42, 14, 13),     // raised arm beside the head
            (100, 10, 6, 6),     // a body-coloured sparkle above
        ])
        XCTAssertEqual(SantaHat.placement(pixels: pixels, width: 160, height: 120),
                       SantaHat.Placement(centerX: 57, top: 40))
    }

    func testPlacement_headHalfHiddenBehindAProp() {
        // A magnifier covers the right part of the head: measure from the left.
        let pixels = canvas(body: [(20, 40, 74, 47)], props: [(56, 30, 50, 40)])
        let placement = SantaHat.placement(pixels: pixels, width: 160, height: 120)
        XCTAssertEqual(placement?.top, 40)
        XCTAssertEqual(Double(placement?.centerX ?? 0), 57, accuracy: 1)
    }

    func testPlacement_noHead() {
        XCTAssertNil(SantaHat.placement(pixels: canvas(body: [(10, 10, 12, 12)]), width: 160, height: 120))
    }

    func testFillGaps_borrowsTheNearestHead() {
        let a = SantaHat.Placement(centerX: 50, top: 10)
        let b = SantaHat.Placement(centerX: 52, top: 12)
        XCTAssertEqual(SantaHat.fillGaps([nil, a, nil, b, nil]), [a, a, a, b, b])
        XCTAssertNil(SantaHat.fillGaps([nil, nil]))
    }

    // MARK: - Dressed sprites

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

    private func allSprites() throws -> [URL] {
        let dir = try spritesDirectory()
        let states = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        return states.flatMap { state in
            ((try? FileManager.default.contentsOfDirectory(at: state, includingPropertiesForKeys: nil)) ?? [])
                .filter { $0.pathExtension == "gif" }
        }
    }

    /// Rows (from the top) and columns of `surface` with any opaque pixel.
    private func opaqueBounds(_ surface: IOSurface) -> (rows: ClosedRange<Int>, columns: ClosedRange<Int>)? {
        surface.lock(options: .readOnly, seed: nil)
        defer { surface.unlock(options: .readOnly, seed: nil) }
        let base = surface.baseAddress.assumingMemoryBound(to: UInt8.self)
        var rows: [Int] = [], columns: [Int] = []
        for y in 0..<surface.height {
            for x in 0..<surface.width where base[y * surface.bytesPerRow + x * 4 + 3] > 0 {
                rows.append(y)
                columns.append(x)
            }
        }
        guard let top = rows.min(), let bottom = rows.max(),
              let left = columns.min(), let right = columns.max() else { return nil }
        return (top...bottom, left...right)
    }

    func testDecode_everySpriteWearsAHatThatFits() throws {
        for url in try allSprites() {
            let name = url.lastPathComponent
            let plain = try XCTUnwrap(SpriteFrames.decode(url: url), name)
            let dressed = try XCTUnwrap(SpriteFrames.decode(url: url, outfit: .santaHat), name)
            let overlays = try XCTUnwrap(dressed.overlays, "\(name): no head found")
            XCTAssertNil(plain.overlays)
            XCTAssertEqual(overlays.count, dressed.frames.count, name)
            XCTAssertEqual(dressed.delays, plain.delays, name)
            XCTAssertEqual(dressed.pixelSize.width, plain.pixelSize.width, name)
            XCTAssertGreaterThanOrEqual(dressed.pixelSize.height, plain.pixelSize.height, name)
            // Frames where the hat sits in the same spot share one image.
            let distinct = Set(overlays.map(ObjectIdentifier.init)).count
            XCTAssertLessThanOrEqual(distinct, overlays.count, name)
            // The hat is never cut off at the top: the canvas grew to fit it.
            let bounds = try XCTUnwrap(opaqueBounds(overlays[0]), name)
            XCTAssertGreaterThanOrEqual(bounds.rows.lowerBound, 0, name)
            XCTAssertLessThan(bounds.columns.upperBound, overlays[0].width, name)
        }
    }

    func testDecode_hatSitsOnTheHead() throws {
        // clawd-typing.gif: the head's top row is ~81-90 px from the top of a
        // 149 px canvas, so the hat needs no extra room.
        let url = try spritesDirectory().appendingPathComponent("working/clawd-typing.gif")
        let dressed = try XCTUnwrap(SpriteFrames.decode(url: url, outfit: .santaHat))
        XCTAssertEqual(dressed.pixelSize, NSSize(width: 107, height: 149))
        let bounds = try XCTUnwrap(opaqueBounds(dressed.overlays![0]))
        // About 34 px of hat above the head, brim covering its top row, and
        // centred on the head (x 17...90).
        XCTAssertEqual(Double(bounds.rows.count), Double(SantaHat.art.count) * SantaHat.unit, accuracy: 2)
        XCTAssertEqual(Double(bounds.columns.lowerBound), 17 - SantaHat.unit, accuracy: 2)
    }

    func testDecode_makesRoomAboveALowHead() throws {
        // Dozing Clawd lies flat with his head at the very top of the GIF.
        let url = try spritesDirectory().appendingPathComponent("sleeping/clawd-dozing.gif")
        let dressed = try XCTUnwrap(SpriteFrames.decode(url: url, outfit: .santaHat))
        XCTAssertEqual(dressed.pixelSize.width, 112)
        XCTAssertEqual(dressed.pixelSize.height, CGFloat(52 + SantaHat.heightAboveHead))
    }

    func testCache_keepsDressedAndPlainApart() throws {
        let cache = SpriteFrameCache()
        let url = try spritesDirectory().appendingPathComponent("working/clawd-typing.gif")
        let plain = try XCTUnwrap(cache.frames(at: url))
        let dressed = try XCTUnwrap(cache.frames(at: url, outfit: .santaHat))
        XCTAssertFalse(plain === dressed)
        XCTAssertTrue(dressed === cache.frames(at: url, outfit: .santaHat))
        XCTAssertEqual(cache.decodeCount, 2)
    }

    // MARK: - Animator

    private func animator(outfit: Outfit?) throws -> (SpriteAnimator, NSImageView, NSView) {
        let resources = try spritesDirectory().deletingLastPathComponent()
        let bundle = try XCTUnwrap(Bundle(url: resources))
        let imageView = NSImageView(), overlay = MascotTroupe.OutfitView()
        let animator = SpriteAnimator(imageView: imageView, overlayView: overlay, outfit: { outfit },
                                      frameCache: SpriteFrameCache(), bundle: bundle)
        return (animator, imageView, overlay)
    }

    func testAnimator_playsTheHatInStepWithTheSprite() throws {
        let (animator, imageView, overlay) = try animator(outfit: .santaHat)
        animator.set(state: .working, tool: "Bash", animated: false)
        let frames = try XCTUnwrap(imageView.layer?.animation(forKey: "clawd.frames") as? CAKeyframeAnimation)
        let hat = try XCTUnwrap(overlay.layer?.animation(forKey: "clawd.frames") as? CAKeyframeAnimation)
        XCTAssertEqual(hat.values?.count, frames.values?.count)
        XCTAssertEqual(hat.keyTimes, frames.keyTimes)
        XCTAssertEqual(hat.duration, frames.duration)
        XCTAssertNil(imageView.contentFilters.first, "the tint stays on the sprite view")
    }

    // MARK: - The Seasonal Clawds setting

    func testSetting_onByDefaultRememberedAndAnnounced() {
        let defaults = UserDefaults.standard
        let saved = defaults.object(forKey: "seasonalOutfits")
        defer {
            if let saved { defaults.set(saved, forKey: "seasonalOutfits") } else { defaults.removeObject(forKey: "seasonalOutfits") }
        }
        defaults.removeObject(forKey: "seasonalOutfits")
        XCTAssertTrue(Preferences.seasonalOutfits, "on until the user turns it off")

        var announcements = 0
        let observer = NotificationCenter.default.addObserver(forName: Outfit.didChange, object: nil, queue: nil) { _ in
            announcements += 1
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        Preferences.seasonalOutfits = false
        XCTAssertFalse(Preferences.seasonalOutfits)
        XCTAssertEqual(defaults.object(forKey: "seasonalOutfits") as? Bool, false, "remembered across launches")
        XCTAssertNil(Outfit.current(date: date(12, 25), environment: [:]), "no hat once turned off")
        Preferences.seasonalOutfits = true
        XCTAssertEqual(Outfit.current(date: date(12, 25), environment: [:]), .santaHat)
        XCTAssertEqual(announcements, 2, "each change tells the stages to re-dress")
    }

    func testTogglingOff_takesHatsOffClawdsAlreadyOnStage() throws {
        let bundle = try XCTUnwrap(Bundle(url: try spritesDirectory().deletingLastPathComponent()))
        var outfit: Outfit? = .santaHat
        let troupe = MascotTroupe(view: NSView(frame: NSRect(x: 0, y: 0, width: 1000, height: 200)),
                                  metrics: DesktopPetController.metrics(for: .medium), lanes: [0...1000],
                                  outfit: { outfit }, spriteBundle: bundle)
        troupe.add(id: "a", colorSlot: 2, isSubagent: false)
        troupe.set(state: .working, tool: "Read", id: "a")   // clawd-idle-reading: hat needs room
        let mascot = try XCTUnwrap(troupe.mascots["a"])
        XCTAssertNotNil(mascot.outfitView.layer?.animation(forKey: "clawd.frames"), "wearing the hat")
        let hattedHeight = mascot.view.frame.height

        outfit = nil
        NotificationCenter.default.post(name: Outfit.didChange, object: nil)
        XCTAssertNil(mascot.outfitView.layer?.animation(forKey: "clawd.frames"), "hat off right away")
        XCTAssertNil(mascot.outfitView.layer?.contents)
        XCTAssertEqual(mascot.animator.currentSpriteSize, NSSize(width: 109, height: 104), "same sprite, plain")
        XCTAssertLessThan(mascot.view.frame.height, hattedHeight, "no headroom left over")
        XCTAssertEqual(mascot.state, .working)

        outfit = .santaHat
        NotificationCenter.default.post(name: Outfit.didChange, object: nil)
        XCTAssertNotNil(mascot.outfitView.layer?.animation(forKey: "clawd.frames"), "and back on")
    }

    func testAnimator_noHatOutOfSeason() throws {
        let (animator, _, overlay) = try animator(outfit: nil)
        animator.set(state: .working, tool: "Bash", animated: false)
        XCTAssertNil(overlay.layer?.animation(forKey: "clawd.frames"))
        XCTAssertNil(overlay.layer?.contents)
        XCTAssertEqual(animator.currentSpriteSize, NSSize(width: 107, height: 149))
    }
}
#endif
