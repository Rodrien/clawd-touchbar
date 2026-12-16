#if canImport(XCTest)
import XCTest
@testable import Clawd

final class SessionFocuserTests: XCTestCase {

    // MARK: - KERN_PROCARGS2

    /// Builds a buffer shaped like the kernel's: argc, exec path, NUL padding,
    /// argv, env, an empty string, then "apple" strings.
    private func procArgs(exec: String, argv: [String], env: [String], apple: [String] = ["ptr_munge="]) -> [UInt8] {
        var bytes = withUnsafeBytes(of: Int32(argv.count).littleEndian, Array.init)
        bytes += Array(exec.utf8) + [0, 0, 0, 0]
        for s in argv + env { bytes += Array(s.utf8) + [0] }
        bytes += [0, 0]
        for s in apple { bytes += Array(s.utf8) + [0] }
        return bytes
    }

    func testParseProcArgs_splitsArgvFromEnvironmentAndStopsBeforeAppleStrings() {
        let bytes = procArgs(
            exec: "/Users/me/.local/bin/claude",
            argv: ["claude", "--plugin-dir", "/Users/me/Library/Application Support/orca"],
            env: ["TERM_PROGRAM=Orca", "ORCA_TERMINAL_HANDLE=term_abc", "ORCA_PANE_KEY=tab-1:leaf-2", "EMPTY=", "A=b=c"],
            apple: ["ptr_munge=", "executable_path=/x"])
        let parsed = SessionFocuser.parseProcArgs(bytes)
        XCTAssertEqual(parsed?.argv, ["claude", "--plugin-dir", "/Users/me/Library/Application Support/orca"])
        XCTAssertEqual(parsed?.environment["ORCA_TERMINAL_HANDLE"], "term_abc")
        XCTAssertEqual(parsed?.environment["ORCA_PANE_KEY"], "tab-1:leaf-2")
        XCTAssertEqual(parsed?.environment["EMPTY"], "")
        XCTAssertEqual(parsed?.environment["A"], "b=c", "only the first = separates key from value")
        XCTAssertNil(parsed?.environment["executable_path"], "apple strings aren't environment")
        XCTAssertNil(parsed?.environment["ptr_munge"])
    }

    func testParseProcArgs_toleratesTruncatedAndEmptyBuffers() {
        XCTAssertNil(SessionFocuser.parseProcArgs([]))
        XCTAssertNil(SessionFocuser.parseProcArgs([1, 0]))
        var bytes = procArgs(exec: "/bin/x", argv: ["x", "y"], env: [])
        bytes.removeLast(bytes.count - 14)   // cut inside argv
        XCTAssertNotNil(SessionFocuser.parseProcArgs(bytes))
    }

    func testParseProcArgs_readsOwnProcess() {
        let own = SessionFocuser.processArguments(getpid())
        XCTAssertNotNil(own)
        XCTAssertFalse(own?.argv.isEmpty ?? true)
        XCTAssertEqual(own?.environment["HOME"], ProcessInfo.processInfo.environment["HOME"])
    }

    // MARK: - ~/.claude/sessions/<pid>.json

    func testSessionFilePid_matchesOnlyItsSession() {
        let json = Data("""
        {"pid":64043,"sessionId":"c6330a59","cwd":"/w","status":"idle","formerNames":[{"name":"x","sessionId":"old"}]}
        """.utf8)
        XCTAssertEqual(SessionFocuser.sessionFilePid(json, sessionId: "c6330a59"), 64043)
        XCTAssertNil(SessionFocuser.sessionFilePid(json, sessionId: "old"), "a former session id isn't the live one")
        XCTAssertNil(SessionFocuser.sessionFilePid(Data("not json".utf8), sessionId: "c6330a59"))
        XCTAssertNil(SessionFocuser.sessionFilePid(Data(#"{"pid":1,"sessionId":"s"}"#.utf8), sessionId: "s"))
    }

    func testClaudePidForSession_ignoresFilesWhosePidIsNotClaude() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("clawd-sessions-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        // Our own pid is alive but isn't a `claude` process: a stale, reused pid.
        let pid = getpid()
        try Data(#"{"pid":\#(pid),"sessionId":"s1"}"#.utf8).write(to: dir.appendingPathComponent("\(pid).json"))
        try Data("ignored".utf8).write(to: dir.appendingPathComponent("\(pid).abc.key"))
        XCTAssertNil(SessionFocuser.claudePid(forSession: "s1", in: dir))
        XCTAssertNil(SessionFocuser.claudePid(forSession: "", in: dir))
        XCTAssertNil(SessionFocuser.claudePid(forSession: "s1", in: dir.appendingPathComponent("missing")))
    }

    func testTTYOfProcessWithoutTerminal_isNilOrADevicePath() {
        // Under a test runner there may or may not be a controlling terminal.
        if let tty = SessionFocuser.tty(of: getpid()) {
            XCTAssertTrue(tty.hasPrefix("/dev/tty"), tty)
        }
        XCTAssertNil(SessionFocuser.tty(of: 999_999))
    }

    // MARK: - Orca

    private let terminalList = Data("""
    {"id":"1","ok":true,"result":{"terminals":[
      {"handle":"term_old","tabId":"tab-0","leafId":"leaf-0","worktreePath":"/w0","connected":false},
      {"handle":"term_new","tabId":"tab-1","leafId":"leaf-2","worktreePath":"/w1","connected":true},
      {"handle":"term_sib","tabId":"tab-1","leafId":"leaf-3","worktreePath":"/w1","connected":true}
    ]}}
    """.utf8)

    func testOrcaHandleForPaneKey_matchesTabAndLeaf() {
        XCTAssertEqual(OrcaFocuser.handle(forPaneKey: "tab-1:leaf-2", inTerminalList: terminalList), "term_new")
        XCTAssertEqual(OrcaFocuser.handle(forPaneKey: "tab-1:leaf-3", inTerminalList: terminalList), "term_sib")
        XCTAssertNil(OrcaFocuser.handle(forPaneKey: "tab-1:leaf-9", inTerminalList: terminalList))
        XCTAssertNil(OrcaFocuser.handle(forPaneKey: "tab-1", inTerminalList: terminalList))
        XCTAssertNil(OrcaFocuser.handle(forPaneKey: "tab-1:leaf-2", inTerminalList: Data("{}".utf8)))
    }

    func testOrcaIsSuccess_readsTheOkFlag() {
        XCTAssertTrue(OrcaFocuser.isSuccess(Data(#"{"ok":true,"result":{"focus":{"navigated":true}}}"#.utf8)))
        XCTAssertFalse(OrcaFocuser.isSuccess(Data(#"{"ok":false,"error":{"code":"terminal_handle_stale"}}"#.utf8)))
        XCTAssertFalse(OrcaFocuser.isSuccess(Data("Unknown command".utf8)))
        XCTAssertFalse(OrcaFocuser.isSuccess(Data()))
    }

    func testOrcaCLICandidates_preferTheSessionsOwnBinDirAndDeduplicate() {
        let env = ["ORCA_CLI_BIN_DIR": "/Applications/Orca.app/Contents/Resources/bin"]
        let app = URL(fileURLWithPath: "/Applications/Orca.app")
        let paths = OrcaFocuser.cliCandidates(environment: env, appBundle: app, home: "/Users/me")
        XCTAssertEqual(paths.first, "/Applications/Orca.app/Contents/Resources/bin/orca")
        XCTAssertEqual(paths.filter { $0 == "/Applications/Orca.app/Contents/Resources/bin/orca" }.count, 1)
        XCTAssertTrue(paths.contains("/usr/local/bin/orca"))
        XCTAssertTrue(paths.contains("/opt/homebrew/bin/orca"))
        XCTAssertEqual(paths.last, "/Users/me/Applications/Orca.app/Contents/Resources/bin/orca")

        let bare = OrcaFocuser.cliCandidates(environment: ["ORCA_CLI_BIN_DIR": "relative/bin"], appBundle: nil, home: "/h")
        XCTAssertEqual(bare.first, "/usr/local/bin/orca", "a relative bin dir is ignored")
    }

    func testOrcaChildEnvironment_keepsProfileButNotRemoteTargets() {
        let env = OrcaFocuser.childEnvironment([
            "ORCA_USER_DATA_PATH": "/Users/me/Library/Application Support/orca",
            "ORCA_PAIRING_CODE": "orca://pair?x",
            "ORCA_ENVIRONMENT": "sandbox",
            "ORCA_TERMINAL_HANDLE": "term_abc",
        ])
        XCTAssertEqual(env["ORCA_USER_DATA_PATH"], "/Users/me/Library/Application Support/orca")
        XCTAssertNil(env["ORCA_PAIRING_CODE"])
        XCTAssertNil(env["ORCA_ENVIRONMENT"])
        XCTAssertEqual(env["PATH"], "/usr/bin:/bin:/usr/sbin:/sbin")
    }

    func testOrcaReveal_skipsSessionsWithoutAHandle() {
        XCTAssertFalse(OrcaFocuser.reveal(environment: ["TERM_PROGRAM": "Apple_Terminal"], app: nil))
        XCTAssertFalse(OrcaFocuser.reveal(environment: ["ORCA_TERMINAL_HANDLE": ""], app: nil))
    }

    // MARK: - Terminal / iTerm2

    func testTabScripts_matchTheTTYInTheRightApp() throws {
        let terminal = try XCTUnwrap(TerminalTabFocuser.script(forBundleId: "com.apple.Terminal", tty: "/dev/ttys004"))
        XCTAssertTrue(terminal.contains(#"tell application id "com.apple.Terminal""#))
        XCTAssertTrue(terminal.contains(#"if tty of t is "/dev/ttys004""#))
        XCTAssertTrue(terminal.contains("set selected tab of w to t"))

        let iterm = try XCTUnwrap(TerminalTabFocuser.script(forBundleId: "com.googlecode.iterm2", tty: "/dev/ttys012"))
        XCTAssertTrue(iterm.contains(#"tell application id "com.googlecode.iterm2""#))
        XCTAssertTrue(iterm.contains(#"if tty of s is "/dev/ttys012""#))
        XCTAssertTrue(iterm.contains("select s"))

        XCTAssertNil(TerminalTabFocuser.script(forBundleId: "com.mitchellh.ghostty", tty: "/dev/ttys004"))
    }

    func testTabScripts_refuseAnythingThatIsNotATTYPath() {
        XCTAssertTrue(TerminalTabFocuser.isTTYPath("/dev/ttys004"))
        XCTAssertFalse(TerminalTabFocuser.isTTYPath("/dev/tty"))
        XCTAssertFalse(TerminalTabFocuser.isTTYPath(#"/dev/ttys1" & do shell script "x"#))
        XCTAssertFalse(TerminalTabFocuser.isTTYPath("/tmp/ttys004"))
        XCTAssertNil(TerminalTabFocuser.script(forBundleId: "com.apple.Terminal", tty: #"/dev/ttys1""#))
    }
}
#endif
