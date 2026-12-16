import Foundation

/// Merges Clawd's hook entries into Claude Code's settings.json, and takes them
/// back out, without touching anyone else's hooks.
///
/// A hook counts as Clawd's when its command posts to the listener's
/// `:53777/event` endpoint, so entries pasted by hand from older snippets are
/// recognised (and refreshed to the current command) too.
///
/// The transforms are pure functions over the decoded JSON so they can be
/// tested without a file; `install(at:)` / `uninstall(at:)` wrap them with a
/// backup and an atomic write.
enum HookInstaller {

    enum Status: Equatable {
        /// No Clawd hook on any event.
        case notInstalled
        /// Some handled events lack a Clawd hook, or carry an outdated command.
        case partial(missing: [String], outdated: [String])
        /// Every handled event has exactly the current Clawd hook.
        case installed
    }

    enum InstallError: LocalizedError {
        case unreadable(String)
        case notAnObject
        case hooksNotAnObject

        var errorDescription: String? {
            switch self {
            case .unreadable(let reason):
                return "settings.json isn't valid JSON, so Clawd left it alone (\(reason)). Fix it or use the snippet below."
            case .notAnObject:
                return "settings.json doesn't contain a JSON object, so Clawd left it alone."
            case .hooksNotAnObject:
                return "\"hooks\" in settings.json isn't an object, so Clawd left it alone."
            }
        }
    }

    /// Identifies Clawd's hook regardless of the exact curl flags around it.
    static let commandMarker = ":53777/event"

    static var defaultSettingsURL: URL {
        URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".claude/settings.json")
    }

    /// The Claude Code plugin that ships the same hooks (`plugins/clawd`).
    /// Claude Code runs a plugin's hooks separately from identical ones in
    /// settings.json, so having both sends every event twice.
    static let pluginId = "clawd@clawd-touchbar"

    /// Whether settings.json enables the Clawd plugin.
    static func pluginEnabled(in settings: [String: Any]) -> Bool {
        (settings["enabledPlugins"] as? [String: Any])?[pluginId] as? Bool == true
    }

    // MARK: - Pure transforms

    static func status(of settings: [String: Any]) -> Status {
        let hooks = settings["hooks"] as? [String: Any] ?? [:]
        var missing: [String] = []
        var outdated: [String] = []
        var found = false
        for event in OnboardingWindow.handledEvents {
            let commands = clawdCommands(in: hooks[event])
            if commands.isEmpty {
                missing.append(event)
            } else {
                found = true
                if commands != [OnboardingWindow.hookCommand] { outdated.append(event) }
            }
        }
        if !found { return .notInstalled }
        if missing.isEmpty && outdated.isEmpty { return .installed }
        return .partial(missing: missing, outdated: outdated)
    }

    /// `settings` with exactly one current Clawd hook on every handled event.
    /// Other hooks, matcher groups, events and top-level keys are kept as-is.
    static func installing(into settings: [String: Any]) throws -> [String: Any] {
        var result = settings
        guard settings["hooks"] == nil || settings["hooks"] is [String: Any] else {
            throw InstallError.hooksNotAnObject
        }
        var hooks = settings["hooks"] as? [String: Any] ?? [:]
        for event in OnboardingWindow.handledEvents {
            let groups = removingClawdHooks(from: hooks[event] as? [[String: Any]] ?? [])
            hooks[event] = groups + [OnboardingWindow.matcherEntry]
        }
        result["hooks"] = hooks
        return result
    }

    /// `settings` with every Clawd hook removed. Matcher groups and events
    /// left empty by the removal are dropped; ones that were already empty stay.
    static func uninstalling(from settings: [String: Any]) -> [String: Any] {
        guard var hooks = settings["hooks"] as? [String: Any] else { return settings }
        for (event, value) in hooks {
            guard let groups = value as? [[String: Any]], !clawdCommands(in: groups).isEmpty else { continue }
            let kept = removingClawdHooks(from: groups)
            hooks[event] = kept.isEmpty ? nil : kept
        }
        var result = settings
        result["hooks"] = hooks.isEmpty ? nil : hooks
        return result
    }

    private static func isClawdHook(_ hook: [String: Any]) -> Bool {
        (hook["command"] as? String)?.contains(commandMarker) == true
    }

    private static func clawdCommands(in value: Any?) -> [String] {
        let groups = value as? [[String: Any]] ?? []
        return groups.flatMap { ($0["hooks"] as? [[String: Any]]) ?? [] }
            .filter(isClawdHook)
            .compactMap { $0["command"] as? String }
    }

    private static func removingClawdHooks(from groups: [[String: Any]]) -> [[String: Any]] {
        groups.compactMap { group in
            guard let inner = group["hooks"] as? [[String: Any]], inner.contains(where: isClawdHook) else {
                return group
            }
            let kept = inner.filter { !isClawdHook($0) }
            if kept.isEmpty { return nil }
            var copy = group
            copy["hooks"] = kept
            return copy
        }
    }

    // MARK: - File operations

    /// Reads the settings file. A missing (or empty) file is an empty object;
    /// anything unparseable throws so we never overwrite a file we can't read.
    static func load(_ url: URL = defaultSettingsURL) throws -> [String: Any] {
        guard let data = try? Data(contentsOf: url), !data.isEmpty else { return [:] }
        let json: Any
        do {
            json = try JSONSerialization.jsonObject(with: data)
        } catch {
            throw InstallError.unreadable(error.localizedDescription)
        }
        guard let dict = json as? [String: Any] else { throw InstallError.notAnObject }
        return dict
    }

    static func currentStatus(_ url: URL = defaultSettingsURL) -> Status? {
        (try? load(url)).map(status(of:))
    }

    /// Installs and returns the backup's URL (nil when there was no file yet).
    @discardableResult
    static func install(at url: URL = defaultSettingsURL, now: Date = Date()) throws -> URL? {
        try rewrite(url, now: now) { try installing(into: $0) }
    }

    @discardableResult
    static func uninstall(at url: URL = defaultSettingsURL, now: Date = Date()) throws -> URL? {
        try rewrite(url, now: now) { uninstalling(from: $0) }
    }

    /// Backs the file up next to itself, then writes the transformed JSON
    /// atomically. Follows a symlinked settings.json (dotfiles repos) to its
    /// target instead of replacing the link, and keeps the file's permissions,
    /// since an atomic write would otherwise reset a 0600 file to 0644.
    private static func rewrite(_ url: URL, now: Date,
                                _ transform: ([String: Any]) throws -> [String: Any]) throws -> URL? {
        let target = url.resolvingSymlinksInPath()
        let fm = FileManager.default
        let updated = try transform(try load(target))

        var backup: URL?
        var permissions: Any?
        if fm.fileExists(atPath: target.path) {
            permissions = try? fm.attributesOfItem(atPath: target.path)[.posixPermissions]
            // Never overwrite an earlier backup (Remove then Install within a
            // second would otherwise lose the original).
            let base = "\(target.lastPathComponent).clawd-backup-\(backupStamp(now))"
            let dir = target.deletingLastPathComponent()
            var copy = dir.appendingPathComponent(base)
            var n = 2
            while fm.fileExists(atPath: copy.path) {
                copy = dir.appendingPathComponent("\(base)-\(n)")
                n += 1
            }
            try fm.copyItem(at: target, to: copy)
            backup = copy
        } else {
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        }

        var data = try JSONSerialization.data(
            withJSONObject: updated,
            options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        data.append(0x0A)
        try data.write(to: target, options: .atomic)
        if let permissions {
            try? fm.setAttributes([.posixPermissions: permissions], ofItemAtPath: target.path)
        }
        return backup
    }

    private static func backupStamp(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        return f.string(from: date)
    }
}
