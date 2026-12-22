import CoreGraphics
import Foundation

/// Pixel art worn on Clawd's head, on the sprites' own grid
/// (`ClawdHead.unit`), drawn wherever `ClawdHead` finds the head.
///
/// Every hat is at most seven rows, one of them over the head. That's all
/// the room there is: the Touch Bar shows 120 GIF pixels above the ground and
/// a standing Clawd takes up to 77, and the desktop pet's window fits a jump
/// in a hat this tall (`DesktopPetController.windowHeight`). A witch hat gets
/// its height from a bent tip and a wide brim instead.
struct Hat {
    typealias RGB = (r: Int, g: Int, b: Int)

    /// One character per pixel, a key of `colors`; anything else is clear.
    let art: [String]
    /// Column of `art` above the head's left edge; the head is
    /// `ClawdHead.units` wide.
    let headLeftColumn: Int
    let colors: [Character: RGB]
    /// Rows of `art`, at the bottom, that cover the head.
    static let overlapRows = 1

    /// GIF pixels the hat reaches above the head's top row.
    var heightAboveHead: Int {
        Int((Double(art.count - Self.overlapRows) * ClawdHead.unit).rounded(.up))
    }

    /// The drawn pixels, as rectangles counted from the top left.
    private func cells(at placement: ClawdHead.Placement) -> [(rect: CGRect, color: RGB)] {
        let unit = ClawdHead.unit
        let headLeft = Double(placement.centerX) - Double(ClawdHead.units) * unit / 2
        let originX = headLeft - Double(headLeftColumn) * unit
        let originTop = Double(placement.top) - Double(art.count - Self.overlapRows) * unit
        return art.enumerated().flatMap { row, line in
            line.enumerated().compactMap { column, char in
                guard let color = colors[char] else { return nil }
                let x0 = (originX + Double(column) * unit).rounded()
                let x1 = (originX + Double(column + 1) * unit).rounded()
                let y0 = (originTop + Double(row) * unit).rounded()
                let y1 = (originTop + Double(row + 1) * unit).rounded()
                return (CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0), color)
            }
        }
    }

    /// Room the hat needs beyond a `width`-wide canvas to show whole at every
    /// one of `placements`: above it, and on each side. The sides get the
    /// same, so Clawd stays in the middle of a canvas that grows.
    func margins(placements: [ClawdHead.Placement], width: Int) -> (top: Int, side: Int) {
        var top = 0, side = 0
        for placement in Set(placements) {
            let bounds = cells(at: placement).reduce(CGRect.null) { $0.union($1.rect) }
            guard !bounds.isNull else { continue }
            top = max(top, heightAboveHead - placement.top)
            side = max(side, Int(-bounds.minX), Int(bounds.maxX) - width)
        }
        return (top, side)
    }

    /// Draws the hat for `placement` into `context`, whose coordinates are
    /// GIF pixels with the origin at the bottom left of a canvas
    /// `canvasHeight` tall and `placement` counted from its top.
    func draw(in context: CGContext, placement: ClawdHead.Placement, canvasHeight: Int) {
        context.saveGState()
        context.setShouldAntialias(false)
        for (rect, c) in cells(at: placement) {
            context.setFillColor(red: CGFloat(c.r) / 255, green: CGFloat(c.g) / 255,
                                 blue: CGFloat(c.b) / 255, alpha: 1)
            context.fill(CGRect(x: rect.minX, y: CGFloat(canvasHeight) - rect.maxY,
                                width: rect.width, height: rect.height))
        }
        context.restoreGState()
    }
}

// MARK: - The hats

extension Hat {
    /// R red, r shaded red, W fur, w shaded fur.
    static let santa = Hat(
        art: [
            "......rRRR.....",
            ".....rRRRRRR...",
            "....rRRRRRRRRR.",
            "...rRRRRRRRRRWW",
            "..rRRRRRRRRR.Ww",
            "WWWWWWWWWWWWW..",
            "wwwwwwwwwwwww..",
        ],
        headLeftColumn: 1,
        colors: [
            "R": (0xd8, 0x2a, 0x2a), "r": (0xa3, 0x16, 0x1c),
            "W": (0xfb, 0xfb, 0xf8), "w": (0xd6, 0xdd, 0xe3),
        ])

    /// P purple, p shaded purple, O band, Y buckle. Purple, not black, to
    /// show on the Touch Bar's dark stage.
    static let witch = Hat(
        art: [
            "........pPPP...",
            ".......pPP.PP..",
            "......pPPPP....",
            ".....pPPPPPP...",
            "....oOOYYOOO...",
            "PPPPPPPPPPPPPPP",
            ".ppppppppppppp.",
        ],
        headLeftColumn: 2,
        colors: [
            "P": (0x7d, 0x4b, 0xc4), "p": (0x55, 0x2d, 0x90),
            "O": (0xf5, 0x8a, 0x1f), "o": (0xc4, 0x66, 0x0c), "Y": (0xff, 0xe0, 0x66),
        ])

    /// A heart standing on its tip: R red, r shaded red, W shine.
    static let heart = Hat(
        art: [
            ".RR...RR.",
            "RWRR.RRRr",
            "RRRRRRRRr",
            ".RRRRRRr.",
            "..RRRRr..",
            "...RRr...",
            "....r....",
        ],
        headLeftColumn: -1,
        colors: [
            "R": (0xe8, 0x2c, 0x4c), "r": (0xb0, 0x16, 0x36), "W": (0xff, 0xd3, 0xdc),
        ])

    /// G green, g shaded green, K band, Y buckle.
    static let top = Hat(
        art: [
            "..gGGGGGGGG..",
            "..gGGGGGGGG..",
            "..gGGGGGGGG..",
            "..KKKYYYKKK..",
            "..KKKYKYKKK..",
            "GGGGGGGGGGGGG",
            "ggggggggggggg",
        ],
        headLeftColumn: 1,
        colors: [
            "G": (0x2f, 0xa8, 0x4f), "g": (0x1c, 0x74, 0x34),
            "K": (0x12, 0x45, 0x22), "Y": (0xff, 0xcc, 0x33),
        ])

    /// Striped, with a pompom: P pink, B blue, Y yellow, W and w white.
    static let party = Hat(
        art: [
            "....WWW....",
            "....wWw....",
            "....BBP....",
            "...PPBBP...",
            "..BBPPBBP..",
            ".PPBBPPBBP.",
            ".YYYYYYYYY.",
        ],
        headLeftColumn: 0,
        colors: [
            "P": (0xf2, 0x5c, 0xa2), "B": (0x3f, 0xb8, 0xe8), "Y": (0xff, 0xd8, 0x4a),
            "W": (0xfb, 0xfb, 0xf8), "w": (0xd6, 0xdd, 0xe3),
        ])
}
