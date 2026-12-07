// Renders a CSS-animated SVG (as shipped by clawd-on-desk) to a cropped,
// transparent, looping GIF using WebKit, the way the sprites in
// Resources/sprites/ were produced. Ground shadows are hidden.
//
// usage: swiftc -O -o /tmp/svg2gif scripts/svg2gif.swift
//        /tmp/svg2gif <in.svg> <out.gif> <startSeconds> <durationSeconds> [fps=15] [size=152] [minHeight=0]
//
// - start/duration pick the loop: skip one-shot intros by starting after them.
// - size 152 matches the scale of the existing sprites.
// - minHeight pads transparent headroom above a short sprite so it renders at
//   the same scale as the others (the Touch Bar fits each GIF into 60x48pt).
import AppKit
import WebKit
import ImageIO
import UniformTypeIdentifiers

let args = CommandLine.arguments
guard args.count >= 5 else { print("usage: svg2gif in.svg out.gif start duration [fps] [size] [minHeight]"); exit(2) }
let inPath = args[1], outPath = args[2]
let start = Double(args[3])!, duration = Double(args[4])!
let fps = args.count > 5 ? Double(args[5])! : 15
let size = args.count > 6 ? CGFloat(Double(args[6])!) : 152
let minHeight = args.count > 7 ? Int(args[7])! : 0

var svg = try! String(contentsOfFile: inPath, encoding: .utf8)
// Force the render size; hide ground shadows (the shipped GIFs have none).
svg = svg.replacingOccurrences(of: #"width="\d+" height="\d+""#, with: "width=\"\(Int(size))\" height=\"\(Int(size))\"", options: .regularExpression, range: svg.range(of: "<svg[^>]*>", options: .regularExpression))
let html = """
<html><head><style>html,body{margin:0;background:transparent}[class*="shadow"],[id*="shadow"]{display:none}</style></head>
<body>\(svg)</body></html>
"""

final class Renderer: NSObject, WKNavigationDelegate {
    let web: WKWebView
    let window: NSWindow
    var frames: [CGImage] = []
    init(size: CGFloat) {
        let cfg = WKWebViewConfiguration()
        web = WKWebView(frame: NSRect(x: 0, y: 0, width: size, height: size), configuration: cfg)
        web.setValue(false, forKey: "drawsBackground")
        window = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: size, height: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.contentView = web
        super.init()
        web.navigationDelegate = self
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor in await self.capture() }
    }
    @MainActor func capture() async {
        let n = Int((duration * fps).rounded())
        for i in 0..<n {
            let t = (start + Double(i) / fps) * 1000
            _ = try? await web.evaluateJavaScript("document.getAnimations().forEach(a=>{a.pause();a.currentTime=\(t)});true")
            try? await Task.sleep(nanoseconds: 30_000_000)
            let config = WKSnapshotConfiguration()
            config.rect = NSRect(x: 0, y: 0, width: size, height: size)
            config.snapshotWidth = NSNumber(value: Double(size))
            guard let img = try? await web.takeSnapshot(configuration: config),
                  let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { print("snapshot failed at \(i)"); exit(1) }
            frames.append(cg)
        }
        write()
        exit(0)
    }
    func write() {
        // Union bounding box of non-transparent pixels across all frames.
        var minX = Int.max, minY = Int.max, maxX = -1, maxY = -1
        var bitmaps: [[UInt8]] = []
        let w = frames[0].width, h = frames[0].height
        for f in frames {
            var px = [UInt8](repeating: 0, count: w * h * 4)
            let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.draw(f, in: CGRect(x: 0, y: 0, width: w, height: h))
            for y in 0..<h { for x in 0..<w where px[(y * w + x) * 4 + 3] > 127 {
                minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y) } }
            bitmaps.append(px)
        }
        // Extend the crop upwards (top-left origin) for headroom; the render
        // canvas is transparent there.
        let height = max(maxY - minY + 1, minHeight)
        let top = max(0, maxY + 1 - height)
        let crop = CGRect(x: minX, y: top, width: maxX - minX + 1, height: maxY + 1 - top)
        let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: outPath) as CFURL, UTType.gif.identifier as CFString, frames.count, nil)!
        CGImageDestinationSetProperties(dest, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        let delay = 1.0 / fps
        for f in frames {
            CGImageDestinationAddImage(dest, f.cropping(to: crop)!, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: delay, kCGImagePropertyGIFUnclampedDelayTime: delay]] as CFDictionary)
        }
        CGImageDestinationFinalize(dest)
        print("wrote \(outPath): \(frames.count) frames, \(Int(crop.width))x\(Int(crop.height))")
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
let r = Renderer(size: size)
r.window.orderFrontRegardless()
r.web.loadHTMLString(html, baseURL: nil)
app.run()
