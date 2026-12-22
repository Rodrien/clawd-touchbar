import CoreGraphics
import Foundation

/// A pixel-art Santa hat worn on Clawd's head, found frame by frame in the
/// sprite itself, so it follows him through every animation (bouncing,
/// squashing, lying down) without per-sprite tables.
enum SantaHat {

    /// Where the hat goes in one frame, in GIF pixels with the top row as 0.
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

    /// A row counts as the top of the head when at least this many pixels in
    /// it are body-coloured, and so do the rows just below. Clawd's head is
    /// ~74 px wide; arms, legs and sparkles are much narrower, and props
    /// (headphones, the hard hat, a box) cover at most part of the head.
    static let minimumHeadPixels = 24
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
        let counts = (0..<height).map { y in (0..<width).count { at($0, y) == .body } }
        guard let top = (0..<height).first(where: { y in
            (y..<min(height, y + headRowsChecked)).allSatisfy { counts[$0] >= minimumHeadPixels }
        }) else { return nil }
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
        let head = Int((Double(headUnits) * unit).rounded())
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
                let isBody = p[3] > 200
                    && abs(Int(p[ri]) - bodyColor.r) <= colorTolerance
                    && abs(Int(p[1]) - bodyColor.g) <= colorTolerance
                    && abs(Int(p[bi]) - bodyColor.b) <= colorTolerance
                pixels[y * width + x] = isBody ? .body : .other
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

    // MARK: - Drawing

    /// The hat, one character per hat pixel: R red, r shaded red, W fur,
    /// w shaded fur, anything else clear. Columns 1...11 sit over Clawd's
    /// 11-unit-wide head; the brim's bottom row covers its top row.
    static let art: [String] = [
        "......rRRR.....",
        ".....rRRRRRR...",
        "....rRRRRRRRRR.",
        "...rRRRRRRRRRWW",
        "..rRRRRRRRRR.Ww",
        "WWWWWWWWWWWWW..",
        "wwwwwwwwwwwww..",
    ]
    /// Column of `art` above the head's left edge.
    static let headLeftColumn = 1
    /// Clawd's head is 11 units wide in the upstream SVGs.
    static let headUnits = 11
    /// Rows of `art` that cover the head.
    static let overlapRows = 1

    /// GIF pixels per hat pixel: the upstream sprites draw a 74 px head.
    static let unit: Double = 74.0 / Double(headUnits)

    static let colors: [Character: (r: Int, g: Int, b: Int)] = [
        "R": (0xd8, 0x2a, 0x2a),
        "r": (0xa3, 0x16, 0x1c),
        "W": (0xfb, 0xfb, 0xf8),
        "w": (0xd6, 0xdd, 0xe3),
    ]

    /// GIF pixels the hat reaches above the head's top row.
    static var heightAboveHead: Int {
        Int((Double(art.count - overlapRows) * unit).rounded(.up))
    }

    /// Draws the hat for `placement` into `context`, whose coordinates are
    /// GIF pixels with the origin at the bottom left of a canvas
    /// `canvasHeight` tall and `placement` counted from its top.
    static func draw(in context: CGContext, placement: Placement, canvasHeight: Int) {
        let headLeft = Double(placement.centerX) - Double(headUnits) * unit / 2
        let originX = headLeft - Double(headLeftColumn) * unit
        // Top edge of the art, in top-down pixels.
        let originTop = Double(placement.top) - Double(art.count - overlapRows) * unit
        context.saveGState()
        context.setShouldAntialias(false)
        for (row, line) in art.enumerated() {
            for (column, char) in line.enumerated() {
                guard let c = colors[char] else { continue }
                let x0 = (originX + Double(column) * unit).rounded()
                let x1 = (originX + Double(column + 1) * unit).rounded()
                let y0 = (originTop + Double(row) * unit).rounded()
                let y1 = (originTop + Double(row + 1) * unit).rounded()
                context.setFillColor(red: CGFloat(c.r) / 255, green: CGFloat(c.g) / 255,
                                     blue: CGFloat(c.b) / 255, alpha: 1)
                context.fill(CGRect(x: x0, y: Double(canvasHeight) - y1, width: x1 - x0, height: y1 - y0))
            }
        }
        context.restoreGState()
    }
}
