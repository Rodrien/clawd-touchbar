import AppKit

/// Desktop pet: the same Clawds as the Touch Bar, walking along the bottom of
/// the screen by the Dock, in a transparent window that lets clicks through
/// everywhere except on a Clawd.
///
/// Window: a borderless, non-activating NSPanel one Clawd-height tall across
/// the Dock's screen, on every Space, kept out of Mission Control and window
/// cycling. Its level sits just under the Dock's: above every app window and
/// floating panel, but the Dock (its magnified icons, an autohiding Dock
/// sliding in) still draws over Clawds. It is left out of full-screen Spaces
/// (no `.fullScreenAuxiliary`), so full-screen apps never have Clawds on top.
///
/// Clicks: the window ignores the mouse by default, so clicks reach whatever
/// is underneath. On every walking tick (and every `restingTickInterval`
/// while all Clawds sleep) it checks the cursor, via `NSEvent.mouseLocation`,
/// against each Clawd's box and only takes mouse events while the cursor is
/// over one. That needs no permission and no event monitor, and unlike relying
/// on the window server's per-pixel transparency test it doesn't depend on how
/// AppKit composites layer-backed views or on which GIF frame is showing.
final class DesktopPetController: MascotStage {
    static let shared = DesktopPetController()

    /// Metrics at `size`. Footprint, window height and walking speed all scale
    /// with the sprite, so a small Clawd doesn't sprint. The default, Medium
    /// (0.5 pt per GIF pixel, ~30pt), is an exact 1:1 on Retina; one point per
    /// pixel (~60pt) looked huge next to the Dock. Sleeping Clawds stay put
    /// (and the timer slows down) instead of sleepwalking across the desktop.
    static func metrics(for size: DesktopPetSize) -> MascotTroupe.Metrics {
        let s = size.pointsPerSpritePixel
        return MascotTroupe.Metrics(
            pointsPerSpritePixel: s,
            footprint: NSSize(width: 72 * s, height: 64 * s),
            subagentScale: 0.75,
            speeds: (0.8 * s)...(1.4 * s),
            tickInterval: 0.03,
            restingStates: [.sleeping],
            restingTickInterval: 0.25,
            crisp: true
        )
    }

    /// Fits the tallest sprite (170 GIF pixels, props included, 187 with a
    /// Santa hat at the top of a jump), with a margin.
    static func windowHeight(for size: DesktopPetSize) -> CGFloat {
        (192 * size.pointsPerSpritePixel).rounded(.up)
    }

    private(set) var size: DesktopPetSize = .medium
    private var metrics: MascotTroupe.Metrics { Self.metrics(for: size) }
    private var windowHeight: CGFloat { Self.windowHeight(for: size) }
    /// How often the Dock is re-measured while the pet shows, to catch Dock
    /// preference changes and apps launching (Beside the Dock) that post no
    /// notification we can rely on.
    private static let geometryRecheckInterval: TimeInterval = 3

    /// Called when a Clawd is clicked, with its mascot id. Clicks that miss
    /// every Clawd go through to the window below and never get here.
    var onTap: ((String?) -> Void)?

    private(set) var placement: DesktopPetPlacement = .off
    private var panel: PetPanel?
    private var troupe: MascotTroupe?
    private var layout: PetLayout?
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var lastGeometryCheck: TimeInterval = 0

    var isInstalled: Bool { panel != nil }

    /// Shows the window with `placement`, or moves Clawds to it if already
    /// showing. `.off` uninstalls.
    /// A new `size` rebuilds the window, which removes every mascot; the
    /// caller re-adds them (`MascotRegistry.syncStage`) when `install` returns true.
    @discardableResult
    func install(placement: DesktopPetPlacement, size: DesktopPetSize) -> Bool {
        guard placement != .off else { uninstall(); return false }
        var rebuilt = false
        if panel != nil, size != self.size {
            uninstall()
            rebuilt = true
        }
        self.size = size
        self.placement = placement
        if panel == nil {
            buildWindow()
            rebuilt = true
        }
        relayout(force: true)
        return rebuilt
    }

    /// Removes the window and every mascot, and stops all timers and observers.
    func uninstall() {
        guard let panel else { return }
        troupe?.stop()
        troupe?.removeAll()
        troupe = nil
        panel.orderOut(nil)
        self.panel = nil
        layout = nil
        placement = .off
        for (center, token) in observers { center.removeObserver(token) }
        observers.removeAll()
        log("desktop pet off")
    }

    // MARK: - MascotStage

    func addMascot(id: String, colorSlot: Int, isSubagent: Bool) {
        guard let troupe, troupe.add(id: id, colorSlot: colorSlot, isSubagent: isSubagent) else { return }
        log("desktop mascot + \(id) (\(troupe.mascots.count) on desktop)")
    }

    func removeMascot(id: String) {
        guard let troupe, troupe.remove(id: id) else { return }
        log("desktop mascot - \(id) (\(troupe.mascots.count) on desktop)")
    }

    func set(state: ClawdState, tool: String?, mascot id: String) {
        troupe?.set(state: state, tool: tool, id: id)
    }

    /// Demo cycle: drive every mascot at once.
    func setAll(state: ClawdState) {
        troupe?.setAll(state: state)
    }

    // MARK: - Window

    private func buildWindow() {
        let panel = PetPanel(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: windowHeight),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) - 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isMovable = false
        panel.isExcludedFromWindowsMenu = true
        panel.animationBehavior = .none

        let view = PetStageView(frame: panel.contentLayoutRect)
        view.wantsLayer = true
        view.autoresizingMask = [.width, .height]
        view.onMouseDown = { [weak self] point in self?.handleClick(at: point) }
        panel.contentView = view

        let troupe = MascotTroupe(view: view, metrics: metrics, lanes: [])
        troupe.onTick = { [weak self] in self?.tick() }
        self.troupe = troupe
        self.panel = panel

        let relayoutNow: (Notification) -> Void = { [weak self] _ in self?.relayout(force: false) }
        let workspace = NSWorkspace.shared.notificationCenter
        observers = [
            (NotificationCenter.default, NotificationCenter.default.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main, using: relayoutNow)),
            (workspace, workspace.addObserver(
                forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main, using: relayoutNow)),
            (workspace, workspace.addObserver(
                forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main, using: relayoutNow)),
            (workspace, workspace.addObserver(
                forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main, using: relayoutNow)),
            (workspace, workspace.addObserver(
                forName: NSWorkspace.didWakeNotification, object: nil, queue: .main, using: relayoutNow)),
        ]

        panel.orderFrontRegardless()
        troupe.start()
    }

    /// Measures the Dock and moves the window and lanes if anything changed.
    private func relayout(force: Bool) {
        guard let panel, let troupe else { return }
        lastGeometryCheck = ProcessInfo.processInfo.systemUptime
        let screens = NSScreen.screens
        guard let index = PetLayout.dockScreenIndex(frames: screens.map { ($0.frame, $0.visibleFrame) }) else { return }
        let screen = screens[index]
        let dock = DockGeometry.detect(frame: screen.frame, visibleFrame: screen.visibleFrame, prefs: DockPrefs.read())
        guard let next = PetLayout.compute(placement: placement, screen: screen.frame, dock: dock,
                                           height: windowHeight, footprint: metrics.footprint.width)
        else { return }
        guard force || next != layout else { return }
        layout = next
        panel.setFrame(next.windowFrame, display: false)
        troupe.lanes = next.lanes
        log("desktop pet: \(placement.rawValue) on screen \(index), dock \(dock.edge) "
            + "thickness \(Int(dock.thickness))\(dock.autohide ? " autohide" : "")"
            + (dock.span.map { " span \(Int($0.lowerBound))-\(Int($0.upperBound))" } ?? "")
            + ", lanes \(next.lanes.map { "\(Int($0.lowerBound))-\(Int($0.upperBound))" })")
    }

    private func tick() {
        guard let panel, let troupe else { return }
        // Take the mouse only while it is over a Clawd.
        let mouse = NSEvent.mouseLocation
        let frame = panel.frame
        let overClawd = frame.contains(mouse)
            && troupe.mascot(at: NSPoint(x: mouse.x - frame.minX, y: mouse.y - frame.minY)) != nil
        if panel.ignoresMouseEvents == overClawd {
            panel.ignoresMouseEvents = !overClawd
        }
        if ProcessInfo.processInfo.systemUptime - lastGeometryCheck >= Self.geometryRecheckInterval {
            relayout(force: false)
        }
    }

    private func handleClick(at point: NSPoint) {
        guard let troupe else { return }
        guard let hit = troupe.mascot(at: point) else {
            // The Clawd walked off between the last tick and the click: let
            // the next click through right away.
            panel?.ignoresMouseEvents = true
            return
        }
        troupe.flash(id: hit)
        log("desktop click -> \(hit)")
        onTap?(hit)
    }

    private func log(_ message: String) {
        FileHandle.standardOutput.write(Data("clawd-touchbar: \(message)\n".utf8))
    }
}

/// Never becomes key or main, so clicking a Clawd doesn't take focus from
/// the app the user is in (the click then focuses the session's terminal).
private final class PetPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Content view of the pet window. Reports clicks in its own coordinates.
private final class PetStageView: NSView {
    var onMouseDown: ((NSPoint) -> Void)?

    /// The panel is never key, so without this the first click would only
    /// "activate" it.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        onMouseDown?(convert(event.locationInWindow, from: nil))
    }
}
