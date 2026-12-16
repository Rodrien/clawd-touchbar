import AppKit
import Darwin

/// Brings the terminal hosting a Claude Code session to the front, as precisely
/// as the hosting app allows. Hook payloads carry `session_id` and `cwd` but no
/// pid, so the session is first traced to its `claude` process:
///
/// 1. Claude Code keeps `~/.claude/sessions/<pid>.json` naming each live
///    process's session id, which pins the exact process even when several
///    sessions share a directory.
/// 2. Failing that, `claude` processes whose cwd matches.
///
/// The process's parent chain leads to the GUI app hosting it, which is always
/// activated. On top of that, one strategy per app narrows it down to the pane:
///
/// - Orca: the `orca` CLI shows the terminal named by the process's
///   `ORCA_TERMINAL_HANDLE` environment variable (see `OrcaFocuser`).
/// - Terminal and iTerm2: AppleScript selects the tab whose tty is the
///   process's (see `TerminalTabFocuser`). Needs Automation permission.
/// - Anything else: the app is raised, nothing more.
///
/// No Accessibility permission is needed. Sessions inside tmux/screen have a
/// daemon, not a GUI app, as an ancestor and can't be resolved.
enum SessionFocuser {

    /// What to focus: a session and its latest working directory.
    struct Target: Equatable {
        let sessionId: String
        let cwd: String
    }

    /// The `claude` process behind a session and the app hosting it.
    struct Host {
        let pid: pid_t
        let app: NSRunningApplication
        let environment: [String: String]
        /// e.g. "/dev/ttys004"; nil when the process has no controlling terminal.
        let tty: String?
    }

    /// Raises the app hosting `target` and, where the app supports it, the
    /// exact pane or tab. Scans processes and may run the `orca` CLI or
    /// `osascript`, so call it off the main thread. Returns a short description
    /// of what was focused, for the log.
    @discardableResult
    static func focus(_ target: Target) -> String {
        guard let host = locate(target) else { return "nothing (no terminal app found)" }
        let name = host.app.localizedName ?? "?"
        let app = host.app
        // Orca: switch the pane first so the window comes up already showing it.
        if OrcaFocuser.reveal(environment: host.environment, app: app) {
            DispatchQueue.main.async { activate(app) }
            return "\(name) terminal \(host.environment[OrcaFocuser.handleKey] ?? "")"
        }
        // Raise the app straight away: the tab script can block on a permission prompt.
        DispatchQueue.main.async { activate(app) }
        if let tty = host.tty, TerminalTabFocuser.selectTab(tty: tty, in: app) {
            return "\(name) tab \(tty)"
        }
        return name
    }

    /// The process and app hosting `target`, preferring the process Claude Code
    /// registered for its session id over a working-directory match.
    static func locate(_ target: Target) -> Host? {
        var candidates: [pid_t] = []
        if let pid = claudePid(forSession: target.sessionId) { candidates.append(pid) }
        candidates += claudePids(matching: target.cwd).filter { !candidates.contains($0) }
        for pid in candidates {
            guard let app = hostingApp(of: pid) else { continue }
            return Host(pid: pid, app: app, environment: processArguments(pid)?.environment ?? [:], tty: tty(of: pid))
        }
        return nil
    }

    // MARK: - Session id → pid

    /// Where Claude Code records one `<pid>.json` per running process.
    static var sessionsDirectory: URL {
        let config = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude")
        return config.appendingPathComponent("sessions")
    }

    /// The live `claude` process running `sessionId`. A stale file can outlive
    /// its process and the pid be reused, so the pid must still be `claude`.
    static func claudePid(forSession sessionId: String, in directory: URL = sessionsDirectory) -> pid_t? {
        guard !sessionId.isEmpty,
              let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        else { return nil }
        for url in files where url.pathExtension == "json" {
            guard let data = try? Data(contentsOf: url),
                  let pid = sessionFilePid(data, sessionId: sessionId),
                  isClaude(pid) else { continue }
            return pid
        }
        return nil
    }

    private struct SessionFile: Decodable {
        let pid: Int32
        let sessionId: String
    }

    /// The pid in a `~/.claude/sessions/<pid>.json` file, if it's for `sessionId`.
    static func sessionFilePid(_ data: Data, sessionId: String) -> pid_t? {
        guard let file = try? JSONDecoder().decode(SessionFile.self, from: data),
              file.sessionId == sessionId, file.pid > 1 else { return nil }
        return file.pid
    }

    // MARK: - cwd → pids

    /// `claude` pids whose cwd is `cwd`, best match first. A process started in
    /// a parent directory also counts, since the hook's cwd can drift below the
    /// directory Claude Code was launched from.
    static func claudePids(matching cwd: String) -> [pid_t] {
        let target = normalize(cwd)
        var matches: [(pid: pid_t, score: Int)] = []
        for pid in allPids() where isClaude(pid) {
            guard let dir = processCwd(pid).map(normalize) else { continue }
            if dir == target {
                matches.append((pid, Int.max))
            } else if target.hasPrefix(dir + "/") {
                matches.append((pid, dir.count))
            }
        }
        return matches.sorted { $0.score > $1.score }.map(\.pid)
    }

    // MARK: - pid → app

    static func hostingApp(of pid: pid_t) -> NSRunningApplication? {
        var current = pid
        var seen = Set<pid_t>()
        var helperBundleIds: [String] = []
        while current > 1, seen.insert(current).inserted {
            if let app = NSRunningApplication(processIdentifier: current),
               app.activationPolicy == .regular {
                return app
            }
            if let id = bundleIdentifier(of: current) { helperBundleIds.append(id) }
            guard let parent = parentPid(current) else { break }
            current = parent
        }
        // Some apps host their terminals in a background helper bundle that
        // outlives the UI (e.g. Orca's "Orca Agents.app", reparented to
        // launchd). Map the helper to the visible app with the same bundle id,
        // or the one whose id it extends (com.foo.helper → com.foo).
        let regular = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
        for id in helperBundleIds {
            if let app = regular.first(where: { $0.bundleIdentifier == id })
                ?? regular.first(where: { $0.bundleIdentifier.map { id.hasPrefix($0 + ".") } ?? false }) {
                return app
            }
        }
        return nil
    }

    private static func bundleIdentifier(of pid: pid_t) -> String? {
        if let id = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier { return id }
        guard let path = executablePath(pid), let range = path.range(of: ".app/", options: .backwards) else {
            return nil
        }
        return Bundle(path: String(path[..<range.lowerBound]) + ".app")?.bundleIdentifier
    }

    // MARK: - Activation

    /// Clawd is a background (LSUIElement) app, and macOS 14+ cooperative
    /// activation can ignore `activate()` calls from an inactive app. Fall back
    /// to "opening" the already-running app, which the system always honours.
    static func activate(_ app: NSRunningApplication) {
        app.unhide()
        app.activate(options: [.activateAllWindows])
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            guard !app.isActive, let url = app.bundleURL else { return }
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            NSWorkspace.shared.openApplication(at: url, configuration: config)
        }
    }

    // MARK: - Running helpers

    /// Runs `executable` with no shell, killing it after `timeout` seconds.
    /// Returns its exit status and stdout, or nil if it couldn't be started.
    static func run(_ executable: String, _ arguments: [String], environment: [String: String],
                    timeout: TimeInterval) -> (status: Int32, output: Data)? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.environment = environment
        let stdout = Pipe()
        process.standardOutput = stdout
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let killer = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)
        let output = stdout.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        killer.cancel()
        return (process.terminationStatus, output)
    }

    /// A minimal environment for child tools, like the one launchd gives Clawd,
    /// so nothing inherited from wherever Clawd was started leaks in.
    static var baseEnvironment: [String: String] {
        var env = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]
        let current = ProcessInfo.processInfo.environment
        for key in ["HOME", "USER", "LOGNAME", "TMPDIR", "LANG"] { env[key] = current[key] }
        return env
    }

    // MARK: - libproc

    private static func allPids() -> [pid_t] {
        let estimate = proc_listallpids(nil, 0)
        guard estimate > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(estimate) + 64)
        let count = pids.withUnsafeMutableBufferPointer { buf in
            proc_listallpids(buf.baseAddress, Int32(buf.count * MemoryLayout<pid_t>.size))
        }
        return count > 0 ? Array(pids.prefix(Int(count))) : []
    }

    /// The native install's binary is named after its version
    /// (~/.local/share/claude/versions/2.1.x), so the kernel process name isn't
    /// "claude". Match on argv[0] (what `ps` shows) or the executable path.
    private static func isClaude(_ pid: pid_t) -> Bool {
        if let argv0 = processArguments(pid)?.argv.first, (argv0 as NSString).lastPathComponent == "claude" {
            return true
        }
        guard let path = executablePath(pid) else { return false }
        return (path as NSString).lastPathComponent == "claude" || path.contains("/claude/versions/")
    }

    private static func executablePath(_ pid: pid_t) -> String? {
        var buf = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        guard proc_pidpath(pid, &buf, UInt32(buf.count)) > 0 else { return nil }
        return String(cString: buf)
    }

    /// A process's argv and environment, via sysctl KERN_PROCARGS2. Only works
    /// for processes of the same user, which `claude` always is.
    static func processArguments(_ pid: pid_t) -> (argv: [String], environment: [String: String])? {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return nil }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &bytes, &size, nil, 0) == 0 else { return nil }
        return parseProcArgs(Array(bytes.prefix(size)))
    }

    /// Parses a KERN_PROCARGS2 buffer: an int32 argc, the exec path, NUL
    /// padding, argc NUL-terminated argv strings, then the environment as
    /// NUL-terminated KEY=VALUE strings up to an empty one (the kernel's
    /// "apple" strings follow; they're not part of the environment).
    static func parseProcArgs(_ bytes: [UInt8]) -> (argv: [String], environment: [String: String])? {
        let header = MemoryLayout<Int32>.size
        guard bytes.count > header else { return nil }
        let argc = Int(bytes.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) })
        guard argc >= 0 else { return nil }
        var i = header
        while i < bytes.count, bytes[i] != 0 { i += 1 }   // exec path
        while i < bytes.count, bytes[i] == 0 { i += 1 }   // padding

        func nextString() -> String? {
            guard i < bytes.count else { return nil }
            let start = i
            while i < bytes.count, bytes[i] != 0 { i += 1 }
            let s = String(decoding: bytes[start..<i], as: UTF8.self)
            i += 1   // the terminating NUL
            return s
        }

        var argv: [String] = []
        while argv.count < argc, let arg = nextString() { argv.append(arg) }
        var environment: [String: String] = [:]
        while let entry = nextString(), !entry.isEmpty {
            guard let eq = entry.firstIndex(of: "="), eq != entry.startIndex else { continue }
            let key = String(entry[..<eq])
            if environment[key] == nil { environment[key] = String(entry[entry.index(after: eq)...]) }
        }
        return (argv, environment)
    }

    private static func processCwd(_ pid: pid_t) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        return withUnsafeBytes(of: &info.pvi_cdir.vip_path) { raw in
            String(cString: raw.bindMemory(to: CChar.self).baseAddress!)
        }
    }

    /// Via sysctl rather than proc_pidinfo: the chain passes through
    /// root-owned /usr/bin/login, which proc_pidinfo refuses to describe.
    private static func kinfo(_ pid: pid_t) -> kinfo_proc? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
        return info
    }

    private static func parentPid(_ pid: pid_t) -> pid_t? {
        kinfo(pid)?.kp_eproc.e_ppid
    }

    /// The controlling terminal's device path, e.g. "/dev/ttys004".
    static func tty(of pid: pid_t) -> String? {
        guard let dev = kinfo(pid)?.kp_eproc.e_tdev, dev != -1,   // -1 is NODEV
              let name = devname(dev, S_IFCHR) else { return nil }
        let tty = String(cString: name)
        return tty.hasPrefix("tty") ? "/dev/" + tty : nil
    }

    /// Resolves symlinks (e.g. /tmp → /private/tmp) so hook and kernel paths compare equal.
    private static func normalize(_ path: String) -> String {
        let resolved = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        return resolved.count > 1 && resolved.hasSuffix("/") ? String(resolved.dropLast()) : resolved
    }
}
