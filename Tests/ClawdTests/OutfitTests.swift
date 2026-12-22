#if canImport(XCTest)
import XCTest
import AppKit
import IOSurface
@testable import Clawd

/// The season's outfit, finding Clawd's head, and dressing sprites in every
/// outfit's hat.
final class OutfitTests: XCTestCase {

    // MARK: - Season

    private func date(_ month: Int, _ day: Int, year: Int = 2026, hour: Int = 12) -> Date {
        utc.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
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

    func testSeason_everyOutfitsFirstAndLastDays() {
        let seasons: [(Outfit, first: (Int, Int), last: (Int, Int), before: (Int, Int), after: (Int, Int))] = [
            (.santaHat, (12, 1), (1, 6), (11, 30), (1, 7)),
            (.heart, (2, 10), (2, 14), (2, 9), (2, 15)),
            (.topHat, (3, 15), (3, 17), (3, 14), (3, 18)),
            (.partyHat, (5, 30), (5, 31), (5, 29), (6, 1)),
            (.witchHat, (10, 24), (10, 31), (10, 23), (11, 1)),
        ]
        XCTAssertEqual(seasons.map(\.0), Outfit.allCases, "every outfit is covered")
        for year in [2026, 2027, 2028] {
            for (outfit, first, last, before, after) in seasons {
                XCTAssertEqual(Outfit.inSeason(on: date(first.0, first.1, year: year, hour: 0), calendar: utc), outfit)
                XCTAssertEqual(Outfit.inSeason(on: date(last.0, last.1, year: year, hour: 23), calendar: utc), outfit)
                XCTAssertNil(Outfit.inSeason(on: date(before.0, before.1, year: year, hour: 23), calendar: utc))
                XCTAssertNil(Outfit.inSeason(on: date(after.0, after.1, year: year, hour: 0), calendar: utc))
            }
        }
    }

    func testSeason_newYearsEveAndDay() {
        XCTAssertEqual(Outfit.inSeason(on: date(12, 31, hour: 23), calendar: utc), .santaHat)
        XCTAssertEqual(Outfit.inSeason(on: date(1, 1, year: 2027, hour: 0), calendar: utc), .santaHat)
    }

    func testSeason_oneOutfitAtATime() {
        var days: [Outfit: Int] = [:]
        for offset in 0..<366 {   // 2028, a leap year
            let day = utc.date(byAdding: .day, value: offset, to: date(1, 1, year: 2028))!
            let parts = utc.dateComponents([.month, .day], from: day)
            let on = Outfit.allCases.filter { $0.season.contains(.init(month: parts.month!, day: parts.day!)) }
            XCTAssertLessThanOrEqual(on.count, 1, "\(parts)")
            for outfit in on { days[outfit, default: 0] += 1 }
        }
        XCTAssertEqual(days, [.santaHat: 37, .heart: 5, .topHat: 3, .partyHat: 2, .witchHat: 8])
    }

    func testNext_whatComesAfter() {
        func next(_ month: Int, _ day: Int) -> Outfit? { Outfit.next(after: date(month, day), calendar: utc) }
        XCTAssertEqual(next(1, 7), .heart)
        XCTAssertEqual(next(2, 9), .heart)
        XCTAssertEqual(next(2, 12), .topHat, "not the one on now")
        XCTAssertEqual(next(3, 18), .partyHat)
        XCTAssertEqual(next(7, 4), .witchHat)
        XCTAssertEqual(next(11, 30), .santaHat)
        XCTAssertEqual(next(12, 25), .heart, "over New Year")
    }

    func testCurrent_respectsSettingAndOverride() {
        // Dates at noon UTC, read in the Mac's own time zone.
        let christmas = date(12, 25), summer = date(7, 4)
        XCTAssertEqual(Outfit.current(date: christmas, environment: [:], enabled: true, mixed: false), .santaHat)
        XCTAssertNil(Outfit.current(date: christmas, environment: [:], enabled: false, mixed: false))
        XCTAssertNil(Outfit.current(date: summer, environment: [:], enabled: true, mixed: false))
        XCTAssertNil(Outfit.current(date: christmas, environment: ["CLAWD_OUTFIT": "none"], enabled: true, mixed: false))
    }

    func testCurrent_everyOutfitCanBeForcedByName() {
        let names: [String: Outfit] = ["santaHat": .santaHat, "heart": .heart, "topHat": .topHat,
                                       "partyHat": .partyHat, "witchHat": .witchHat]
        XCTAssertEqual(Set(names.values), Set(Outfit.allCases))
        for (name, outfit) in names {
            for day in [date(12, 25), date(7, 4)] {
                XCTAssertEqual(Outfit.current(date: day, environment: ["CLAWD_OUTFIT": name], enabled: false, mixed: false), outfit)
            }
        }
    }

    // MARK: - Finding the head

    /// A canvas with body-coloured rectangles (x, y from the top, w, h) and
    /// prop rectangles.
    private func canvas(width: Int = 160, height: Int = 120,
                        body: [(Int, Int, Int, Int)], props: [(Int, Int, Int, Int)] = []) -> [ClawdHead.Pixel] {
        var pixels = [ClawdHead.Pixel](repeating: .clear, count: width * height)
        for (rects, kind) in [(body, ClawdHead.Pixel.body), (props, .other)] {
            for (x, y, w, h) in rects {
                for yy in y..<(y + h) { for xx in x..<(x + w) { pixels[yy * width + xx] = kind } }
            }
        }
        return pixels
    }

    func testPlacement_topCentreOfTheHead() {
        // Head 74 wide at x 20..93, top row 40; legs below.
        let pixels = canvas(body: [(20, 40, 74, 47), (27, 87, 7, 13), (80, 87, 7, 13)])
        XCTAssertEqual(ClawdHead.placement(pixels: pixels, width: 160, height: 120),
                       ClawdHead.Placement(centerX: 57, top: 40))
    }

    func testPlacement_ignoresArmsAndSparkles() {
        let pixels = canvas(body: [
            (20, 40, 74, 47),
            (6, 42, 14, 13),     // raised arm beside the head
            (100, 10, 6, 6),     // a body-coloured sparkle above
        ])
        XCTAssertEqual(ClawdHead.placement(pixels: pixels, width: 160, height: 120),
                       ClawdHead.Placement(centerX: 57, top: 40))
    }

    func testPlacement_feetInTheAirAreNotAHead() {
        // On his back: four feet above the body, 28 px of them in all.
        let feet = [30, 45, 66, 81].map { ($0, 30, 7, 10) }
        XCTAssertEqual(ClawdHead.placement(pixels: canvas(body: [(20, 40, 74, 47)] + feet), width: 160, height: 120),
                       ClawdHead.Placement(centerX: 57, top: 40))
    }

    func testPlacement_headHalfHiddenBehindAProp() {
        // A magnifier covers the right part of the head: measure from the left.
        let pixels = canvas(body: [(20, 40, 74, 47)], props: [(56, 30, 50, 40)])
        let placement = ClawdHead.placement(pixels: pixels, width: 160, height: 120)
        XCTAssertEqual(placement?.top, 40)
        XCTAssertEqual(Double(placement?.centerX ?? 0), 57, accuracy: 1)
    }

    func testPlacement_noHead() {
        XCTAssertNil(ClawdHead.placement(pixels: canvas(body: [(10, 10, 12, 12)]), width: 160, height: 120))
    }

    func testFillGaps_borrowsTheNearestHead() {
        let a = ClawdHead.Placement(centerX: 50, top: 10)
        let b = ClawdHead.Placement(centerX: 52, top: 12)
        XCTAssertEqual(ClawdHead.fillGaps([nil, a, nil, b, nil]), [a, a, a, b, b])
        XCTAssertNil(ClawdHead.fillGaps([nil, nil]))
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

    /// How many pixels of `surface` are opaque, their colours, and the first
    /// row with any.
    private func opaquePixels(_ surface: IOSurface) -> (count: Int, colors: Set<Int>, top: Int) {
        surface.lock(options: .readOnly, seed: nil)
        defer { surface.unlock(options: .readOnly, seed: nil) }
        let base = surface.baseAddress.assumingMemoryBound(to: UInt8.self)
        var count = 0, colors = Set<Int>(), last = -1, top = surface.height
        for y in 0..<surface.height {
            for x in 0..<surface.width {
                let p = base + y * surface.bytesPerRow + x * 4
                guard p[3] > 0 else { continue }
                count += 1
                top = min(top, y)
                let color = Int(p[2]) << 16 | Int(p[1]) << 8 | Int(p[0])
                if color != last { colors.insert(color); last = color }
            }
        }
        return (count, colors, top)
    }

    /// Pixels in the whole hat, drawn with room to spare.
    private func wholeHatPixels(_ hat: Hat) -> Int {
        let side = 400
        var buffer = [UInt8](repeating: 0, count: side * side * 4)
        buffer.withUnsafeMutableBytes { raw in
            let context = CGContext(data: raw.baseAddress, width: side, height: side, bitsPerComponent: 8,
                                    bytesPerRow: side * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            hat.draw(in: context, placement: ClawdHead.Placement(centerX: 200, top: 200), canvasHeight: side)
        }
        return stride(from: 3, to: buffer.count, by: 4).count { buffer[$0] > 0 }
    }

    /// Every sprite in every outfit: the whole hat shows in every frame, on
    /// the canvas, in the desktop pet's window and on the Touch Bar.
    func testDecode_everySpriteWearsEveryOutfitUnclipped() throws {
        let sprites = try allSprites()
        XCTAssertEqual(sprites.count, 16)
        let plain = sprites.map { SpriteFrames.decode(url: $0) }
        let pairs = Outfit.allCases.flatMap { outfit in sprites.indices.map { (outfit, $0) } }
        // Decoding 80 sprites takes a while: spread them over the cores.
        struct Dressed {
            var frames: SpriteFrames
            var hats: [(count: Int, colors: Set<Int>, top: Int)]
            /// GIF pixels from the ground to the top of the highest hat.
            var reach: Int
        }
        var results = [Dressed?](repeating: nil, count: pairs.count)
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: pairs.count) { index in
            let (outfit, sprite) = pairs[index]
            guard let frames = SpriteFrames.decode(url: sprites[sprite], outfit: outfit),
                  let overlays = frames.overlays else { return }
            var seen = Set<ObjectIdentifier>()
            let hats = overlays.filter { seen.insert(ObjectIdentifier($0)).inserted }.map(self.opaquePixels)
            let dressed = Dressed(frames: frames, hats: hats,
                                  reach: Int(frames.pixelSize.height) - (hats.map(\.top).min() ?? 0))
            lock.lock()
            results[index] = dressed
            lock.unlock()
        }

        for (index, (outfit, sprite)) in pairs.enumerated() {
            let file = sprites[sprite].deletingPathExtension().lastPathComponent
            let name = "\(file) in \(outfit)"
            let plain = try XCTUnwrap(plain[sprite], name)
            let dressed = try XCTUnwrap(results[index], "\(name): no head found")
            XCTAssertNil(plain.overlays)
            XCTAssertEqual(dressed.frames.overlays?.count, plain.frames.count, name)
            XCTAssertEqual(dressed.frames.delays, plain.delays, name)
            // The canvas only grows, and by the same on both sides, so Clawd
            // stays where he was.
            let size = dressed.frames.pixelSize
            XCTAssertGreaterThanOrEqual(size.height, plain.pixelSize.height, name)
            XCTAssertGreaterThanOrEqual(size.width, plain.pixelSize.width, name)
            XCTAssertEqual((size.width - plain.pixelSize.width).truncatingRemainder(dividingBy: 2), 0, name)
            // Nothing cut off on any side, in the hat's own colours.
            let whole = wholeHatPixels(outfit.hat)
            let colors = Set(outfit.hat.colors.values.map { $0.r << 16 | $0.g << 8 | $0.b })
            for hat in dressed.hats {
                XCTAssertEqual(hat.count, whole, "\(name): clipped")
                XCTAssertTrue(hat.colors.isSubset(of: colors), name)
            }
            for pet in DesktopPetSize.allCases {
                XCTAssertLessThanOrEqual(size.height * pet.pointsPerSpritePixel,
                                         DesktopPetController.windowHeight(for: pet), name)
            }
            // The Touch Bar shows 30 pt of the stage: 120 GIF pixels. Clawd
            // himself jumps out of it in these two, hat or no hat.
            let scale = TouchBarController.metrics.pointsPerSpritePixel
            if !["clawd-happy", "clawd-react-double-jump"].contains(file) {
                XCTAssertLessThanOrEqual(CGFloat(dressed.reach) * scale, 30, name)
            }
            XCTAssertLessThanOrEqual(size.height * scale, 60, "\(name): the whole stage")
        }
    }

    func testHats_artIsWellFormedAndNoTallerThanTheRoomThereIs() {
        for outfit in Outfit.allCases {
            let hat = outfit.hat
            XCTAssertEqual(Set(hat.art.map(\.count)).count, 1, "\(outfit): rows of one length")
            XCTAssertLessThanOrEqual(hat.art.count, 7, "\(outfit)")
            XCTAssertTrue(Set(hat.art.joined()).subtracting(["."]).isSubset(of: Set(hat.colors.keys)), "\(outfit)")
        }
    }

    func testDecode_hatSitsOnTheHead() throws {
        // clawd-typing.gif: the head's top row is ~81-90 px from the top of a
        // 149 px canvas, so the hat needs no extra room.
        let url = try spritesDirectory().appendingPathComponent("working/clawd-typing.gif")
        let dressed = try XCTUnwrap(SpriteFrames.decode(url: url, outfit: .santaHat))
        // It does need 4 px on the right for the pompom, so 4 on the left too.
        XCTAssertEqual(dressed.pixelSize, NSSize(width: 107 + 8, height: 149))
        let bounds = try XCTUnwrap(opaqueBounds(dressed.overlays![0]))
        // About 34 px of hat above the head, brim covering its top row, and
        // centred on the head (x 17...90).
        XCTAssertEqual(Double(bounds.rows.count), Double(Hat.santa.art.count) * ClawdHead.unit, accuracy: 2)
        XCTAssertEqual(Double(bounds.columns.lowerBound), 4 + 17 - ClawdHead.unit, accuracy: 2)
    }

    func testDecode_makesRoomAboveALowHead() throws {
        // Dozing Clawd lies flat with his head at the very top of the GIF.
        let url = try spritesDirectory().appendingPathComponent("sleeping/clawd-dozing.gif")
        let dressed = try XCTUnwrap(SpriteFrames.decode(url: url, outfit: .santaHat))
        XCTAssertEqual(dressed.pixelSize.width, 114, "and 1 px on each side for the pompom")
        XCTAssertEqual(dressed.pixelSize.height, CGFloat(52 + Hat.santa.heightAboveHead))
    }

    // MARK: - Headgear underneath

    /// Pixels of `headgear`'s colours in `surface`, in `columns`.
    private func headgearPixels(_ surface: IOSurface, _ headgear: Headgear, columns: Range<Int>) -> Int {
        surface.lock(options: .readOnly, seed: nil)
        defer { surface.unlock(options: .readOnly, seed: nil) }
        let base = surface.baseAddress.assumingMemoryBound(to: UInt8.self)
        var count = 0
        for y in 0..<surface.height {
            for x in columns.clamped(to: 0..<surface.width) {
                let p = base + y * surface.bytesPerRow + x * 4
                if p[3] >= 128, headgear.hasColor(r: p[2], g: p[1], b: p[0]) { count += 1 }
            }
        }
        return count
    }

    private func head(_ surface: IOSurface) -> (placement: ClawdHead.Placement?, pixels: [ClawdHead.Pixel]) {
        surface.lock(options: .readOnly, seed: nil)
        defer { surface.unlock(options: .readOnly, seed: nil) }
        let pixels = ClawdHead.pixels(of: surface.baseAddress.assumingMemoryBound(to: UInt8.self),
                                      width: surface.width, height: surface.height,
                                      bytesPerRow: surface.bytesPerRow, bgra: true)
        return (ClawdHead.placement(pixels: pixels, width: surface.width, height: surface.height), pixels)
    }

    /// Clear of the lamp Clawd hammers and the box he carries, which share
    /// the headgear's colours.
    private let headgearSprites = [("working/clawd-building.gif", 0..<110), ("working/clawd-carrying.gif", 0..<80)]

    private struct Bareheaded {
        var name: String
        var headgear: Headgear
        var columns: Range<Int>
        var plain: SpriteFrames
        var dressed: [(outfit: Outfit, frames: SpriteFrames)]
    }

    /// Those sprites, plain and in every outfit: decoded once, all at the
    /// same time, for the tests below.
    private static var bareheaded: [Bareheaded] = []

    private func bareheadedSprites() throws -> [Bareheaded] {
        if !Self.bareheaded.isEmpty { return Self.bareheaded }
        let outfits: [Outfit?] = [nil] + Outfit.allCases
        for (name, columns) in headgearSprites {
            let url = try spritesDirectory().appendingPathComponent(name)
            var decoded = [SpriteFrames?](repeating: nil, count: outfits.count)
            let lock = NSLock()
            DispatchQueue.concurrentPerform(iterations: outfits.count) { index in
                let frames = SpriteFrames.decode(url: url, outfit: outfits[index])
                lock.lock()
                decoded[index] = frames
                lock.unlock()
            }
            let all = try decoded.map { try XCTUnwrap($0, name) }
            Self.bareheaded.append(Bareheaded(
                name: name, headgear: try XCTUnwrap(Headgear.bySprite[url.deletingPathExtension().lastPathComponent]),
                columns: columns, plain: all[0],
                dressed: zip(Outfit.allCases, all.dropFirst()).map { ($0, $1) }))
        }
        return Self.bareheaded
    }

    func testDecode_hardHatAndCapComeOffUnderEveryOutfit() throws {
        for sprite in try bareheadedSprites() {
            let (name, headgear, columns) = (sprite.name, sprite.headgear, sprite.columns)
            for frame in sprite.plain.frames {
                XCTAssertGreaterThan(headgearPixels(frame, headgear, columns: columns), 100, "\(name) wears it")
            }
            for (outfit, dressed) in sprite.dressed {
                let side = Int(dressed.pixelSize.width - sprite.plain.pixelSize.width) / 2
                let shifted = (columns.lowerBound + side)..<(columns.upperBound + side)
                for (index, frame) in dressed.frames.enumerated() {
                    // None of it left anywhere, under the hat or around it.
                    XCTAssertEqual(headgearPixels(frame, headgear, columns: shifted), 0,
                                   "\(name) in \(outfit), frame \(index)")
                }
            }
        }
    }

    func testDecode_headgearLeavesAWholeHeadBehind() throws {
        // A heart hides hardly any of the head, so there's nothing for a hole
        // or a leftover speck to hide under.
        for sprite in try bareheadedSprites() {
            let name = sprite.name
            let dressed = try XCTUnwrap(sprite.dressed.first { $0.outfit == .heart }).frames
            for (index, frame) in dressed.frames.enumerated() {
                let (placement, pixels) = head(frame)
                let top = try XCTUnwrap(placement?.top, "\(name), frame \(index)")
                // A head's width with no gaps: at least 56 px of it, as the
                // hammer swings across his right side.
                let row = pixels[((top + 3) * frame.width)..<((top + 4) * frame.width)]
                let left = try XCTUnwrap(row.firstIndex(of: .body), "\(name), frame \(index)")
                XCTAssertTrue(row[left...].prefix(56).allSatisfy { $0 != .clear },
                              "\(name), frame \(index)")
                // Above it on the left, where the headgear was, nothing at
                // all. (Sweat drops fly further out.)
                let above = (0..<max(0, top - 2)).reduce(0) { count, y in
                    count + (20..<60).count { pixels[y * frame.width + $0] != .clear }
                }
                XCTAssertEqual(above, 0, "\(name), frame \(index)")
            }
        }
    }

    func testDecode_carryingKeepsItsBox() throws {
        // The box (the cap's blue, with a yellow sticker) is held in front,
        // overlapping the head's right edge (x ~98 on): every frame keeps
        // every pixel of it, whatever he wears.
        let sprite = try XCTUnwrap(try bareheadedSprites().last)
        let (cap, plain) = (sprite.headgear, sprite.plain)
        for (outfit, dressed) in sprite.dressed {
            let side = Int(dressed.pixelSize.width - plain.pixelSize.width) / 2
            for index in dressed.frames.indices {
                let box = headgearPixels(plain.frames[index], cap, columns: 90..<1000)
                XCTAssertGreaterThan(box, 100)
                XCTAssertEqual(headgearPixels(dressed.frames[index], cap, columns: (90 + side)..<1000), box,
                               "\(outfit), frame \(index)")
            }
        }
    }

    func testEraseHeadgear_paintsOverTheHead_clearsWhatSticksOut() {
        // A 20-wide RGBA canvas: a body-coloured head on rows 10...19 from x 4
        // to 15, and blue cap pixels on it, beside it, and well below it.
        let width = 20, height = 40
        var buffer = [UInt8](repeating: 0, count: width * height * 4)
        func set(_ x: Int, _ y: Int, _ c: (r: Int, g: Int, b: Int)) {
            let p = (y * width + x) * 4
            buffer[p] = UInt8(c.r); buffer[p + 1] = UInt8(c.g); buffer[p + 2] = UInt8(c.b); buffer[p + 3] = 255
        }
        func pixel(_ x: Int, _ y: Int) -> [UInt8] { Array(buffer[((y * width + x) * 4)..<((y * width + x) * 4 + 4)]) }
        let blue = (r: 0x3c, g: 0x79, b: 0xc5)
        let body = ClawdHead.bodyColor
        for y in 10..<20 { for x in 4...15 { set(x, y, body) } }
        set(8, 12, blue)    // on the head
        set(1, 12, blue)    // sticking out to the left
        set(8, 5, blue)     // above the head
        set(1, 38, blue)    // far below: out of reach
        let cap = Headgear(hues: [205...235], left: 5, right: 0, depth: 3)
        buffer.withUnsafeMutableBufferPointer { raw in
            cap.erase(in: raw.baseAddress!, width: width, height: height,
                                   bytesPerRow: width * 4, bgra: false,
                                   placement: ClawdHead.Placement(centerX: 10, top: 10))
        }
        XCTAssertEqual(pixel(8, 12), [UInt8(body.r), UInt8(body.g), UInt8(body.b), 255])
        XCTAssertEqual(pixel(1, 12), [0, 0, 0, 0])
        XCTAssertEqual(pixel(8, 5), [0, 0, 0, 0])
        XCTAssertEqual(pixel(1, 38), [UInt8(blue.r), UInt8(blue.g), UInt8(blue.b), 255])
    }

    func testHueAndSaturation() {
        let orange = Headgear.hueAndSaturation(r: 0xef, g: 0xa7, b: 0x49)
        XCTAssertEqual(orange.hue, 34, accuracy: 1)
        XCTAssertEqual(Headgear.hueAndSaturation(r: 0x3c, g: 0x79, b: 0xc5).hue, 213, accuracy: 1)
        XCTAssertEqual(Headgear.hueAndSaturation(r: 0xdd, g: 0x87, b: 0x6c).hue, 14, accuracy: 1)
        XCTAssertEqual(Headgear.hueAndSaturation(r: 0x9e, g: 0x9e, b: 0x9e).saturation, 0)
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

    func testTroupe_tintsClawdButNeverHisOutfit() throws {
        let bundle = try XCTUnwrap(Bundle(url: try spritesDirectory().deletingLastPathComponent()))
        for outfit in Outfit.allCases {
            let troupe = MascotTroupe(view: NSView(frame: NSRect(x: 0, y: 0, width: 1000, height: 200)),
                                      metrics: DesktopPetController.metrics(for: .medium), lanes: [0...1000],
                                      outfit: { _ in outfit }, spriteBundle: bundle)
            troupe.add(id: "a", colorSlot: 2, isSubagent: false)
            let mascot = try XCTUnwrap(troupe.mascots["a"])
            XCTAssertEqual(mascot.imageView.contentFilters.count, 1)
            XCTAssertTrue(mascot.outfitView.contentFilters.isEmpty, "\(outfit)")
            XCTAssertTrue(mascot.view.contentFilters.isEmpty, "\(outfit)")
            XCTAssertNotNil(mascot.outfitView.layer?.animation(forKey: "clawd.frames"), "\(outfit)")
        }
    }

    // MARK: - The mix

    func testMix_dealsEveryOutfitBeforeRepeatingAny() {
        let mix = OutfitMix()
        let first = (0..<5).map { mix.outfit(for: "a\($0)") }
        let second = (0..<5).map { mix.outfit(for: "b\($0)") }
        XCTAssertEqual(Set(first), Set(Outfit.allCases))
        XCTAssertEqual(Set(second), Set(Outfit.allCases))
        XCTAssertEqual((0..<5).map { mix.outfit(for: "a\($0)") }, first, "everyone keeps his own")
    }

    func testMix_isRandom_andDealtAgainOnRequest() {
        let mix = OutfitMix()
        var seen = Set<Outfit>()
        for _ in 0..<200 {
            seen.insert(mix.outfit(for: "a"))
            mix.dealAgain()
        }
        XCTAssertEqual(seen, Set(Outfit.allCases))
    }

    func testCurrent_mixIgnoresTheDateButNotTheSwitchOrOverride() {
        let mix = OutfitMix()
        let own = mix.outfit(for: "a")
        for day in [date(12, 25), date(7, 4), date(10, 31)] {
            XCTAssertEqual(Outfit.current(for: "a", date: day, environment: [:], enabled: true, mixed: true, mix: mix), own)
            XCTAssertNil(Outfit.current(for: "a", date: day, environment: [:], enabled: false, mixed: true, mix: mix))
            XCTAssertNil(Outfit.current(for: "a", date: day, environment: ["CLAWD_OUTFIT": "none"],
                                        enabled: true, mixed: true, mix: mix))
            XCTAssertEqual(Outfit.current(for: "a", date: day, environment: ["CLAWD_OUTFIT": "heart"],
                                          enabled: true, mixed: true, mix: mix), .heart)
        }
        XCTAssertNil(Outfit.current(for: "a", date: date(7, 4), environment: [:], enabled: true, mixed: false, mix: mix))
    }

    func testMix_aClawdKeepsHisOutfitThroughEveryStateAndOnEveryStage() throws {
        let bundle = try XCTUnwrap(Bundle(url: try spritesDirectory().deletingLastPathComponent()))
        let mix = OutfitMix()
        var asked: [String: Set<Outfit>] = [:]
        let stages = [DesktopPetController.metrics(for: .medium), TouchBarController.metrics].map { metrics in
            MascotTroupe(view: NSView(frame: NSRect(x: 0, y: 0, width: 1000, height: 200)), metrics: metrics,
                         lanes: [0...1000], outfit: { id in
                             let outfit = mix.outfit(for: id)
                             asked[id, default: []].insert(outfit)
                             return outfit
                         }, spriteBundle: bundle)
        }
        for stage in stages {
            for id in ["a", "b", "c"] {
                stage.add(id: id, colorSlot: 0, isSubagent: false)
                stage.set(state: .thinking, tool: nil, id: id)
                stage.set(state: .working, tool: "Bash", id: id)
                XCTAssertNotNil(stage.mascots[id]?.outfitView.layer?.animation(forKey: "clawd.frames"))
            }
        }
        XCTAssertEqual(asked.values.map(\.count), [1, 1, 1], "one outfit each")
        XCTAssertEqual(asked.values.reduce(into: Set()) { $0.formUnion($1) }.count, 3, "all different")
    }

    func testMixSetting_offByDefaultRememberedAndAnnounced() {
        let defaults = UserDefaults.standard, key = "mixedOutfits"
        let saved = defaults.object(forKey: key)
        defer { if let saved { defaults.set(saved, forKey: key) } else { defaults.removeObject(forKey: key) } }
        defaults.removeObject(forKey: key)
        XCTAssertFalse(Preferences.mixedOutfits, "off until the user turns it on")

        var announcements = 0
        let observer = NotificationCenter.default.addObserver(forName: Outfit.didChange, object: nil, queue: nil) { _ in
            announcements += 1
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        Preferences.mixedOutfits = true
        XCTAssertEqual(defaults.object(forKey: key) as? Bool, true, "remembered across launches")
        XCTAssertNotNil(Outfit.current(for: "a", date: date(7, 4), environment: [:], enabled: true))
        Preferences.mixedOutfits = false
        XCTAssertNil(Outfit.current(for: "a", date: date(7, 4), environment: [:], enabled: true))
        XCTAssertEqual(announcements, 2, "each change tells the stages to re-dress")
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
                                  outfit: { _ in outfit }, spriteBundle: bundle)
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
