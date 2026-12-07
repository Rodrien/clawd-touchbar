import AppKit
import CoreImage

final class TouchBarController: MascotStage {
    static let shared = TouchBarController()

    private let trayIdentifier = NSTouchBarItem.Identifier("dev.bhavya.clawd-touchbar.tray")
    private let modalIdentifier = NSTouchBarItem.Identifier("dev.bhavya.clawd-touchbar.modal-stage")

    private var trayItem: NSCustomTouchBarItem?
    private var modalTouchBar: NSTouchBar?
    private var heartbeatTimer: Timer?
    private var walkTimer: Timer?

    // v2 layout: Clawd takes only the left region of the app area, Control Strip
    // stays visible on the right (with our tray item visible inside it). Total Touch
    // Bar width on M1 13" MBP is ~1085pt; expanded Control Strip eats ~250pt; an
    // escape button on the left eats ~80pt; that leaves ~755pt for the app region.
    // 600pt keeps Clawd well clear of the Control Strip boundary at all times.
    private let stageWidth: CGFloat = 600
    private let stageHeight: CGFloat = 60     // modal allows past 30pt cap (verified up to 80pt)
    /// Nominal footprint of one mascot: walking bounds and spacing. The sprite
    /// itself is drawn at its own size (see `pointsPerSpritePixel`), centred on
    /// this box and standing on the ground.
    private let clawdWidth: CGFloat = 60
    private let clawdHeight: CGFloat = 48
    /// Every sprite is drawn at this many points per GIF pixel. All upstream
    /// sprites draw Clawd at the same pixel size, so one fixed scale keeps him
    /// the same size in every state. (Fitting each GIF to a box instead made
    /// Clawd up to 1.7x bigger in prop-free sprites than in ones with bubbles or
    /// confetti above his head.)
    ///
    /// 0.25 makes Clawd ~15pt tall. Only the bottom 30pt of the stage is visible
    /// on the Touch Bar, and at this scale the props above his head (thought
    /// bubble, asking lightbulb, waking "!", confetti) still fit; at 0.28+ they
    /// start getting cut off. Chosen from Touch Bar captures of every state.
    private let pointsPerSpritePixel: CGFloat = 0.25
    /// Subagent mascots render at this fraction of a session mascot's size.
    private let subagentScale: CGFloat = 0.75

    /// CIHueAdjust angles (radians) per colour slot. Slot 0 keeps Clawd's own
    /// orange; the rest are spread so neighbouring slots read as distinct.
    static let hueAngles: [CGFloat] = [0, 2.4, -2.0, 1.2, -0.9, 3.1, 0.6, -1.4]

    /// One walking Clawd on the stage.
    private final class Mascot {
        let imageView = NSImageView()
        lazy var animator = SpriteAnimator(imageView: imageView)
        let size: NSSize
        var x: CGFloat
        var direction: CGFloat
        let speed: CGFloat

        init(size: NSSize, x: CGFloat, direction: CGFloat, speed: CGFloat) {
            self.size = size
            self.x = x
            self.direction = direction
            self.speed = speed
        }
    }

    private var container: NSView?
    private var mascots: [String: Mascot] = [:]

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
        startWalking()
    }

    /// Tears the stage down completely (menu-bar-only mode). The registry keeps
    /// tracking sessions; `install()` plus a registry `syncStage()` brings every
    /// mascot back.
    func uninstall() {
        guard isInstalled else { return }
        cleanup()
        for mascot in mascots.values { mascot.imageView.removeFromSuperview() }
        mascots.removeAll()
        container = nil
        isPaused = false
    }

    /// Drive one mascot's visible state. `tool` is the Claude Code tool name
    /// from PreToolUse; the animator uses it to pick a tool-specific sprite.
    func set(state: ClawdState, tool: String? = nil, mascot id: String) {
        mascots[id]?.animator.set(state: state, tool: tool)
    }

    /// Demo cycle: drive every mascot at once.
    func setAll(state: ClawdState) {
        for mascot in mascots.values { mascot.animator.set(state: state, tool: nil) }
    }

    func addMascot(id: String, colorSlot: Int, isSubagent: Bool) {
        guard mascots[id] == nil, let container else { return }
        let scale = isSubagent ? subagentScale : 1
        let size = NSSize(width: clawdWidth * scale, height: clawdHeight * scale)
        let mascot = Mascot(
            size: size,
            x: CGFloat.random(in: 0...(stageWidth - size.width)),
            direction: Bool.random() ? 1 : -1,
            // Slightly different speeds keep several mascots from marching in lockstep.
            speed: CGFloat.random(in: 0.35...0.65)
        )
        let angle = Self.hueAngles[colorSlot % Self.hueAngles.count]
        if angle != 0, let filter = CIFilter(name: "CIHueAdjust") {
            filter.setValue(angle, forKey: kCIInputAngleKey)
            mascot.imageView.layerUsesCoreImageFilters = true
            mascot.imageView.contentFilters = [filter]
        }
        mascot.animator.set(state: .idle, animated: false)
        layout(mascot)
        mascot.imageView.alphaValue = 0
        container.addSubview(mascot.imageView)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.3
            mascot.imageView.animator().alphaValue = 1
        }
        mascots[id] = mascot
        log("mascot + \(id) (slot \(colorSlot)\(isSubagent ? ", subagent" : ""), \(mascots.count) on stage)")
    }

    func removeMascot(id: String) {
        guard let mascot = mascots.removeValue(forKey: id) else { return }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.3
            mascot.imageView.animator().alphaValue = 0
        }, completionHandler: {
            mascot.imageView.removeFromSuperview()
        })
        log("mascot - \(id) (\(mascots.count) on stage)")
    }

    /// Hand the Touch Bar back to the focused app (Safari tabs, QuickType, ...)
    /// or take it over again. Also toggled by tapping the Control Strip square.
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
        walkTimer?.invalidate(); walkTimer = nil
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
        view.layer?.backgroundColor = NSColor.systemOrange.cgColor
        view.layer?.cornerRadius = 4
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
        guard let container else { return }
        let x = recognizer.location(in: container).x
        let hit = mascots
            .filter { _, m in
                let frame = m.imageView.frame.insetBy(dx: -tapSlop, dy: 0)
                return frame.minX <= x && x <= frame.maxX
            }
            .min { abs($0.value.imageView.frame.midX - x) < abs($1.value.imageView.frame.midX - x) }
        if let mascot = hit?.value { flash(mascot) }
        log("tap at x=\(Int(x)) -> \(hit?.key ?? "no mascot")")
        onTap?(hit?.key)
    }

    /// Quick dip in opacity so the tap visibly registered.
    private func flash(_ mascot: Mascot) {
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.1
            mascot.imageView.animator().alphaValue = 0.35
        }, completionHandler: {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.2
                mascot.imageView.animator().alphaValue = 1
            }
        })
    }

    // MARK: - Walking animation

    /// Animates each mascot's horizontal position across the stage. Combined with
    /// the GIF's own frame animation (auto-played via NSImageView.animates = true),
    /// gives the impression of Clawd strolling left and right. Pattern adapted from
    /// avatsaev/touchbar_nyancat's NyanCatCanvas.
    private func startWalking() {
        let timer = Timer(timeInterval: 0.03, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            for mascot in self.mascots.values {
                mascot.x += mascot.speed * mascot.direction
                let maxX = self.stageWidth - mascot.size.width
                if mascot.x >= maxX {
                    mascot.x = maxX
                    mascot.direction = -1
                } else if mascot.x <= 0 {
                    mascot.x = 0
                    mascot.direction = 1
                }
                self.layout(mascot)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        walkTimer = timer
    }

    /// Sprite at fixed scale, standing on the ground (y = 0), centred on the
    /// mascot's walking box and kept on stage. The image view matches the GIF's
    /// aspect exactly, so there is no letterbox padding to compensate for.
    private func layout(_ mascot: Mascot) {
        let scale = mascot.size.height / clawdHeight   // 1, or subagentScale
        let pixels = mascot.animator.currentSpriteSize
        let width = pixels.width * pointsPerSpritePixel * scale
        let height = pixels.height * pointsPerSpritePixel * scale
        let centerX = mascot.x + mascot.size.width / 2
        let x = min(max(centerX - width / 2, 0), stageWidth - width)
        mascot.imageView.frame = NSRect(x: x, y: 0, width: width, height: height)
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
