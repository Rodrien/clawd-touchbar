import AppKit
import CoreImage
import ServiceManagement

/// Menu bar item: the live sessions (click one to jump to its terminal), plus
/// the app's few switches. The icon is a monochrome Clawd outline that turns
/// into the full-colour sprite, with a count, while sessions are waiting on the
/// user. In menu-bar-only mode it is Clawd's only presence.
final class StatusMenu: NSObject, NSMenuDelegate {

    struct Hooks {
        var sessions: () -> [MascotRegistry.SessionSummary]
        var focus: (String) -> Void
        var showSetup: () -> Void
        var isDemoRunning: () -> Bool
        var setDemoRunning: (Bool) -> Void
        var hasTouchBar: Bool
        var displayMode: () -> DisplayMode
        var setDisplayMode: (DisplayMode) -> Void
        var desktopPet: () -> DesktopPetPlacement
        var setDesktopPet: (DesktopPetPlacement) -> Void
        var desktopPetSize: () -> DesktopPetSize
        var setDesktopPetSize: (DesktopPetSize) -> Void
    }

    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let hooks: Hooks
    private let icons = StatusMenu.makeIcons()
    private var dotCache: [Int: NSImage] = [:]

    init(hooks: Hooks) {
        self.hooks = hooks
        super.init()
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        statusItem.menu = menu
        refresh(attentionCount: 0)
    }

    /// Swap the icon, and show how many sessions are waiting, when sessions
    /// start or stop asking for input.
    func refresh(attentionCount: Int) {
        guard let button = statusItem.button else { return }
        let waiting = attentionCount > 0
        if let icons {
            button.image = waiting ? icons.attention : icons.template
            button.imagePosition = .imageLeading
            button.title = waiting ? "\(attentionCount)" : ""
        } else {
            button.title = waiting ? "Clawd \(attentionCount)" : "Clawd"
        }
        button.toolTip = switch attentionCount {
        case 0: "Clawd"
        case 1: "Clawd: a session needs your input"
        default: "Clawd: \(attentionCount) sessions need your input"
        }
    }

    // MARK: - NSMenuDelegate

    /// Rebuilt on every open so the session list is always current.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        let sessions = hooks.sessions()
        let header = NSMenuItem(
            title: sessions.isEmpty ? "No live sessions"
                : sessions.count == 1 ? "1 live session" : "\(sessions.count) live sessions",
            action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        for session in sessions {
            menu.addItem(sessionItem(session))
        }

        menu.addItem(.separator())

        let onTouchBar = hooks.displayMode() == .touchBar
        if onTouchBar {
            let paused = TouchBarController.shared.isPaused
            menu.addItem(item(paused ? "Resume Touch Bar" : "Pause Touch Bar",
                              action: #selector(togglePause), key: "p"))
        }

        let settings = NSMenuItem(title: "Settings", action: nil, keyEquivalent: "")
        settings.submenu = settingsMenu(onTouchBar: onTouchBar)
        menu.addItem(settings)

        menu.addItem(item("Show Setup…", action: #selector(showSetup)))
        menu.addItem(.separator())
        menu.addItem(item("Quit Clawd", action: #selector(quit), key: "q"))
    }

    private func settingsMenu(onTouchBar: Bool) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false

        let header = NSMenuItem(title: "Show Clawd on", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)

        let touchBar = item("Touch Bar", action: #selector(chooseTouchBar))
        touchBar.state = onTouchBar ? .on : .off
        touchBar.isEnabled = hooks.hasTouchBar
        touchBar.toolTip = hooks.hasTouchBar
            ? "Walking Clawds on the Touch Bar, plus this menu"
            : "This Mac has no Touch Bar"
        touchBar.indentationLevel = 1
        menu.addItem(touchBar)

        let menuBar = item("Menu Bar Only", action: #selector(chooseMenuBarOnly))
        menuBar.state = onTouchBar ? .off : .on
        menuBar.isEnabled = hooks.hasTouchBar
        menuBar.toolTip = "Leave the Touch Bar to other apps; track sessions from this menu"
        menuBar.indentationLevel = 1
        menu.addItem(menuBar)

        menu.addItem(.separator())

        let pet = NSMenuItem(title: "Desktop Pet", action: nil, keyEquivalent: "")
        pet.submenu = desktopPetMenu()
        menu.addItem(pet)

        menu.addItem(.separator())

        let login = item("Launch at Login", action: #selector(toggleLaunchAtLogin))
        switch SMAppService.mainApp.status {
        case .enabled: login.state = .on
        case .requiresApproval:
            login.state = .mixed
            login.toolTip = "Waiting for approval in System Settings › General › Login Items"
        default: login.state = .off
        }
        menu.addItem(login)

        if onTouchBar || hooks.desktopPet() != .off {
            let demo = item("Demo Mode", action: #selector(toggleDemo))
            demo.state = hooks.isDemoRunning() ? .on : .off
            demo.toolTip = "Cycle every Clawd through all states every 2 seconds"
            menu.addItem(demo)
        }
        return menu
    }

    private func desktopPetMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let current = hooks.desktopPet()
        let choices: [(DesktopPetPlacement, String, String)] = [
            (.off, "Off", "No Clawds on the desktop"),
            (.alongDock, "Along the Dock",
             "Clawds walk along the bottom of the screen, standing on top of the Dock"),
            (.besideDock, "Beside the Dock",
             "Clawds stay in the empty space left and right of the Dock, never over its icons"),
        ]
        for (placement, title, tip) in choices {
            let choice = item(title, action: #selector(chooseDesktopPet(_:)))
            choice.representedObject = placement.rawValue
            choice.state = placement == current ? .on : .off
            choice.toolTip = tip
            menu.addItem(choice)
        }

        menu.addItem(.separator())
        let header = NSMenuItem(title: "Size", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        let currentSize = hooks.desktopPetSize()
        for size in DesktopPetSize.allCases {
            let choice = item("\(size.title) (~\(size.approximateHeight) pt)", action: #selector(chooseDesktopPetSize(_:)))
            choice.representedObject = size.rawValue
            choice.state = size == currentSize ? .on : .off
            choice.indentationLevel = 1
            menu.addItem(choice)
        }
        return menu
    }

    // MARK: - Items

    private func item(_ title: String, action: Selector, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }

    private func sessionItem(_ session: MascotRegistry.SessionSummary) -> NSMenuItem {
        let name = session.cwd.map { ($0 as NSString).lastPathComponent } ?? "Unknown session"
        var detail = Self.describe(session.state, tool: session.tool)
        if session.subagents > 0 {
            detail += session.subagents == 1 ? " · 1 agent" : " · \(session.subagents) agents"
        }
        let item = NSMenuItem(title: "\(name) — \(detail)", action: #selector(focusSession(_:)), keyEquivalent: "")
        item.target = self
        item.image = dot(slot: session.colorSlot)
        item.representedObject = session.mascotId   // resolved to its session like a Touch Bar tap
        item.isEnabled = session.cwd != nil
        item.toolTip = session.cwd.map { "Jump to \($0)" }
        if session.state == .asking {
            item.attributedTitle = NSAttributedString(
                string: item.title,
                attributes: [.font: NSFont.menuFont(ofSize: 0).bold])
        }
        return item
    }

    static func describe(_ state: ClawdState, tool: String?) -> String {
        switch state {
        case .waking: return "starting"
        case .idle: return "idle"
        case .thinking: return "thinking"
        case .working:
            if tool == StateMachine.compactTool { return "compacting" }
            return tool.map { "working · \($0)" } ?? "working"
        case .happy: return "done"
        case .error: return "error"
        case .notification: return "notification"
        case .asking: return tool.map { "needs you · \($0)" } ?? "needs you"
        case .awaiting: return "your turn"
        case .sleeping: return "asleep"
        }
    }

    // MARK: - Actions

    @objc private func focusSession(_ sender: NSMenuItem) {
        guard let mascotId = sender.representedObject as? String else { return }
        hooks.focus(mascotId)
    }

    @objc private func togglePause() {
        let stage = TouchBarController.shared
        stage.setPaused(!stage.isPaused)
    }

    @objc private func chooseTouchBar() {
        hooks.setDisplayMode(.touchBar)
    }

    @objc private func chooseMenuBarOnly() {
        hooks.setDisplayMode(.menuBarOnly)
    }

    @objc private func chooseDesktopPet(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let placement = DesktopPetPlacement(rawValue: raw) else { return }
        hooks.setDesktopPet(placement)
    }

    @objc private func chooseDesktopPetSize(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let size = DesktopPetSize(rawValue: raw) else { return }
        hooks.setDesktopPetSize(size)
    }

    @objc private func toggleLaunchAtLogin() {
        let service = SMAppService.mainApp
        do {
            switch service.status {
            case .enabled:
                try service.unregister()
            case .requiresApproval:
                SMAppService.openSystemSettingsLoginItems()
            default:
                try service.register()
                if service.status == .requiresApproval {
                    SMAppService.openSystemSettingsLoginItems()
                }
            }
        } catch {
            let alert = NSAlert()
            alert.messageText = "Couldn't change Launch at Login"
            alert.informativeText = error.localizedDescription
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
    }

    @objc private func toggleDemo() {
        hooks.setDemoRunning(!hooks.isDemoRunning())
    }

    @objc private func showSetup() {
        hooks.showSetup()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    // MARK: - Images

    /// A dot in the session's Touch Bar colour, hue-shifted with the same
    /// filter and angle as its mascot so the two always match.
    private func dot(slot: Int) -> NSImage {
        let index = slot % TouchBarController.hueAngles.count
        if let cached = dotCache[index] { return cached }
        let size = NSSize(width: 10, height: 10)
        let base = NSImage(size: size, flipped: false) { rect in
            Self.clawdOrange.setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 0.5, dy: 0.5)).fill()
            return true
        }
        var image = base
        let angle = TouchBarController.hueAngles[index]
        if angle != 0,
           let tiff = base.tiffRepresentation, let input = CIImage(data: tiff),
           let filter = CIFilter(name: "CIHueAdjust") {
            filter.setValue(input, forKey: kCIInputImageKey)
            filter.setValue(angle, forKey: kCIInputAngleKey)
            if let output = filter.outputImage {
                let rep = NSCIImageRep(ciImage: output)
                let shifted = NSImage(size: size)
                shifted.addRepresentation(rep)
                image = shifted
            }
        }
        dotCache[index] = image
        return image
    }

    private static let clawdOrange = NSColor(srgbRed: 0.85, green: 0.47, blue: 0.34, alpha: 1)

    /// Builds both menu bar icons from the first frame of an idle sprite:
    /// cropped to its visible pixels and scaled without smoothing (it's pixel
    /// art). The template version is the silhouette with the eyes punched out.
    private static func makeIcons() -> (template: NSImage, attention: NSImage)? {
        guard let url = Bundle.main.url(forResource: "clawd-idle-reading", withExtension: "gif", subdirectory: "sprites/idle"),
              let source = NSImage(contentsOf: url),
              let cg = source.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let space = CGColorSpace(name: CGColorSpace.sRGB)
        else { return nil }

        let w = cg.width, h = cg.height
        var px = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let colour = ctx.makeImage() else { return nil }

        var minX = w, minY = h, maxX = -1, maxY = -1
        for y in 0..<h {
            for x in 0..<w where px[(y * w + x) * 4 + 3] > 0 {
                minX = min(minX, x); maxX = max(maxX, x)
                minY = min(minY, y); maxY = max(maxY, y)
            }
        }
        guard maxX >= minX else { return nil }
        let crop = CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)

        for i in stride(from: 0, to: px.count, by: 4) {
            let a = px[i + 3]
            guard a > 0 else { continue }
            let luminance = (0.3 * Double(px[i]) + 0.59 * Double(px[i + 1]) + 0.11 * Double(px[i + 2])) / Double(a)
            px[i] = 0; px[i + 1] = 0; px[i + 2] = 0
            if luminance < 0.3 { px[i + 3] = 0 }   // eyes
        }
        guard let silhouette = ctx.makeImage(),
              let templateCG = silhouette.cropping(to: crop),
              let colourCG = colour.cropping(to: crop)
        else { return nil }
        return (scaled(templateCG, template: true), scaled(colourCG, template: false))
    }

    private static func scaled(_ cg: CGImage, template: Bool) -> NSImage {
        let height: CGFloat = 15
        let size = NSSize(width: (CGFloat(cg.width) * height / CGFloat(cg.height)).rounded(), height: height)
        let image = NSImage(size: size, flipped: false) { rect in
            guard let context = NSGraphicsContext.current else { return false }
            context.imageInterpolation = .none
            context.cgContext.draw(cg, in: rect)
            return true
        }
        image.isTemplate = template
        return image
    }
}

private extension NSFont {
    var bold: NSFont { NSFontManager.shared.convert(self, toHaveTrait: .boldFontMask) }
}
