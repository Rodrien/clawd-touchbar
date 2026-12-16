import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var demoTimer: Timer?
    private var demoIndex = 0
    private var onboardingWindow: OnboardingWindow?
    /// Every stage the registry's mascots appear on. Held here because the
    /// registry only keeps a weak reference to its stage.
    private let stages = MascotStageGroup([TouchBarController.shared, DesktopPetController.shared])
    private lazy var registry = MascotRegistry(stage: stages)
    private var statusMenu: StatusMenu?

    /// Touch Bar hardware present. `CLAWD_SIMULATE_NO_TOUCHBAR=1` pretends it
    /// isn't, to try the menu-bar-only path on a Touch Bar Mac.
    private let hasTouchBar = HardwareDetection.touchBarPresent()
        && ProcessInfo.processInfo.environment["CLAWD_SIMULATE_NO_TOUCHBAR"] == nil

    /// The user's choice, except that Macs without a Touch Bar are always
    /// menu-bar-only.
    private var effectiveDisplayMode: DisplayMode {
        hasTouchBar ? Preferences.preferredDisplayMode : .menuBarOnly
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        log(hasTouchBar
            ? "Touch Bar detected. One Clawd per live session and subagent."
            : "no Touch Bar on this Mac: running menu-bar-only.")

        // Start the registry before the stage exists: in menu-bar-only mode it
        // still tracks every session for the menu, and the stage catches up via
        // syncStage() whenever it is installed.
        registry.start()
        applyDisplayMode()
        applyDesktopPet()

        // Wire the hook listener through the mascot registry, which routes each
        // event to the state machine of its own session or subagent (U5 timing
        // rules apply per mascot).
        HookListener.shared.onEvent = { [weak self] event, context in
            let who = context.agentId.map { "\(context.sessionId.prefix(8))/\($0.prefix(8))" }
                ?? String(context.sessionId.prefix(8))
            FileHandle.standardOutput.write(Data("clawd-touchbar: hook -> \(event.name) [\(who)]\n".utf8))
            self?.registry.handle(event: event, context: context)
        }
        HookListener.shared.start()

        // Tap a Clawd to jump to its session's terminal; tap empty stage to
        // jump to whichever session is waiting on you.
        TouchBarController.shared.onTap = { [weak self] mascotId in
            guard let self else { return }
            guard let cwd = self.registry.focusTarget(tappedMascot: mascotId) else {
                FileHandle.standardOutput.write(Data("clawd-touchbar: tap -> no session to focus\n".utf8))
                return
            }
            self.focusSession(cwd: cwd)
        }

        // Clicking a Clawd on the desktop does exactly what tapping one on the
        // Touch Bar does.
        DesktopPetController.shared.onTap = TouchBarController.shared.onTap

        let menu = StatusMenu(hooks: .init(
            sessions: { [weak self] in self?.registry.sessions ?? [] },
            focus: { [weak self] cwd in self?.focusSession(cwd: cwd) },
            showSetup: { [weak self] in self?.showOnboarding() },
            isDemoRunning: { [weak self] in self?.demoTimer != nil },
            setDemoRunning: { [weak self] on in on ? self?.startDemoCycle() : self?.stopDemoCycle() },
            hasTouchBar: hasTouchBar,
            displayMode: { [weak self] in self?.effectiveDisplayMode ?? .menuBarOnly },
            setDisplayMode: { [weak self] mode in self?.setDisplayMode(mode) },
            desktopPet: { Preferences.desktopPetPlacement },
            setDesktopPet: { [weak self] placement in self?.setDesktopPet(placement) },
            desktopPetSize: { Preferences.desktopPetSize },
            setDesktopPetSize: { [weak self] size in self?.setDesktopPetSize(size) }
        ))
        statusMenu = menu
        registry.onChange = { [weak self, weak menu] in
            guard let self else { return }
            menu?.refresh(attentionCount: self.registry.attentionCount)
        }

        // First-launch onboarding (U6). Gated on UserDefaults so it never appears again
        // after the user wires settings.json and a real hook event arrives.
        if OnboardingWindow.shouldShowOnLaunch() {
            showOnboarding()
            FileHandle.standardOutput.write(Data(
                "clawd-touchbar: first launch — onboarding window shown.\n".utf8
            ))
        }

        // Demo cycle for visual verification + README GIF recording (U7).
        // Set CLAWD_DEMO_CYCLE=1 to cycle through all 8 states every 2 seconds.
        if ProcessInfo.processInfo.environment["CLAWD_DEMO_CYCLE"] != nil {
            startDemoCycle()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        demoTimer?.invalidate()
        demoTimer = nil
        HookListener.shared.stop()
        registry.stop()
        TouchBarController.shared.cleanup()
        DesktopPetController.shared.uninstall()
        FileHandle.standardOutput.write(Data("clawd-touchbar: shutting down.\n".utf8))
    }

    private func setDisplayMode(_ mode: DisplayMode) {
        guard hasTouchBar, mode != effectiveDisplayMode else { return }
        Preferences.preferredDisplayMode = mode
        applyDisplayMode()
    }

    /// Installs or tears down the Touch Bar stage to match the display mode.
    /// Safe to call repeatedly.
    private func applyDisplayMode() {
        let stage = TouchBarController.shared
        switch effectiveDisplayMode {
        case .touchBar:
            guard !stage.isInstalled else { return }
            stage.install()
            registry.syncStage()
            log("display: Touch Bar stage installed")
        case .menuBarOnly:
            if !DesktopPetController.shared.isInstalled {
                stopDemoCycle()   // nothing left for it to drive
            }
            guard stage.isInstalled else { return }
            stage.uninstall()
            log("display: menu bar only, Touch Bar handed back")
        }
    }

    private func setDesktopPet(_ placement: DesktopPetPlacement) {
        guard placement != Preferences.desktopPetPlacement else { return }
        Preferences.desktopPetPlacement = placement
        applyDesktopPet()
    }

    private func setDesktopPetSize(_ size: DesktopPetSize) {
        guard size != Preferences.desktopPetSize else { return }
        Preferences.desktopPetSize = size
        applyDesktopPet()
    }

    /// Shows, moves or removes the desktop pet window to match the setting.
    /// Independent of the display mode. Safe to call repeatedly.
    private func applyDesktopPet() {
        let pet = DesktopPetController.shared
        let placement = Preferences.desktopPetPlacement
        guard placement != .off else {
            guard pet.isInstalled else { return }
            pet.uninstall()
            if effectiveDisplayMode != .touchBar { stopDemoCycle() }
            return
        }
        if pet.install(placement: placement, size: Preferences.desktopPetSize) {
            registry.syncStage()
        }
    }

    private func log(_ message: String) {
        FileHandle.standardOutput.write(Data("clawd-touchbar: \(message)\n".utf8))
    }

    /// Bring the terminal hosting the session in `cwd` to the front.
    private func focusSession(cwd: String) {
        // libproc scans every process; keep it off the main thread.
        DispatchQueue.global(qos: .userInitiated).async {
            let app = SessionFocuser.hostingApp(forSessionIn: cwd)
            DispatchQueue.main.async {
                let name = app.map { $0.localizedName ?? "?" } ?? "nothing (no terminal app found)"
                FileHandle.standardOutput.write(Data("clawd-touchbar: focus \(name) for \(cwd)\n".utf8))
                if let app { SessionFocuser.activate(app) }
            }
        }
    }

    /// Setup window with the hooks snippet. Shown on first launch, and on demand
    /// from the menu bar.
    private func showOnboarding() {
        let window = onboardingWindow ?? OnboardingWindow()
        onboardingWindow = window
        window.showWindow(nil)
        window.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func stopDemoCycle() {
        guard demoTimer != nil else { return }
        demoTimer?.invalidate()
        demoTimer = nil
        registry.syncStage()
        FileHandle.standardOutput.write(Data("clawd-touchbar: demo cycle stopped.\n".utf8))
    }

    private func startDemoCycle() {
        guard demoTimer == nil,
              effectiveDisplayMode == .touchBar || DesktopPetController.shared.isInstalled else { return }
        FileHandle.standardOutput.write(Data(
            "clawd-touchbar: CLAWD_DEMO_CYCLE set — cycling all 8 states every 2s.\n".utf8
        ))
        let timer = Timer(timeInterval: 2.0, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            self.demoIndex = (self.demoIndex + 1) % ClawdState.allCases.count
            let state = ClawdState.allCases[self.demoIndex]
            TouchBarController.shared.setAll(state: state)
            DesktopPetController.shared.setAll(state: state)
            FileHandle.standardOutput.write(Data(
                "clawd-touchbar: demo -> \(state.rawValue)\n".utf8
            ))
        }
        RunLoop.main.add(timer, forMode: .common)
        demoTimer = timer
    }
}
