import AppKit

/// Selects the Terminal or iTerm2 tab whose tty is a session's, via AppleScript.
///
/// Runs `/usr/bin/osascript` rather than NSAppleScript, which isn't safe off
/// the main thread. The first time, macOS asks whether Clawd may control the
/// terminal app (Automation permission). If that's denied, the script fails and
/// the caller has already raised the app, which is the old behaviour.
enum TerminalTabFocuser {

    static let terminalBundleId = "com.apple.Terminal"
    static let iTermBundleId = "com.googlecode.iterm2"
    /// Long enough to sit through the first-run permission prompt.
    static let timeout: TimeInterval = 30

    static func selectTab(tty: String, in app: NSRunningApplication) -> Bool {
        guard let id = app.bundleIdentifier, let source = script(forBundleId: id, tty: tty),
              let result = SessionFocuser.run("/usr/bin/osascript", ["-e", source],
                                              environment: SessionFocuser.baseEnvironment, timeout: timeout)
        else { return false }
        return result.status == 0
            && String(decoding: result.output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) == "ok"
    }

    /// The script that selects `tty`'s tab in the app with `bundleId`, or nil
    /// if the app isn't scriptable this way or `tty` doesn't look like a tty
    /// (it's spliced into the source). The script prints "ok" when found.
    static func script(forBundleId bundleId: String, tty: String) -> String? {
        guard isTTYPath(tty) else { return nil }
        switch bundleId {
        case terminalBundleId:
            return """
            tell application id "\(terminalBundleId)"
                repeat with w in windows
                    repeat with t in tabs of w
                        if tty of t is "\(tty)" then
                            set miniaturized of w to false
                            set selected tab of w to t
                            set index of w to 1
                            activate
                            return "ok"
                        end if
                    end repeat
                end repeat
            end tell
            return "missing"
            """
        case iTermBundleId:
            return """
            tell application id "\(iTermBundleId)"
                repeat with w in windows
                    repeat with t in tabs of w
                        repeat with s in sessions of t
                            if tty of s is "\(tty)" then
                                select w
                                select t
                                select s
                                activate
                                return "ok"
                            end if
                        end repeat
                    end repeat
                end repeat
            end tell
            return "missing"
            """
        default:
            return nil
        }
    }

    /// "/dev/ttys004" and the like: safe to embed in a string literal.
    static func isTTYPath(_ path: String) -> Bool {
        guard path.hasPrefix("/dev/tty"), path.count > 8 else { return false }
        return path.dropFirst(5).allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
    }
}
