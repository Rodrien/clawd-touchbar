import AppKit

/// Shows a Claude Code session's own terminal pane in Orca.
///
/// Orca exports `ORCA_TERMINAL_HANDLE` (e.g. `term_…`) and `ORCA_PANE_KEY`
/// (`<tabId>:<leafId>`) into every terminal it spawns, so they're in the
/// `claude` process's environment. `orca terminal switch --terminal <handle>`
/// selects that worktree, tab and pane; it doesn't raise the window, so the
/// caller still activates Orca. If the handle has gone stale (Orca re-issued
/// handles, e.g. after a restart), the pane is looked up by key in
/// `orca terminal list`.
enum OrcaFocuser {

    static let bundleIdentifier = "com.stablyai.orca"
    static let handleKey = "ORCA_TERMINAL_HANDLE"
    static let paneKey = "ORCA_PANE_KEY"
    /// The CLI talks to a local runtime and answers in ~0.2 s; don't let a
    /// wedged one hold up the tap.
    static let timeout: TimeInterval = 3

    /// Selects the session's pane in Orca. Returns false, without side effects
    /// worth undoing, when the session isn't an Orca terminal or the CLI is
    /// missing or fails; the caller then just raises the app.
    static func reveal(environment env: [String: String], app: NSRunningApplication?) -> Bool {
        guard let handle = env[handleKey], !handle.isEmpty else { return false }
        // The variables are inherited by anything started from an Orca
        // terminal (e.g. a tmux server); only trust them if Orca is the host.
        if let id = app?.bundleIdentifier, id != Self.bundleIdentifier { return false }
        guard let cli = cliPath(environment: env, appBundle: app?.bundleURL) else { return false }
        let cliEnv = childEnvironment(env)

        func orca(_ args: [String]) -> Data? {
            guard let result = SessionFocuser.run(cli, args + ["--json"], environment: cliEnv, timeout: timeout),
                  result.status == 0, isSuccess(result.output) else { return nil }
            return result.output
        }

        if orca(["terminal", "switch", "--terminal", handle]) != nil { return true }
        guard let pane = env[paneKey],
              let list = orca(["terminal", "list"]),
              let fresh = Self.handle(forPaneKey: pane, inTerminalList: list), fresh != handle else { return false }
        return orca(["terminal", "switch", "--terminal", fresh]) != nil
    }

    // MARK: - Pure helpers (tested)

    /// Where the `orca` CLI might be, best first: the bin dir the session's
    /// own Orca advertises, the usual symlinks (not on a launchd app's PATH),
    /// then inside the hosting app or a standard install.
    static func cliCandidates(environment env: [String: String], appBundle: URL?, home: String = NSHomeDirectory()) -> [String] {
        var paths: [String] = []
        if let dir = env["ORCA_CLI_BIN_DIR"], dir.hasPrefix("/") {
            paths.append((dir as NSString).appendingPathComponent("orca"))
        }
        paths += ["/usr/local/bin/orca", "/opt/homebrew/bin/orca"]
        if let bundle = appBundle {
            paths.append(bundle.appendingPathComponent("Contents/Resources/bin/orca").path)
        }
        paths += ["/Applications/Orca.app/Contents/Resources/bin/orca",
                  (home as NSString).appendingPathComponent("Applications/Orca.app/Contents/Resources/bin/orca")]
        var seen = Set<String>()
        return paths.filter { seen.insert($0).inserted }
    }

    static func cliPath(environment env: [String: String], appBundle: URL?) -> String? {
        cliCandidates(environment: env, appBundle: appBundle)
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// launchd's minimal environment, plus the session's Orca profile so a
    /// non-default Orca install talks to the right runtime. Anything that would
    /// point the CLI at a remote server is deliberately left out.
    static func childEnvironment(_ sessionEnv: [String: String]) -> [String: String] {
        var env = SessionFocuser.baseEnvironment
        if let data = sessionEnv["ORCA_USER_DATA_PATH"] { env["ORCA_USER_DATA_PATH"] = data }
        return env
    }

    /// Orca's `--json` replies are `{"ok": true, "result": …}` or
    /// `{"ok": false, "error": {"code": …}}`.
    static func isSuccess(_ output: Data) -> Bool {
        guard let object = try? JSONSerialization.jsonObject(with: output) as? [String: Any] else { return false }
        return object["ok"] as? Bool == true
    }

    /// The handle of the terminal in `orca terminal list --json` output whose
    /// tab and pane make up `paneKey` (`<tabId>:<leafId>`).
    static func handle(forPaneKey paneKey: String, inTerminalList output: Data) -> String? {
        let parts = paneKey.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2,
              let object = try? JSONSerialization.jsonObject(with: output) as? [String: Any],
              let result = object["result"] as? [String: Any],
              let terminals = result["terminals"] as? [[String: Any]] else { return nil }
        return terminals.first {
            $0["tabId"] as? String == parts[0] && $0["leafId"] as? String == parts[1]
        }?["handle"] as? String
    }
}
