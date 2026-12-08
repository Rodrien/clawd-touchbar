import AppKit
import Darwin

/// Brings the terminal hosting a Claude Code session to the front, given only
/// the session's working directory (hook payloads carry `cwd` but no pid).
///
/// Finds `claude` processes whose cwd matches, then walks each one's parent
/// chain up to the first regular GUI app (Terminal, iTerm2, Ghostty, VS Code,
/// ...) and activates it. Works without Accessibility permission, so it raises
/// the app rather than one specific window or tab. Sessions inside tmux/screen
/// have a daemon, not a GUI app, as an ancestor and can't be resolved.
enum SessionFocuser {

    /// The GUI app hosting the session in `cwd`, if any. Scans every process,
    /// so call it off the main thread.
    static func hostingApp(forSessionIn cwd: String) -> NSRunningApplication? {
        claudePids(matching: cwd).lazy.compactMap(hostingApp(of:)).first
    }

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
        if let argv0 = firstArgument(pid), (argv0 as NSString).lastPathComponent == "claude" {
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

    /// argv[0] via sysctl KERN_PROCARGS2: an int32 argc, the exec path, NUL
    /// padding, then argv.
    private static func firstArgument(_ pid: pid_t) -> String? {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return nil }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &bytes, &size, nil, 0) == 0 else { return nil }
        var i = MemoryLayout<Int32>.size
        while i < size, bytes[i] != 0 { i += 1 }   // exec path
        while i < size, bytes[i] == 0 { i += 1 }   // padding
        let start = i
        while i < size, bytes[i] != 0 { i += 1 }   // argv[0]
        guard i > start else { return nil }
        return String(decoding: bytes[start..<i], as: UTF8.self)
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
    private static func parentPid(_ pid: pid_t) -> pid_t? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
        return info.kp_eproc.e_ppid
    }

    /// Resolves symlinks (e.g. /tmp → /private/tmp) so hook and kernel paths compare equal.
    private static func normalize(_ path: String) -> String {
        let resolved = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        return resolved.count > 1 && resolved.hasSuffix("/") ? String(resolved.dropLast()) : resolved
    }
}
