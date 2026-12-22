import AppKit

/// Install / Update / Remove Hooks, with a line saying where things stand.
/// Shared by the setup window and Settings › Hooks. Re-reads settings.json on
/// every `refresh()`, since the user may have edited it by hand.
final class HookSetupPanel: NSView {
    static let size = NSSize(width: 516, height: 82)

    /// What the panel shows for a given state of settings.json.
    struct Presentation: Equatable {
        enum Tone: Equatable { case neutral, good, warning, bad }
        var installTitle: String
        var installEnabled: Bool
        var removeEnabled: Bool
        var message: String
        var tone: Tone
    }

    let installButton: NSButton
    let removeButton: NSButton
    let statusLabel: NSTextField

    /// `isDefault` makes Install the window's default button (Return).
    init(isDefault: Bool = false) {
        installButton = NSButton(title: "Install Hooks", target: nil, action: nil)
        removeButton = NSButton(title: "Remove Hooks", target: nil, action: nil)
        statusLabel = NSTextField(wrappingLabelWithString: "")
        super.init(frame: NSRect(origin: .zero, size: Self.size))
        installButton.target = self
        installButton.action = #selector(installTapped)
        installButton.bezelStyle = .rounded
        if isDefault { installButton.keyEquivalent = "\r" }
        installButton.frame = NSRect(x: 0, y: 52, width: 150, height: 28)
        removeButton.target = self
        removeButton.action = #selector(removeTapped)
        removeButton.bezelStyle = .rounded
        removeButton.frame = NSRect(x: 152, y: 52, width: 140, height: 28)
        statusLabel.font = NSFont.systemFont(ofSize: 12)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.frame = NSRect(x: 4, y: 0, width: 512, height: 46)
        for view in [installButton, removeButton, statusLabel] as [NSView] { addSubview(view) }
        refresh()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var intrinsicContentSize: NSSize { Self.size }

    func refresh() {
        do {
            let settings = try HookInstaller.load()
            apply(Self.presentation(status: HookInstaller.status(of: settings),
                                    pluginEnabled: HookInstaller.pluginEnabled(in: settings)))
        } catch {
            apply(Presentation(installTitle: "Install Hooks", installEnabled: false, removeEnabled: false,
                               message: error.localizedDescription, tone: .bad))
        }
    }

    private func apply(_ p: Presentation) {
        installButton.title = p.installTitle
        installButton.isEnabled = p.installEnabled
        removeButton.isEnabled = p.removeEnabled
        show(p.message, tone: p.tone)
    }

    private func show(_ text: String, tone: Presentation.Tone) {
        statusLabel.stringValue = text
        statusLabel.textColor = switch tone {
        case .neutral: .secondaryLabelColor
        case .good: .systemGreen
        case .warning: .systemOrange
        case .bad: .systemRed
        }
    }

    // MARK: - Wording

    static func presentation(status: HookInstaller.Status, pluginEnabled: Bool) -> Presentation {
        let total = OnboardingWindow.handledEvents.count
        switch status {
        case .notInstalled where pluginEnabled:
            return Presentation(installTitle: "Install Hooks", installEnabled: true, removeEnabled: false,
                                message: "✓ The Clawd plugin for Claude Code is enabled and brings these hooks with it, so there's nothing to install here.",
                                tone: .good)
        case .partial where pluginEnabled, .installed where pluginEnabled:
            return Presentation(installTitle: status == .installed ? "Hooks Installed" : "Update Hooks",
                                installEnabled: status != .installed, removeEnabled: true,
                                message: duplicateWarning, tone: .warning)
        case .notInstalled:
            return Presentation(installTitle: "Install Hooks", installEnabled: true, removeEnabled: false,
                                message: "Adds Clawd to \(total) events in ~/.claude/settings.json. Your other hooks and settings stay as they are, and a backup is saved next to the file first.",
                                tone: .neutral)
        case .partial(let missing, let outdated):
            return Presentation(installTitle: "Update Hooks", installEnabled: true, removeEnabled: true,
                                message: partialStatusText(missing: missing, outdated: outdated), tone: .warning)
        case .installed:
            return Presentation(installTitle: "Hooks Installed", installEnabled: false, removeEnabled: true,
                                message: "✓ Clawd's hooks are installed on all \(total) events.", tone: .good)
        }
    }

    static let duplicateWarning = "The Clawd plugin for Claude Code is enabled and brings the same hooks, so every event reaches Clawd twice. Click Remove Hooks: the plugin is enough."

    static func partialStatusText(missing: [String], outdated: [String]) -> String {
        var parts: [String] = []
        func events(_ list: [String]) -> String {
            list.count == OnboardingWindow.handledEvents.count ? "all \(list.count) events" : list.joined(separator: ", ")
        }
        if !missing.isEmpty { parts.append("missing on \(events(missing))") }
        if !outdated.isEmpty { parts.append("outdated on \(events(outdated))") }
        return "Clawd's hooks are " + parts.joined(separator: "; ") + ". Update to fix them."
    }

    // MARK: - Actions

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
            refresh()
            var message = "✓ Installed. Send a message in any claude session to test it."
            if let backup { message += " Backup: \(backup.lastPathComponent)" }
            show(message, tone: .good)
        } catch {
            show(error.localizedDescription, tone: .bad)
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
            refresh()
            var message = "Removed. Clawd won't hear from Claude Code until you install them again."
            if let backup { message += " Backup: \(backup.lastPathComponent)" }
            show(message, tone: .neutral)
        } catch {
            show(error.localizedDescription, tone: .bad)
        }
    }
}
