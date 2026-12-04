import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var demoTimer: Timer?
    private var demoIndex = 0
    private var onboardingWindow: OnboardingWindow?
    private lazy var registry = MascotRegistry(stage: TouchBarController.shared)

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard HardwareDetection.touchBarPresent() else {
            FileHandle.standardError.write(Data(
                "clawd-touchbar: no Touch Bar detected on this Mac. Exiting cleanly.\n".utf8
            ))
            NSApp.terminate(nil)
            return
        }

        FileHandle.standardOutput.write(Data(
            "clawd-touchbar: Touch Bar detected. Installing modal stage + Control Strip anchor.\n".utf8
        ))

        TouchBarController.shared.install()

        FileHandle.standardOutput.write(Data(
            "clawd-touchbar: Touch Bar stage installed. One Clawd per live session and subagent.\n".utf8
        ))
        registry.start()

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

        // First-launch onboarding (U6). Gated on UserDefaults so it never appears again
        // after the user wires settings.json and a real hook event arrives.
        if OnboardingWindow.shouldShowOnLaunch() {
            let window = OnboardingWindow()
            window.showWindow(nil)
            window.window?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            onboardingWindow = window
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
        FileHandle.standardOutput.write(Data("clawd-touchbar: shutting down.\n".utf8))
    }

    private func startDemoCycle() {
        FileHandle.standardOutput.write(Data(
            "clawd-touchbar: CLAWD_DEMO_CYCLE set — cycling all 8 states every 2s.\n".utf8
        ))
        let timer = Timer(timeInterval: 2.0, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            self.demoIndex = (self.demoIndex + 1) % ClawdState.allCases.count
            let state = ClawdState.allCases[self.demoIndex]
            TouchBarController.shared.setAll(state: state)
            FileHandle.standardOutput.write(Data(
                "clawd-touchbar: demo -> \(state.rawValue)\n".utf8
            ))
        }
        RunLoop.main.add(timer, forMode: .common)
        demoTimer = timer
    }
}
