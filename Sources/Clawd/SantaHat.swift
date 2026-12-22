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

    // MARK: - Headgear underneath

    /// Something Clawd already wears on his head in a sprite. Wider than the
    /// Santa hat, it pokes out around it, and a session's tint turns it into
    /// a pastel blob, so it comes off under the Santa hat. Distances are in
    /// hat pixels (`unit`), from the head's edges and top.
    struct Headgear: Equatable {
        /// Its colours, as hue ranges in degrees.
        var hues: [ClosedRange<Double>]
        /// How far it reaches past the head's left and right edges
        /// (negative: stops short of the edge).
        var left: Double
        var right: Double
        /// How far below the head's top it reaches.
        var depth: Double
    }

    /// The building hard hat: oranges (30-35° and their blends with the
    /// body), sticking out on both sides. The carrying cap: blues (~213°,
    /// edges blending to ~230°) with a yellow badge (~47°), its peak far out
    /// to the left and drooping. The cap ends mid-head; the box held in front
    /// (the same blue, with a yellow sticker) overlaps the head's right edge,
    /// so the search stops well short of it. The hue ranges leave out
    /// Clawd's body (~14°), the hammer's brown handle (~16°) and the sweat
    /// drop (~199°).
    static let headgear: [String: Headgear] = [
        "clawd-building": Headgear(hues: [24...50], left: 3, right: 3, depth: 1),
        "clawd-carrying": Headgear(hues: [205...235, 40...60], left: 5, right: -4.5, depth: 3),
    ]
    /// Greys (the hammer's head) have no hue to speak of.
    static let headgearMinimumSaturation = 0.3

    /// Takes `headgear` off in one frame, given as a premultiplied 8-bit
    /// buffer (top row first), so the Santa hat replaces it instead of
    /// sitting on top of it. Where it covers his head (body on both sides in
    /// the same row) it is painted over in body colour; where it sticks out,
    /// cleared. That doesn't lean on `placement`, which a cap hiding half
    /// the head can throw off; `placement` only bounds the search.
    static func eraseHeadgear(_ headgear: Headgear, in buffer: UnsafeMutablePointer<UInt8>,
                              width: Int, height: Int, bytesPerRow: Int, bgra: Bool,
                              placement: Placement) {
        let (ri, bi) = bgra ? (2, 0) : (0, 2)
        let headLeft = Double(placement.centerX) - Double(headUnits) * unit / 2
        let headRight = headLeft + Double(headUnits) * unit
        let minX = max(0, Int((headLeft - headgear.left * unit).rounded(.down)))
        let maxX = min(width, Int((headRight + headgear.right * unit).rounded(.up)))   // exclusive
        let bottom = min(height, placement.top + Int((max(Double(overlapRows), headgear.depth) * unit).rounded()))
        guard minX < maxX, bottom > 0 else { return }
        func isBody(_ p: UnsafeMutablePointer<UInt8>) -> Bool {
            p[3] > 200
                && abs(Int(p[ri]) - bodyColor.r) <= colorTolerance
                && abs(Int(p[1]) - bodyColor.g) <= colorTolerance
                && abs(Int(p[bi]) - bodyColor.b) <= colorTolerance
        }
        for y in 0..<bottom {
            let row = buffer + y * bytesPerRow
            let body = (0..<width).filter { isBody(row + $0 * 4) }
            for x in minX..<maxX {
                let p = row + x * 4
                guard p[3] >= 128 else { continue }
                let (hue, saturation) = hueAndSaturation(r: p[ri], g: p[1], b: p[bi])
                guard saturation >= headgearMinimumSaturation,
                      headgear.hues.contains(where: { $0.contains(hue) }) else { continue }
                if let first = body.first, let last = body.last, first < x, x < last {
                    p[ri] = UInt8(bodyColor.r); p[1] = UInt8(bodyColor.g); p[bi] = UInt8(bodyColor.b); p[3] = 255
                } else {
                    p[0] = 0; p[1] = 0; p[2] = 0; p[3] = 0
                }
            }
        }
    }

    /// Hue in degrees (0..<360) and HSV saturation (0...1).
    static func hueAndSaturation(r: UInt8, g: UInt8, b: UInt8) -> (hue: Double, saturation: Double) {
        let (r, g, b) = (Double(r), Double(g), Double(b))
        let high = max(r, g, b), low = min(r, g, b), range = high - low
        guard high > 0, range > 0 else { return (0, 0) }
        var hue: Double
        if high == r {
            hue = 60 * ((g - b) / range)
        } else if high == g {
            hue = 60 * (2 + (b - r) / range)
        } else {
            hue = 60 * (4 + (r - g) / range)
        }
        if hue < 0 { hue += 360 }
        return (hue, range / high)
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
