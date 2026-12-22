import CoreGraphics
import Foundation

/// Clawd's head, found frame by frame in the sprite itself, so whatever he
/// wears (`Hat`) follows him through every animation (bouncing, squashing,
/// lying down) without per-sprite tables.
enum ClawdHead {

    /// Clawd's head is 11 units wide in the upstream SVGs.
    static let units = 11
    /// GIF pixels per unit: the upstream sprites draw a 74 px head. Hats are
    /// drawn on the same grid.
    static let unit: Double = 74.0 / Double(units)

    /// Where the head is in one frame, in GIF pixels with the top row as 0.
    struct Placement: Hashable {
        /// Centre of the head.
        var centerX: Int
        /// Top row of the head.
        var top: Int
    }

    // MARK: - Finding the head

    /// Clawd's body colour in every upstream sprite (`#DE886D` in the SVGs,
    /// `#dd876c` once rendered to GIF).
    static let bodyColor: (r: Int, g: Int, b: Int) = (0xdd, 0x87, 0x6c)
    static let colorTolerance = 8

    static func isBody(r: UInt8, g: UInt8, b: UInt8, a: UInt8) -> Bool {
        a > 200
            && abs(Int(r) - bodyColor.r) <= colorTolerance
            && abs(Int(g) - bodyColor.g) <= colorTolerance
            && abs(Int(b) - bodyColor.b) <= colorTolerance
    }

    /// A row counts as the top of the head when it has at least this many
    /// body-coloured pixels side by side, and so do the rows just below.
    /// Clawd's head is ~74 px wide; arms, legs and sparkles are much narrower
    /// (four feet in the air, when he's on his back, don't add up to a head),
    /// and props (headphones, the hard hat, a box) cover at most part of it.
    static let minimumHeadPixels = 24
    /// Stray pixels of another colour don't end a run this close together.
    static let maximumRunGap = 2
    static let headRowsChecked = 4
    /// Widest a row can be and still be only head: 74 px normally, up to 91
    /// squashed flat (the error sprite); an arm alongside adds ~13.
    static let maximumHeadWidth = 96
    /// Narrower than this, part of the head is hidden behind a prop.
    static let minimumVisibleHeadWidth = 66

    /// What a pixel shows, as far as finding the head goes.
    enum Pixel: UInt8 {
        case clear, body, other
    }

    /// The head in a frame given as a pixel map (row-major, top row first),
    /// or nil when no head is visible.
    static func placement(pixels: [Pixel], width: Int, height: Int) -> Placement? {
        guard width > 0, height > 0, pixels.count == width * height else { return nil }
        func at(_ x: Int, _ y: Int) -> Pixel {
            (0..<width).contains(x) ? pixels[y * width + x] : .clear
        }
        /// The longest run of body colour in row `y`.
        func run(_ y: Int) -> Int {
            var longest = 0, start = 0, last = Int.min / 2
            for x in 0..<width where pixels[y * width + x] == .body {
                if x - last > maximumRunGap + 1 { start = x }
                last = x
                longest = max(longest, x - start + 1)
            }
            return longest
        }
        // The first of `headRowsChecked` wide rows on end (fewer at the bottom).
        var top = 0, wide = 0
        while top + wide < height, wide < headRowsChecked {
            if run(top + wide) >= minimumHeadPixels {
                wide += 1
            } else {
                top += wide + 1
                wide = 0
            }
        }
        guard top < height else { return nil }
        // Edges of the head in each of its top rows.
        var rows: [(y: Int, left: Int, right: Int)] = []
        for y in top..<min(height, top + 6) {
            let body = (0..<width).filter { at($0, y) == .body }
            if let l = body.first, let r = body.last { rows.append((y, l, r)) }
        }
        func span(_ row: (y: Int, left: Int, right: Int)) -> Int { row.right - row.left + 1 }
        // The row closest to a whole head: a prop (the magnifier, a broom)
        // hides part of some rows, an arm beside the head widens others.
        // Rows far wider than any head are skipped outright.
        let head = Int((Double(units) * unit).rounded())
        guard let best = rows.filter({ span($0) <= maximumHeadWidth })
            .min(by: { abs(span($0) - head) < abs(span($1) - head) })
        else {
            let left = rows.map(\.left).sorted()[rows.count / 2]
            let right = rows.map(\.right).sorted()[rows.count / 2]
            return Placement(centerX: (left + right + 1) / 2, top: top)
        }
        var (left, right) = (best.left, best.right)
        if span(best) < minimumVisibleHeadWidth {
            // Half hidden: the edge against the background is real, the one
            // against the prop isn't. Measure a whole head from the real one.
            let leftIsReal = at(left - 1, best.y) == .clear
            let rightIsReal = at(right + 1, best.y) == .clear
            if leftIsReal && !rightIsReal {
                right = left + head - 1
            } else if rightIsReal && !leftIsReal {
                left = right - head + 1
            }
        }
        return Placement(centerX: (left + right + 1) / 2, top: top)
    }

    /// Pixel map of a premultiplied 8-bit RGBA or BGRA buffer.
    static func pixels(of buffer: UnsafePointer<UInt8>, width: Int, height: Int,
                       bytesPerRow: Int, bgra: Bool) -> [Pixel] {
        var pixels = [Pixel](repeating: .clear, count: width * height)
        let (ri, bi) = bgra ? (2, 0) : (0, 2)
        for y in 0..<height {
            let row = buffer + y * bytesPerRow
            for x in 0..<width {
                let p = row + x * 4
                if p[3] < 128 { continue }
                pixels[y * width + x] = isBody(r: p[ri], g: p[1], b: p[bi], a: p[3]) ? .body : .other
            }
        }
        return pixels
    }

    /// One placement per frame, with frames where the head is hidden (a
    /// prop in front, a blink of a squash) borrowing the nearest frame's, so
    /// the hat doesn't flicker. nil when no frame shows a head.
    static func fillGaps(_ placements: [Placement?]) -> [Placement]? {
        guard let firstFound = placements.firstIndex(where: { $0 != nil }) else { return nil }
        var last = placements[firstFound]!
        return placements.map { found in
            if let found { last = found }
            return last
        }
    }
}
