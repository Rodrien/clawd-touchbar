import AppKit
import Foundation

/// First-launch onboarding window. Offers to install the hooks into
/// ~/.claude/settings.json in one click (via HookInstaller), and still shows the
/// snippet for anyone who'd rather paste it by hand, with a "Copy" button. Passively listens for the
/// first real hook event to confirm the wiring works, then sets
/// UserDefaults.onboardingComplete = true and dismisses.
///
/// Plan reference: U6. Per U0.1 finding 1 (hooks hot-reload), the copy does NOT
/// instruct the user to restart Claude Code — "save and send another message" is
/// the verification step.
final class OnboardingWindow: NSWindowController {

    /// UserDefaults key for "user has completed onboarding". Once true, the window
    /// never shows again. Reset by deleting ~/Library/Preferences/<bundleid>.plist.
    static let userDefaultsKey = "onboardingComplete"

    enum SnippetVariant: String {
        /// Complete top-level `{"hooks": {...}}` for users with no existing hooks.
        case freshFile
        /// Just the `"hooks": {...}` mapping — user merges into existing settings.json.
        case mergeIntoExisting
    }

    private var statusLabel: NSTextField!
    private var installButton: NSButton!
    private var removeButton: NSButton!
    private var installStatusLabel: NSTextField!
    private var snippetView: NSTextView!
    private var instructionLabel: NSTextField!
    private var variantSegment: NSSegmentedControl!
    private var copyButton: NSButton!
    private var dismissButton: NSButton!
    private var observer: NSObjectProtocol?

    /// Decide whether to show onboarding on launch. Reads UserDefaults and the
    /// presence of ~/.claude/settings.json (to default variant choice).
    static func shouldShowOnLaunch() -> Bool {
        return !UserDefaults.standard.bool(forKey: userDefaultsKey)
    }

    /// Best-effort detect whether the user already has a `hooks` key. If yes,
    /// default to merge variant. If file missing/unparseable, default to fresh.
    static func detectDefaultVariant() -> SnippetVariant {
        let path = (NSHomeDirectory() as NSString)
            .appendingPathComponent(".claude/settings.json")
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else {
            return .freshFile
        }
        guard
            let json = try? JSONSerialization.jsonObject(with: data),
            let dict = json as? [String: Any],
            dict["hooks"] != nil
        else {
            return .freshFile
        }
        return .mergeIntoExisting
    }

    convenience init() {
        let frame = NSRect(x: 0, y: 0, width: 560, height: 640)
        let style: NSWindow.StyleMask = [.titled, .closable]
        let window = NSWindow(contentRect: frame, styleMask: style, backing: .buffered, defer: false)
        window.title = "clawd-touchbar — one more step"
        window.isReleasedWhenClosed = false
        window.center()
        self.init(window: window)
        buildUI()
        startObserving()
        refreshSnippet()
        refreshInstallState()
    }

    /// Re-reads settings.json each time the window comes up, since the user
    /// may have edited it by hand since.
    override func showWindow(_ sender: Any?) {
        refreshInstallState()
        super.showWindow(sender)
    }

    deinit {
        if let observer = observer {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    // MARK: - UI construction

    private func buildUI() {
        guard let content = window?.contentView else { return }

        let heading = NSTextField(labelWithString: "Connect to Claude Code")
        heading.font = NSFont.systemFont(ofSize: 20, weight: .semibold)
        heading.frame = NSRect(x: 24, y: 592, width: 512, height: 28)
        content.addSubview(heading)

        let body = NSTextField(wrappingLabelWithString:
            "Clawd listens to Claude Code through hooks in ~/.claude/settings.json. Install them below, then send a message in any claude session. Clawd will react, and this window will confirm the connection.")
        body.font = NSFont.systemFont(ofSize: 13)
        body.textColor = .secondaryLabelColor
        body.frame = NSRect(x: 24, y: 534, width: 512, height: 50)
        content.addSubview(body)

        installButton = NSButton(title: "Install Hooks", target: self, action: #selector(installTapped))
        installButton.bezelStyle = .rounded
        installButton.keyEquivalent = "\r"
        installButton.frame = NSRect(x: 20, y: 498, width: 150, height: 28)
        content.addSubview(installButton)

        removeButton = NSButton(title: "Remove Hooks", target: self, action: #selector(removeTapped))
        removeButton.bezelStyle = .rounded
        removeButton.frame = NSRect(x: 172, y: 498, width: 140, height: 28)
        content.addSubview(removeButton)

        installStatusLabel = NSTextField(wrappingLabelWithString: "")
        installStatusLabel.font = NSFont.systemFont(ofSize: 12)
        installStatusLabel.textColor = .secondaryLabelColor
        installStatusLabel.frame = NSRect(x: 24, y: 446, width: 512, height: 46)
        content.addSubview(installStatusLabel)

        let manual = NSTextField(labelWithString: "Or set it up by hand:")
        manual.font = NSFont.systemFont(ofSize: 13, weight: .medium)
        manual.frame = NSRect(x: 24, y: 418, width: 512, height: 18)
        content.addSubview(manual)

        variantSegment = NSSegmentedControl(labels: ["Fresh file", "Add to existing"],
                                            trackingMode: .selectOne,
                                            target: self,
                                            action: #selector(variantChanged))
        let defaultVariant = OnboardingWindow.detectDefaultVariant()
        variantSegment.selectedSegment = (defaultVariant == .freshFile) ? 0 : 1
        variantSegment.frame = NSRect(x: 24, y: 384, width: 280, height: 26)
        content.addSubview(variantSegment)

        instructionLabel = NSTextField(wrappingLabelWithString: "")
        instructionLabel.font = NSFont.systemFont(ofSize: 12)
        instructionLabel.textColor = .secondaryLabelColor
        // Four lines: the merge instructions list all 14 hook events.
        instructionLabel.frame = NSRect(x: 24, y: 312, width: 512, height: 64)
        content.addSubview(instructionLabel)

        let scroll = NSScrollView(frame: NSRect(x: 24, y: 108, width: 512, height: 196))
        scroll.borderType = .lineBorder
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = false

        snippetView = NSTextView(frame: scroll.bounds)
        snippetView.isEditable = false
        snippetView.isRichText = false
        snippetView.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        snippetView.textContainerInset = NSSize(width: 8, height: 8)
        // Semantic colours so the snippet stays readable in Dark Mode (a fixed
        // light background left white text on near-white).
        snippetView.backgroundColor = .textBackgroundColor
        snippetView.textColor = .textColor
        snippetView.drawsBackground = true
        scroll.documentView = snippetView
        content.addSubview(scroll)

        copyButton = NSButton(title: "Copy snippet", target: self, action: #selector(copyTapped))
        copyButton.bezelStyle = .rounded
        copyButton.frame = NSRect(x: 24, y: 68, width: 140, height: 28)
        content.addSubview(copyButton)

        statusLabel = NSTextField(labelWithString: "Waiting for first hook event from Claude Code…")
        statusLabel.font = NSFont.systemFont(ofSize: 13)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.frame = NSRect(x: 24, y: 32, width: 400, height: 20)
        content.addSubview(statusLabel)

        dismissButton = NSButton(title: "Dismiss", target: self, action: #selector(dismissTapped))
        dismissButton.bezelStyle = .rounded
        dismissButton.frame = NSRect(x: 446, y: 28, width: 90, height: 28)
        dismissButton.isHidden = true
        content.addSubview(dismissButton)
    }

    // MARK: - Snippet generation

    private var currentVariant: SnippetVariant {
        variantSegment.selectedSegment == 0 ? .freshFile : .mergeIntoExisting
    }

    private func refreshSnippet() {
        snippetView.string = OnboardingWindow.snippetForClipboard(variant: currentVariant)
        snippetView.textColor = .textColor
        instructionLabel.stringValue = OnboardingWindow.instructionText(variant: currentVariant)
    }

    /// The hook event types we handle. Public so tests and instruction text
    /// can reference them without drift. SessionEnd / SubagentStart /
    /// SubagentStop drive per-session and per-subagent mascots; the failure,
    /// permission and compaction events sharpen the error / asking / working cues.
    static let handledEvents = ["SessionStart", "UserPromptSubmit", "PreToolUse",
                                "PostToolUse", "Notification", "Stop",
                                "SessionEnd", "SubagentStart", "SubagentStop",
                                "PostToolUseFailure", "StopFailure", "PermissionRequest",
                                "PreCompact", "PostCompact"]

    /// The command every handled event runs. HookInstaller compares installed
    /// hooks against it to spot outdated ones.
    static let hookCommand = "curl -s -o /dev/null --connect-timeout 1 --max-time 2 -X POST -H 'Content-Type: application/json' --data-binary @- http://127.0.0.1:53777/event || true"

    /// One matcher group (match everything) running `hookCommand`.
    static var matcherEntry: [String: Any] {
        ["matcher": "", "hooks": [["type": "command", "command": hookCommand]]]
    }

    /// Human-readable instruction shown above the snippet. Tells the user what
    /// to do with what's in the box.
    static func instructionText(variant: SnippetVariant) -> String {
        switch variant {
        case .freshFile:
            return "Save the block below as ~/.claude/settings.json. If the file already exists, switch to “Add to existing” to avoid overwriting your config."
        case .mergeIntoExisting:
            return "Merge this entry into each of these \(handledEvents.count) events under \"hooks\" in settings.json, adding any that are missing: \(handledEvents.joined(separator: ", "))."
        }
    }

    /// The hooks-config JSON the user pastes — pure JSON, no comments, parseable
    /// by `JSONSerialization`. Public + static so tests can validate it without
    /// instantiating the window.
    ///
    /// Fresh variant: full `{"hooks": {...}}` with every handled event type pre-wired.
    /// Merge variant: just the single matcher-group entry — user adds it to each
    /// event's array. Smaller and safer (can't accidentally clobber existing hooks).
    ///
    /// Uses `--data-binary @-` so multi-KB Stop payloads with quotes/newlines
    /// pass through verbatim.
    static func snippetForClipboard(variant: SnippetVariant) -> String {
        let payload: Any
        switch variant {
        case .freshFile:
            var hooks: [String: Any] = [:]
            for event in handledEvents {
                hooks[event] = [matcherEntry]
            }
            payload = ["hooks": hooks]
        case .mergeIntoExisting:
            payload = matcherEntry
        }

        let pretty = (try? JSONSerialization.data(
            withJSONObject: payload,
            options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        )).flatMap { String(data: $0, encoding: .utf8) } ?? ""
        return pretty
    }

    // MARK: - One-click install

    private func refreshInstallState() {
        let total = OnboardingWindow.handledEvents.count
        let status: HookInstaller.Status
        let pluginEnabled: Bool
        do {
            let settings = try HookInstaller.load()
            status = HookInstaller.status(of: settings)
            pluginEnabled = HookInstaller.pluginEnabled(in: settings)
        } catch {
            showInstallMessage(error.localizedDescription, color: .systemRed)
            installButton.isEnabled = false
            removeButton.isEnabled = false
            return
        }
        switch status {
        case .notInstalled where pluginEnabled:
            installButton.title = "Install Hooks"
            installButton.isEnabled = true
            removeButton.isEnabled = false
            showInstallMessage("✓ The Clawd plugin for Claude Code is enabled and brings these hooks with it, so there's nothing to install here.", color: .systemGreen)
        case .partial where pluginEnabled, .installed where pluginEnabled:
            installButton.title = status == .installed ? "Hooks Installed" : "Update Hooks"
            installButton.isEnabled = status != .installed
            removeButton.isEnabled = true
            showInstallMessage(OnboardingWindow.duplicateWarning, color: .systemOrange)
        case .notInstalled:
            installButton.title = "Install Hooks"
            installButton.isEnabled = true
            removeButton.isEnabled = false
            showInstallMessage("Adds Clawd to \(total) events in ~/.claude/settings.json. Your other hooks and settings stay as they are, and a backup is saved next to the file first.")
        case .partial(let missing, let outdated):
            installButton.title = "Update Hooks"
            installButton.isEnabled = true
            removeButton.isEnabled = true
            showInstallMessage(OnboardingWindow.partialStatusText(missing: missing, outdated: outdated), color: .systemOrange)
        case .installed:
            installButton.title = "Hooks Installed"
            installButton.isEnabled = false
            removeButton.isEnabled = true
            showInstallMessage("✓ Clawd's hooks are installed on all \(total) events.", color: .systemGreen)
        }
    }

    static let duplicateWarning = "The Clawd plugin for Claude Code is enabled and brings the same hooks, so every event reaches Clawd twice. Click Remove Hooks: the plugin is enough."

    static func partialStatusText(missing: [String], outdated: [String]) -> String {
        var parts: [String] = []
        func events(_ list: [String]) -> String {
            list.count == handledEvents.count ? "all \(list.count) events" : list.joined(separator: ", ")
        }
        if !missing.isEmpty { parts.append("missing on \(events(missing))") }
        if !outdated.isEmpty { parts.append("outdated on \(events(outdated))") }
        return "Clawd's hooks are " + parts.joined(separator: "; ") + ". Update to fix them."
    }

    private func showInstallMessage(_ text: String, color: NSColor = .secondaryLabelColor) {
        installStatusLabel.stringValue = text
        installStatusLabel.textColor = color
    }

    @objc private func installTapped() {
        if (try? HookInstaller.load()).map(HookInstaller.pluginEnabled(in:)) == true {
            let alert = NSAlert()
            alert.messageText = "The Clawd plugin is already enabled"
            alert.informativeText = "The plugin \(HookInstaller.pluginId) brings the same hooks. Installing them in settings.json as well sends every event twice. Clawd skips the copies, but you only need one of the two."
            alert.addButton(withTitle: "Cancel")
            alert.addButton(withTitle: "Install Anyway")
            guard alert.runModal() == .alertSecondButtonReturn else { return }
        }
        do {
            let backup = try HookInstaller.install()
            refreshInstallState()
            var message = "✓ Installed. Send a message in any claude session to test it."
            if let backup { message += " Backup: \(backup.lastPathComponent)" }
            showInstallMessage(message, color: .systemGreen)
        } catch {
            showInstallMessage(error.localizedDescription, color: .systemRed)
        }
    }

    @objc private func removeTapped() {
        let alert = NSAlert()
        alert.messageText = "Remove Clawd's hooks?"
        alert.informativeText = "Clawd's entries come out of ~/.claude/settings.json and it stops reacting to Claude Code. Your other hooks stay. A backup is saved first."
        alert.addButton(withTitle: "Remove")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do {
            let backup = try HookInstaller.uninstall()
            refreshInstallState()
            var message = "Removed. Clawd won't hear from Claude Code until you install them again."
            if let backup { message += " Backup: \(backup.lastPathComponent)" }
            showInstallMessage(message)
        } catch {
            showInstallMessage(error.localizedDescription, color: .systemRed)
        }
    }

    // MARK: - Actions

    @objc private func variantChanged() {
        refreshSnippet()
    }

    @objc private func copyTapped() {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(snippetView.string, forType: .string)
        copyButton.title = "✓ Copied"
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            self?.copyButton.title = "Copy snippet"
        }
    }

    @objc private func dismissTapped() {
        window?.close()
    }

    // MARK: - Hook observation

    private func startObserving() {
        observer = NotificationCenter.default.addObserver(
            forName: HookListener.hookReceivedNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.markConnected()
        }
    }

    /// Also runs when the window is reopened from the menu bar after setup is
    /// done, so the label reflects that hooks are still arriving.
    private func markConnected() {
        if !UserDefaults.standard.bool(forKey: OnboardingWindow.userDefaultsKey) {
            UserDefaults.standard.set(true, forKey: OnboardingWindow.userDefaultsKey)
        }
        statusLabel.stringValue = "✓ Connected! Clawd is now reacting to Claude Code."
        statusLabel.textColor = .systemGreen
        dismissButton.isHidden = false
    }
}
