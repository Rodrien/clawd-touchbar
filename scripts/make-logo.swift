// Draws Clawd logo variations from the sprite's pixel grid (the same 15x9
// character as Resources/upstream-svgs), tinted with the exact CIHueAdjust
// angles the per-session mascots use, so logo colours match the Touch Bar.
//
// usage: swiftc -O -o /tmp/make-logo scripts/make-logo.swift
//        /tmp/make-logo <outDir> [--export <design> <resourcesDir>]
// Writes <name>.png (1024 app icon), <name>-tb.png (60 px, 30 pt @2x Control
// Strip tile) and contact-sheet.png. --export also writes the chosen design
// as <resourcesDir>/AppIcon.icns and <resourcesDir>/touchbar-icon.png, the
// two files the app ships (the logo in use is d-peek):
//        /tmp/make-logo /tmp/clawd-logo --export d-peek Resources
import AppKit
import CoreImage

let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "logo-out"
try? FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)
let space = CGColorSpace(name: CGColorSpace.sRGB)!
/// Tile mode renders the Control Strip tile at real pixels: whole-pixel sprite
/// scale, no stars, and a plain rounded square instead of the icon squircle.
var tileMode = false

// MARK: - Colours

func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}
let clawd: UInt32 = 0xDE886D
let hueAngles: [CGFloat] = [0, 2.4, -2.0, 1.2, -0.9, 3.1, 0.6, -1.4]   // MascotTroupe.hueAngles

/// The body colour of colour slot `slot`, run through CIHueAdjust like the mascots.
func slotColor(_ slot: Int) -> CGColor {
    let angle = hueAngles[slot % hueAngles.count]
    if angle == 0 { return rgb(clawd) }
    let ctx = CIContext(options: [.workingColorSpace: space, .outputColorSpace: space])
    let input = CIImage(color: CIColor(cgColor: rgb(clawd))).cropped(to: CGRect(x: 0, y: 0, width: 1, height: 1))
    let f = CIFilter(name: "CIHueAdjust")!
    f.setValue(input, forKey: kCIInputImageKey)
    f.setValue(angle, forKey: kCIInputAngleKey)
    var px = [UInt8](repeating: 0, count: 4)
    ctx.render(f.outputImage!, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
               format: .RGBA8, colorSpace: space)
    return CGColor(srgbRed: CGFloat(px[0]) / 255, green: CGFloat(px[1]) / 255, blue: CGFloat(px[2]) / 255, alpha: 1)
}

// MARK: - Clawd

enum Pose { case stand, cheer, wave, sleepy }

/// Pixel rects in sprite coordinates (top-left origin, 15 wide, rows 4...14).
func clawdRects(_ pose: Pose) -> (body: [CGRect], eyes: [CGRect]) {
    var body = [CGRect(x: 2, y: 6, width: 11, height: 7)]                       // torso
    for x in [3, 5, 9, 11] { body.append(CGRect(x: x, y: 13, width: 1, height: 2)) }  // legs
    switch pose {
    case .stand, .sleepy:
        body += [CGRect(x: 0, y: 9, width: 2, height: 2), CGRect(x: 13, y: 9, width: 2, height: 2)]
    case .cheer:
        body += [CGRect(x: 1, y: 4, width: 1, height: 3), CGRect(x: 0, y: 3, width: 1, height: 2),
                 CGRect(x: 13, y: 4, width: 1, height: 3), CGRect(x: 14, y: 3, width: 1, height: 2)]
    case .wave:
        body += [CGRect(x: 0, y: 9, width: 2, height: 2),
                 CGRect(x: 13, y: 4, width: 1, height: 3), CGRect(x: 14, y: 3, width: 1, height: 2)]
    }
    let eyes = pose == .sleepy
        ? [CGRect(x: 4, y: 9, width: 1, height: 1), CGRect(x: 10, y: 9, width: 1, height: 1)]
        : [CGRect(x: 4, y: 8, width: 1, height: 2), CGRect(x: 10, y: 8, width: 1, height: 2)]
    return (body, eyes)
}

/// Draws one Clawd whose feet stand at (x: centre, y: baseline) in a top-left
/// canvas of height `H`, `s` pixels per sprite pixel.
func drawClawd(_ c: CGContext, H: CGFloat, cx: CGFloat, baseline: CGFloat, s: CGFloat,
               slot: Int = 0, pose: Pose = .stand, flip: Bool = false, outline: CGColor? = nil) {
    var s = s, cx = cx, baseline = baseline
    if tileMode {
        s = max(1, s.rounded()); baseline = baseline.rounded()
        cx = (cx - 7.5 * s).rounded() + 7.5 * s
    }
    let (body, eyes) = clawdRects(pose)
    func place(_ r: CGRect) -> CGRect {
        let x = flip ? 15 - r.maxX : r.minX
        let top = baseline - (15 - r.minY) * s
        return CGRect(x: cx - 7.5 * s + x * s, y: H - (top + r.height * s), width: r.width * s, height: r.height * s)
    }
    if let outline {   // a halo so overlapping Clawds stay separate
        c.setFillColor(outline)
        let pad = tileMode ? 1 : s * 0.6
        for r in body { c.fill(place(r).insetBy(dx: -pad, dy: -pad)) }
    }
    c.setFillColor(slotColor(slot))
    for r in body { c.fill(place(r)) }
    c.setFillColor(rgb(0x000000))
    for r in eyes { c.fill(place(r)) }
}

// MARK: - Canvas helpers

struct Design {
    let name: String
    let title: String
    let draw: (CGContext, CGFloat) -> Void   // context, canvas size (square, top-left maths)
}

func squircle(_ c: CGContext, _ S: CGFloat, fill: CGColor, gradientTo: CGColor? = nil) {
    // Big Sur icon grid: 824/1024 body, ~22.5% corner radius.
    let inset = tileMode ? 7 : S * 100 / 1024, side = S - 2 * inset, radius = tileMode ? 8 : side * 0.225
    let path = CGPath(roundedRect: CGRect(x: inset, y: inset, width: side, height: side),
                      cornerWidth: radius, cornerHeight: radius, transform: nil)
    c.saveGState()
    c.addPath(path)
    c.clip()
    if let gradientTo {
        let g = CGGradient(colorsSpace: space, colors: [gradientTo, fill] as CFArray, locations: [0, 1])!
        c.drawLinearGradient(g, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: S), options: [])
    } else {
        c.setFillColor(fill)
        c.fill(CGRect(x: 0, y: 0, width: S, height: S))
    }
    c.restoreGState()
}

func pixelStars(_ c: CGContext, _ S: CGFloat, _ pts: [(CGFloat, CGFloat)], size: CGFloat, color: CGColor) {
    if tileMode { return }
    c.setFillColor(color)
    for (x, y) in pts {
        let px = x * S, py = S - y * S, k = size * S
        c.fill(CGRect(x: px - k / 2, y: py - k / 2, width: k, height: k))
        c.fill(CGRect(x: px - k / 2, y: py + k / 2, width: k, height: k))
        c.fill(CGRect(x: px - k / 2, y: py - 3 * k / 2, width: k, height: k))
        c.fill(CGRect(x: px + k / 2, y: py - k / 2, width: k, height: k))
        c.fill(CGRect(x: px - 3 * k / 2, y: py - k / 2, width: k, height: k))
    }
}

let navy = rgb(0x1A1A2E)          // the Touch Bar stage background
let navyTop = rgb(0x2B2B4A)
let cream = rgb(0xF4EFE6)
let star = rgb(0xFFE7A8, 0.9)

// MARK: - Variations
// Coordinates are fractions of the full 1024 canvas; the icon body spans
// roughly 0.1...0.9. Baselines are where the feet touch down.

let designs: [Design] = [
    Design(name: "a-trio", title: "A · Trio") { c, S in
        squircle(c, S, fill: navy, gradientTo: navyTop)
        drawClawd(c, H: S, cx: S * 0.26, baseline: S * 0.64, s: S * 0.017, slot: 2)
        drawClawd(c, H: S, cx: S * 0.74, baseline: S * 0.64, s: S * 0.017, slot: 1, flip: true)
        drawClawd(c, H: S, cx: S * 0.50, baseline: S * 0.72, s: S * 0.022, slot: 0, pose: .cheer, outline: navy)
        pixelStars(c, S, [(0.24, 0.27), (0.77, 0.25)], size: 0.012, color: star)
    },
    Design(name: "b-pyramid", title: "B · Pyramid") { c, S in
        squircle(c, S, fill: navy, gradientTo: navyTop)
        let s = S * 0.0213, base = S * 0.78
        drawClawd(c, H: S, cx: S * 0.335, baseline: base, s: s, slot: 2)
        drawClawd(c, H: S, cx: S * 0.665, baseline: base, s: s, slot: 1, flip: true)
        // The top one stands on their heads (the torso top is 9 rows up).
        drawClawd(c, H: S, cx: S * 0.50, baseline: base - 9 * s, s: s, slot: 0, pose: .cheer)
        pixelStars(c, S, [(0.22, 0.30), (0.79, 0.28)], size: 0.012, color: star)
    },
    Design(name: "c-touchbar", title: "C · On the Touch Bar") { c, S in
        squircle(c, S, fill: cream)
        // a black Touch Bar strip with a navy stage and Clawds walking on it
        let barH = S * 0.26, barY = S * 0.37, inset = S * 0.15
        let bar = CGRect(x: inset, y: S - barY - barH, width: S - 2 * inset, height: barH)
        c.setFillColor(rgb(0x0B0B10))
        c.addPath(CGPath(roundedRect: bar, cornerWidth: barH * 0.22, cornerHeight: barH * 0.22, transform: nil)); c.fillPath()
        let stage = bar.insetBy(dx: S * 0.02, dy: S * 0.02)
        c.setFillColor(navy)
        c.addPath(CGPath(roundedRect: stage, cornerWidth: barH * 0.14, cornerHeight: barH * 0.14, transform: nil)); c.fillPath()
        let s = S * 0.0135, base = barY + barH - S * 0.045
        let walkers: [(CGFloat, Int, Pose, Bool, CGFloat)] = [(0.27, 3, .stand, false, 0), (0.42, 0, .wave, false, -3),
                                                              (0.58, 1, .stand, true, 0), (0.73, 2, .stand, false, 0)]
        for (x, slot, pose, flip, lift) in walkers {
            drawClawd(c, H: S, cx: S * x, baseline: base + lift * s, s: s, slot: slot, pose: pose, flip: flip)
        }
    },
    Design(name: "d-peek", title: "D · Peekaboo") { c, S in
        squircle(c, S, fill: navy, gradientTo: navyTop)
        // two smaller Clawds behind, waving over the big one's shoulders
        if tileMode {
            // The tile gets its own, tighter layout in real pixels (crop offset
            // 7) so it fills the 30 pt slot: the big Clawd at 3 px per sprite
            // pixel, the pair behind at 2, raised so both eyes clear its head.
            let o: CGFloat = 7, mid = o + 30, base = o + 51
            drawClawd(c, H: S, cx: mid - 16, baseline: base - 19, s: 2, slot: 1, pose: .wave)
            drawClawd(c, H: S, cx: mid + 16, baseline: base - 19, s: 2, slot: 2, pose: .wave, flip: true)
            drawClawd(c, H: S, cx: mid, baseline: base, s: 3, slot: 0, outline: navy)
            return
        }
        drawClawd(c, H: S, cx: S * 0.29, baseline: S * 0.60, s: S * 0.019, slot: 1, pose: .wave)
        drawClawd(c, H: S, cx: S * 0.71, baseline: S * 0.60, s: S * 0.019, slot: 2, pose: .wave, flip: true)
        drawClawd(c, H: S, cx: S * 0.50, baseline: S * 0.80, s: S * 0.030, slot: 0, outline: navy)
    },
    Design(name: "e-grid", title: "E · Four sessions") { c, S in
        squircle(c, S, fill: cream)
        let s = S * 0.020
        let cells: [(CGFloat, CGFloat, Int, Pose, Bool)] = [(0.33, 0.46, 0, .wave, false), (0.67, 0.46, 1, .stand, true),
                                                           (0.33, 0.76, 2, .stand, false), (0.67, 0.76, 3, .sleepy, true)]
        for (x, y, slot, pose, flip) in cells {
            drawClawd(c, H: S, cx: S * x, baseline: S * y, s: s, slot: slot, pose: pose, flip: flip)
        }
    },
    Design(name: "f-parade", title: "F · Parade") { c, S in
        squircle(c, S, fill: navy, gradientTo: rgb(0x3A2A55))
        // a receding line, drawn back to front so the big one overlaps
        let steps: [(CGFloat, CGFloat, CGFloat, Int)] = [(0.79, 0.43, 0.010, 3), (0.69, 0.51, 0.014, 2),
                                                         (0.55, 0.62, 0.019, 1), (0.34, 0.78, 0.026, 0)]
        for (x, y, s, slot) in steps {
            drawClawd(c, H: S, cx: S * x, baseline: S * y, s: S * s, slot: slot, flip: true, outline: navy)
        }
        pixelStars(c, S, [(0.24, 0.27), (0.50, 0.22)], size: 0.011, color: star)
    },
    Design(name: "g-totem", title: "G · Totem") { c, S in
        squircle(c, S, fill: navy, gradientTo: navyTop)
        // each Clawd stands on the head of the one below
        var base = S * 0.85
        for (s, slot, pose) in [(0.030, 2, Pose.stand), (0.024, 1, .stand), (0.018, 0, .cheer)] {
            let px = tileMode ? max(1, (S * s).rounded()) : S * s
            drawClawd(c, H: S, cx: S * 0.5, baseline: base, s: S * s, slot: slot, pose: pose)
            base -= 9 * px
        }
        pixelStars(c, S, [(0.25, 0.30), (0.76, 0.42)], size: 0.012, color: star)
    },
]

// MARK: - Render

func render(_ d: Design, size: Int) -> CGImage {
    let c = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.interpolationQuality = .none
    c.setShouldAntialias(false)
    d.draw(c, CGFloat(size))
    return c.makeImage()!
}

func writePNG(_ img: CGImage, _ path: String) {
    let rep = NSBitmapImageRep(cgImage: img)
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
}

var icons: [(Design, CGImage, CGImage)] = []
for d in designs {
    tileMode = false
    let big = render(d, size: 1024)
    // Control Strip tile (30 pt @2x): the same layout drawn on a 75 px canvas
    // with whole-pixel sprites, cropped to its central 60 px.
    tileMode = true
    let tb = render(d, size: 75).cropping(to: CGRect(x: 7, y: 7, width: 60, height: 60))!
    writePNG(big, "\(outDir)/\(d.name).png")
    writePNG(tb, "\(outDir)/\(d.name)-tb.png")
    icons.append((d, big, tb))
}

// Contact sheet: icon, then a black Touch Bar strip with the tile at 1:1 and 2x.
let cell: CGFloat = 360, cols = 4, rows = (icons.count + cols - 1) / cols
let sheetW = Int(cell) * cols, cellH: CGFloat = cell + 200
let sheetH = Int(cellH) * rows
let sheet = CGContext(data: nil, width: sheetW, height: sheetH, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
sheet.setFillColor(rgb(0xE9E6E1)); sheet.fill(CGRect(x: 0, y: 0, width: sheetW, height: sheetH))
NSGraphicsContext.current = NSGraphicsContext(cgContext: sheet, flipped: false)
for (i, (d, big, tb)) in icons.enumerated() {
    let col = CGFloat(i % cols), row = CGFloat(i / cols)
    let x0 = col * cell, top = CGFloat(sheetH) - row * cellH
    sheet.interpolationQuality = .high
    sheet.draw(big, in: CGRect(x: x0 + 20, y: top - 20 - (cell - 40), width: cell - 40, height: cell - 40))
    let strip = CGRect(x: x0 + 20, y: top - cell - 150, width: cell - 40, height: 140)
    sheet.setFillColor(rgb(0x000000))
    sheet.addPath(CGPath(roundedRect: strip, cornerWidth: 12, cornerHeight: 12, transform: nil)); sheet.fillPath()
    sheet.interpolationQuality = .none   // actual Touch Bar pixels, then a 2x zoom
    sheet.draw(tb, in: CGRect(x: strip.minX + 30, y: strip.midY - 30, width: 60, height: 60))
    sheet.draw(tb, in: CGRect(x: strip.minX + 150, y: strip.midY - 60, width: 120, height: 120))
    let label = NSAttributedString(string: d.title, attributes: [.font: NSFont.boldSystemFont(ofSize: 22),
                                                                 .foregroundColor: NSColor.black])
    label.draw(at: CGPoint(x: x0 + 24, y: top - cellH + 12))
}
writePNG(sheet.makeImage()!, "\(outDir)/contact-sheet.png")
print("wrote \(icons.count) variations to \(outDir)")

// MARK: - Export

let args = CommandLine.arguments
if let flag = args.firstIndex(of: "--export"), args.count > flag + 2 {
    let name = args[flag + 1], resources = args[flag + 2]
    guard let (_, big, tb) = icons.first(where: { $0.0.name == name }) else {
        print("no design named \(name)"); exit(1)
    }
    writePNG(tb, "\(resources)/touchbar-icon.png")

    // The icon set: every size downsampled smoothly from the 1024 render.
    let iconset = NSTemporaryDirectory() + "AppIcon.iconset"
    try? FileManager.default.removeItem(atPath: iconset)
    try! FileManager.default.createDirectory(atPath: iconset, withIntermediateDirectories: true)
    for pt in [16, 32, 128, 256, 512] {
        for scale in [1, 2] {
            let px = pt * scale
            let c = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            c.interpolationQuality = .high
            c.draw(big, in: CGRect(x: 0, y: 0, width: px, height: px))
            writePNG(c.makeImage()!, "\(iconset)/icon_\(pt)x\(pt)\(scale == 2 ? "@2x" : "").png")
        }
    }
    let iconutil = Process()
    iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
    iconutil.arguments = ["-c", "icns", iconset, "-o", "\(resources)/AppIcon.icns"]
    try! iconutil.run()
    iconutil.waitUntilExit()
    guard iconutil.terminationStatus == 0 else { print("iconutil failed"); exit(1) }
    print("exported \(name) to \(resources)/AppIcon.icns and \(resources)/touchbar-icon.png")
}
