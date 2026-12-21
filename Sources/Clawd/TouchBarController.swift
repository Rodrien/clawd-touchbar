import AppKit

final class TouchBarController: MascotStage {
    static let shared = TouchBarController()

    private let trayIdentifier = NSTouchBarItem.Identifier("dev.bhavya.clawd-touchbar.tray")
    private let modalIdentifier = NSTouchBarItem.Identifier("dev.bhavya.clawd-touchbar.modal-stage")

    private var trayItem: NSCustomTouchBarItem?
    private var modalTouchBar: NSTouchBar?
    private var heartbeatTimer: Timer?

    // v2 layout: Clawd takes only the left region of the app area, Control Strip
    // stays visible on the right (with our tray item visible inside it). Total Touch
    // Bar width on M1 13" MBP is ~1085pt; expanded Control Strip eats ~250pt; an
    // escape button on the left eats ~80pt; that leaves ~755pt for the app region.
    // 600pt keeps Clawd well clear of the Control Strip boundary at all times.
    private let stageWidth: CGFloat = 600
    private let stageHeight: CGFloat = 60     // modal allows past 30pt cap (verified up to 80pt)
    /// Sprites, walking and hit-testing; shared with the desktop pet.
    ///
    /// Footprint 60x48: walking bounds and spacing; the sprite is drawn at its
    /// own size, centred on it. 0.25 points per GIF pixel makes Clawd ~15pt
    /// tall. Only the bottom 30pt of the stage is visible on the Touch Bar, and
    /// at this scale the props above his head (thought bubble, asking
    /// lightbulb, waking "!", confetti) still fit; at 0.28+ they start getting
    /// cut off. Chosen from Touch Bar captures of every state. (Fitting each GIF
    /// to a box instead made Clawd up to 1.7x bigger in prop-free sprites than
    /// in ones with bubbles or confetti above his head.)
    static let metrics = MascotTroupe.Metrics(
        pointsPerSpritePixel: 0.25,
        footprint: NSSize(width: 60, height: 48),
        subagentScale: 0.75,
        speeds: 0.35...0.65,
        tickInterval: 0.03
    )

    /// Colour slot tints; see `MascotTroupe.hueAngles`.
    static let hueAngles = MascotTroupe.hueAngles

    private var container: NSView?
    private var troupe: MascotTroupe?

    /// Called on a tap anywhere on the stage, with the id of the mascot under
    /// the finger, or nil if the tap missed them all.
    var onTap: ((String?) -> Void)?
    private var tapTarget: TapTarget?
    private var trayTapTarget: TapTarget?

    /// True while the stage is dismissed and the Touch Bar belongs to the
    /// focused app again. Hook events keep updating mascots in the background.
    private(set) var isPaused = false
    var onPauseChange: ((Bool) -> Void)?
    /// Extra horizontal reach around each mascot: they are small and moving.
    private let tapSlop: CGFloat = 14

    /// NSGestureRecognizer needs an NSObject target; this keeps the controller
    /// a plain class.
    private final class TapTarget: NSObject {
        let handler: (NSGestureRecognizer) -> Void
        init(_ handler: @escaping (NSGestureRecognizer) -> Void) { self.handler = handler }
        @objc func fire(_ recognizer: NSGestureRecognizer) { handler(recognizer) }
    }

    /// True while the stage owns the Touch Bar (or is merely paused). False in
    /// menu-bar-only mode, when every call below is a harmless no-op.
    var isInstalled: Bool { container != nil }

    func install() {
        guard !isInstalled else { return }
        installControlStripTray()
        presentModalStage()
        startHeartbeat()
        troupe?.start()
    }

    /// Tears the stage down completely (menu-bar-only mode). The registry keeps
    /// tracking sessions; `install()` plus a registry `syncStage()` brings every
    /// mascot back.
    func uninstall() {
        guard isInstalled else { return }
        cleanup()
        troupe?.removeAll()
        troupe = nil
        container = nil
        isPaused = false
    }

    /// Drive one mascot's visible state. `tool` is the Claude Code tool name
    /// from PreToolUse; the animator uses it to pick a tool-specific sprite.
    func set(state: ClawdState, tool: String? = nil, mascot id: String) {
        troupe?.set(state: state, tool: tool, id: id)
    }

    /// Demo cycle: drive every mascot at once.
    func setAll(state: ClawdState) {
        troupe?.setAll(state: state)
    }

    func addMascot(id: String, colorSlot: Int, isSubagent: Bool) {
        guard let troupe, troupe.add(id: id, colorSlot: colorSlot, isSubagent: isSubagent) else { return }
        log("mascot + \(id) (slot \(colorSlot)\(isSubagent ? ", subagent" : ""), \(troupe.mascots.count) on stage)")
    }

    func removeMascot(id: String) {
        guard let troupe, troupe.remove(id: id) else { return }
        log("mascot - \(id) (\(troupe.mascots.count) on stage)")
    }

    /// Hand the Touch Bar back to the focused app (Safari tabs, QuickType, ...)
    /// or take it over again. Also toggled by tapping the logo in the Control Strip.
    func setPaused(_ paused: Bool) {
        guard paused != isPaused, let bar = modalTouchBar else { return }
        isPaused = paused
        if paused {
            NSTouchBarPrivate.dismissSystemModal(touchBar: bar)
        } else {
            NSTouchBarPrivate.presentSystemModal(touchBar: bar, placement: 0, systemTrayItemIdentifier: trayIdentifier)
        }
        trayItem?.view.alphaValue = paused ? 0.45 : 1
        log(paused ? "paused: Touch Bar handed back" : "resumed: stage presented")
        onPauseChange?(paused)
    }

    func cleanup() {
        heartbeatTimer?.invalidate(); heartbeatTimer = nil
        troupe?.stop()
        if let bar = modalTouchBar {
            NSTouchBarPrivate.dismissSystemModal(touchBar: bar)
        }
        if let item = trayItem {
            NSTouchBarItemPrivate.removeSystemTrayItem(item)
            DFRElementSetControlStripPresenceForIdentifier(trayIdentifier.rawValue as NSString, false)
        }
        trayItem = nil
        trayTapTarget = nil
        modalTouchBar = nil
    }

    // MARK: - Control Strip anchor

    /// Minimal tray item required as the anchor for the modal Touch Bar API. The
    /// modal-present call passes this identifier so the system knows which tray slot
    /// "owns" the modal presentation.
    private func installControlStripTray() {
        let item = NSCustomTouchBarItem(identifier: trayIdentifier)
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 30, height: 30))
        view.wantsLayer = true
        view.layer?.cornerRadius = 4
        view.layer?.masksToBounds = true
        if let logo = Self.trayLogo() {
            // 60 px pixel art for a 30 pt @2x slot: draw it 1:1, unsmoothed.
            view.layer?.contents = logo
            view.layer?.contentsGravity = .resizeAspect
            view.layer?.magnificationFilter = .nearest
        } else {
            view.layer?.backgroundColor = NSColor.systemOrange.cgColor   // unbundled run
        }
        item.view = view

        let target = TapTarget { [weak self] _ in
            guard let self else { return }
            self.setPaused(!self.isPaused)
        }
        let tap = NSClickGestureRecognizer(target: target, action: #selector(TapTarget.fire(_:)))
        tap.allowedTouchTypes = .direct
        view.addGestureRecognizer(tap)
        trayTapTarget = target

        NSTouchBarItemPrivate.addSystemTrayItem(item)
        DFRElementSetControlStripPresenceForIdentifier(trayIdentifier.rawValue as NSString, true)
        trayItem = item
    }

    /// The Clawd logo tile (Resources/touchbar-icon.png, made by
    /// scripts/make-logo.swift), or nil outside the app bundle.
    private static func trayLogo() -> CGImage? {
        guard let url = Bundle.main.url(forResource: "touchbar-icon", withExtension: "png"),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil)
        else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    // MARK: - Modal stage

    /// Builds a wide NSTouchBar containing one full-width white "stage" with Clawd
    /// inside, and presents it via the private modal Touch Bar API. The presentation
    /// overrides whatever the focused app's Touch Bar would normally show.
    private func presentModalStage() {
        let stage = NSCustomTouchBarItem(identifier: modalIdentifier)

        let container = NSView(frame: NSRect(x: 0, y: 0, width: stageWidth, height: stageHeight))
        container.wantsLayer = true
        // Dark navy — a "night sky" Clawd habitat, contrasts orange character well
        container.layer?.backgroundColor = NSColor(srgbRed: 0.10, green: 0.10, blue: 0.18, alpha: 1.0).cgColor

        self.container = container
        troupe = MascotTroupe(view: container, metrics: Self.metrics, lanes: [0...stageWidth])

        let target = TapTarget { [weak self] recognizer in self?.handleTap(recognizer) }
        let tap = NSClickGestureRecognizer(target: target, action: #selector(TapTarget.fire(_:)))
        tap.allowedTouchTypes = .direct
        container.addGestureRecognizer(tap)
        tapTarget = target

        stage.view = container

        let bar = NSTouchBar()
        bar.defaultItemIdentifiers = [modalIdentifier]
        bar.templateItems = [stage]
        modalTouchBar = bar

        // v2: placement 0 = modal lives in the app region only; Control Strip stays
        // visible on the right. v1 used placement 1, which hides the Control Strip.
        NSTouchBarPrivate.presentSystemModal(
            touchBar: bar,
            placement: 0,
            systemTrayItemIdentifier: trayIdentifier
        )
    }

    // MARK: - Tap to jump

    private func handleTap(_ recognizer: NSGestureRecognizer) {
        guard let container, let troupe else { return }
        let x = recognizer.location(in: container).x
        let hit = troupe.mascot(atX: x, slop: tapSlop)
        if let hit { troupe.flash(id: hit) }
        log("tap at x=\(Int(x)) -> \(hit ?? "no mascot")")
        onTap?(hit)
    }

    private func log(_ message: String) {
        FileHandle.standardOutput.write(Data("clawd-touchbar: \(message)\n".utf8))
    }

    // MARK: - Heartbeat

    /// Re-asserts Control Strip presence every 60s. Addresses the sleep/wake
    /// item-eviction failure mode. Does NOT recover from a full ControlStrip daemon
    /// crash (macOS Tahoe regression) — that requires `killall ControlStrip`.
    private func startHeartbeat() {
        let timer = Timer(timeInterval: 60.0, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            DFRElementSetControlStripPresenceForIdentifier(self.trayIdentifier.rawValue as NSString, true)
        }
        RunLoop.main.add(timer, forMode: .common)
        heartbeatTimer = timer
    }
}
