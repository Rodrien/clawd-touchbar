import CoreGraphics
import Foundation

/// Something Clawd already wears on his head in a sprite. It would poke out
/// around a hat, and a session's tint turns it into a pastel blob, so it
/// comes off under every outfit, leaving a bare, whole head: a heart or a
/// party hat covers far less of it than a Santa hat. Distances are in
/// `ClawdHead.unit`s, from the head's edges and top.
struct Headgear: Equatable {
    /// Its colours, as hue ranges in degrees.
    var hues: [ClosedRange<Double>]
    /// How far it reaches past the head's left and right edges
    /// (negative: stops short of the edge).
    var left: Double
    var right: Double
    /// How far below the head's top it reaches.
    var depth: Double
    /// How much of the forehead it hides right across. That's painted back
    /// in, or a hat's brim would land on his eyes.
    var forehead: Double = 0

    /// Sprites with headgear, by file name.
    ///
    /// The building hard hat: oranges (30-35° and their blends with the
    /// body), sticking out on both sides. The carrying cap: blues (~213°,
    /// edges blending to ~230°) with a yellow badge (~47°), its peak far out
    /// to the left and drooping. The cap ends mid-head; the box held in front
    /// (the same blue, with a yellow sticker) overlaps the head's right edge,
    /// so the search stops well short of it. The hue ranges leave out
    /// Clawd's body (~14°), the hammer's brown handle (~16°) and the sweat
    /// drop (~199°). The hard hat really hides two units of forehead; one
    /// back is what keeps the tip of a hat in sight on the Touch Bar.
    static let bySprite: [String: Headgear] = [
        "clawd-building": Headgear(hues: [24...50], left: 3, right: 3, depth: 1.5, forehead: 1),
        "clawd-carrying": Headgear(hues: [205...235, 40...60], left: 5, right: -4.5, depth: 3.5),
    ]
    /// Greys (the hammer's head) have no hue to speak of.
    static let minimumSaturation = 0.3
    /// Most pixels in a leftover speck; the eyes and props are far bigger.
    static let maximumSpeck = 12

    func hasColor(r: UInt8, g: UInt8, b: UInt8) -> Bool {
        let (hue, saturation) = Self.hueAndSaturation(r: r, g: g, b: b)
        return saturation >= Self.minimumSaturation && hues.contains { $0.contains(hue) }
    }

    /// Takes the headgear off in one frame, given as a premultiplied 8-bit
    /// buffer (top row first). Where it covered his head it is painted over
    /// in body colour; where it stuck out, cleared. `placement` only bounds
    /// the search: headgear hiding half the head can throw it off, so the
    /// head's edges are read from the frame, and the head should be found
    /// again afterwards.
    func erase(in buffer: UnsafeMutablePointer<UInt8>, width: Int, height: Int,
               bytesPerRow: Int, bgra: Bool, placement: ClawdHead.Placement) {
        let unit = ClawdHead.unit
        let (ri, bi) = bgra ? (2, 0) : (0, 2)
        let headLeft = Double(placement.centerX) - Double(ClawdHead.units) * unit / 2
        let headRight = headLeft + Double(ClawdHead.units) * unit
        let minX = max(0, Int((headLeft - left * unit).rounded(.down)))
        let maxX = min(width, Int((headRight + right * unit).rounded(.up)))   // exclusive
        let bottom = min(height, placement.top + Int((max(1, depth) * unit).rounded()))
        guard minX < maxX, bottom > 0 else { return }
        func pixel(_ x: Int, _ y: Int) -> UnsafeMutablePointer<UInt8> { buffer + y * bytesPerRow + x * 4 }

        // The body's edges in each row, before anything is painted.
        let body: [(first: Int, last: Int)?] = (0..<bottom).map { y in
            let xs = (0..<width).filter {
                let p = pixel($0, y)
                return ClawdHead.isBody(r: p[ri], g: p[1], b: p[bi], a: p[3])
            }
            return xs.first.map { ($0, xs.last!) }
        }
        // Which pixels go, by y * width + x. Specks may reach one row below.
        let rows = min(height, bottom + 1)
        var gone = [Bool](repeating: false, count: width * rows)
        for y in 0..<bottom {
            for x in minX..<maxX {
                let p = pixel(x, y)
                if p[3] >= 128, hasColor(r: p[ri], g: p[1], b: p[bi]) { gone[y * width + x] = true }
            }
        }
        // The head's own left edge shows below a slanted cap: go down until a
        // row with no headgear beside it, or his arms, three units down.
        let headRows = max(0, placement.top)..<bottom
        var edge = width
        for y in headRows.prefix(Int(3 * unit)) {
            guard let first = body[y]?.first else { continue }
            edge = min(edge, first)
            if !(minX..<max(minX, first)).contains(where: { gone[y * width + $0] }) { break }
        }
        // Where two of its colours meet, or it meets the body, they blend into
        // greys that match no hue. Those go too: small islands touching it.
        func neighbours(_ index: Int, _ visit: (Int) -> Void) {
            let (x, y) = (index % width, index / width)
            for ny in max(0, y - 1)...min(rows - 1, y + 1) {
                for nx in max(0, x - 1)...min(width - 1, x + 1) { visit(ny * width + nx) }
            }
        }
        var leftover = [Bool](repeating: false, count: width * rows)
        for y in 0..<rows {
            for x in 0..<width where !gone[y * width + x] {
                let p = pixel(x, y)
                leftover[y * width + x] = p[3] > 0 && !ClawdHead.isBody(r: p[ri], g: p[1], b: p[bi], a: p[3])
            }
        }
        var specks: [Int] = []
        for start in leftover.indices where leftover[start] {
            var island = [start], touches = false, next = 0
            leftover[start] = false   // each pixel joins one island
            while next < island.count {
                neighbours(island[next]) { n in
                    if gone[n] { touches = true }
                    if leftover[n] { leftover[n] = false; island.append(n) }
                }
                next += 1
            }
            if touches, island.count <= Self.maximumSpeck { specks += island }
        }
        for index in specks { gone[index] = true }

        for index in gone.indices where gone[index] {
            let (x, y) = (index % width, index / width)
            let p = pixel(x, y)
            // On the head: right of its left edge, with body further right.
            if y < bottom, let row = body[y], x < row.last, x > row.first || (headRows.contains(y) && x >= edge) {
                let c = ClawdHead.bodyColor
                p[ri] = UInt8(c.r); p[1] = UInt8(c.g); p[bi] = UInt8(c.b); p[3] = 255
            } else {
                p[0] = 0; p[1] = 0; p[2] = 0; p[3] = 0
            }
        }
        // The forehead, as wide as the head's top row, behind any prop. The
        // rows it joins are the headgear's shadow, not quite body colour.
        guard forehead > 0, placement.top < bottom, let top = body[max(0, placement.top)] else { return }
        let c = ClawdHead.bodyColor
        for y in max(0, placement.top - Int((forehead * unit).rounded()))..<min(bottom, max(0, placement.top) + 2) {
            for x in top.first...top.last {
                let p = pixel(x, y)
                let isNearBody = abs(Int(p[ri]) - c.r) <= 40 && abs(Int(p[1]) - c.g) <= 40 && abs(Int(p[bi]) - c.b) <= 40
                guard p[3] < 128 || isNearBody else { continue }
                p[ri] = UInt8(c.r); p[1] = UInt8(c.g); p[bi] = UInt8(c.b); p[3] = 255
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
}
