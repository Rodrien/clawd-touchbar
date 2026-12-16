#if canImport(XCTest)
import XCTest
@testable import Clawd

/// HookInstaller rewrites the user's real settings.json, so the important
/// properties are: it never loses someone else's hooks or settings, it's
/// idempotent, uninstall undoes install, and it refuses files it can't parse.
final class HookInstallerTests: XCTestCase {

    private let events = OnboardingWindow.handledEvents
    private let otherHook: [String: Any] = ["type": "command", "command": "bash ~/.claude/hooks/telemetry.sh"]

    private func clawdHookCount(_ settings: [String: Any], _ event: String) -> Int {
        let groups = (settings["hooks"] as? [String: Any])?[event] as? [[String: Any]] ?? []
        return groups.flatMap { $0["hooks"] as? [[String: Any]] ?? [] }
            .filter { ($0["command"] as? String)?.contains(":53777/event") == true }.count
    }

    private func commands(_ settings: [String: Any], _ event: String) -> [String] {
        let groups = (settings["hooks"] as? [String: Any])?[event] as? [[String: Any]] ?? []
        return groups.flatMap { $0["hooks"] as? [[String: Any]] ?? [] }.compactMap { $0["command"] as? String }
    }

    // MARK: - Status

    func testStatus_emptySettings_isNotInstalled() {
        XCTAssertEqual(HookInstaller.status(of: [:]), .notInstalled)
    }

    func testStatus_afterInstall_isInstalled() throws {
        XCTAssertEqual(HookInstaller.status(of: try HookInstaller.installing(into: [:])), .installed)
    }

    func testStatus_reportsMissingAndOutdatedEvents() {
        let old: [String: Any] = ["matcher": "", "hooks": [["type": "command",
            "command": "curl -s -X POST -d \"$(cat)\" http://127.0.0.1:53777/event"]]]
        let settings: [String: Any] = ["hooks": [
            "SessionStart": [OnboardingWindow.matcherEntry],
            "Stop": [old],
        ]]
        guard case .partial(let missing, let outdated) = HookInstaller.status(of: settings) else {
            return XCTFail("expected partial")
        }
        XCTAssertEqual(outdated, ["Stop"])
        XCTAssertEqual(missing.count, events.count - 2)
        XCTAssertFalse(missing.contains("SessionStart"))
    }

    func testStatus_previousDefaultCommand_isOutdated() throws {
        // The command shipped before the timeout / `|| true` flags. Existing
        // installs must show as outdated so Update Hooks moves them over.
        let previous = "curl -s -X POST -H 'Content-Type: application/json' --data-binary @- http://127.0.0.1:53777/event"
        var settings = try HookInstaller.installing(into: [:])
        var hooks = settings["hooks"] as! [String: Any]
        hooks["Stop"] = [["matcher": "", "hooks": [["type": "command", "command": previous]]]]
        settings["hooks"] = hooks
        XCTAssertEqual(HookInstaller.status(of: settings), .partial(missing: [], outdated: ["Stop"]))
        XCTAssertEqual(HookInstaller.status(of: try HookInstaller.installing(into: settings)), .installed)
    }

    func testHookCommand_failsFastAndQuietly() {
        let command = OnboardingWindow.hookCommand
        XCTAssertTrue(command.contains("--max-time"), "a stalled listener must not hold up Claude Code")
        XCTAssertTrue(command.contains("-o /dev/null"), "listener output must not reach Claude's context")
        XCTAssertTrue(command.hasSuffix("|| true"), "Clawd not running must not be a hook error")
    }

    func testPartialStatusText_summarisesAllEvents() {
        let all = OnboardingWindow.handledEvents
        XCTAssertEqual(OnboardingWindow.partialStatusText(missing: [], outdated: all),
                       "Clawd's hooks are outdated on all \(all.count) events. Update to fix them.")
        XCTAssertTrue(OnboardingWindow.partialStatusText(missing: ["Stop"], outdated: []).contains("missing on Stop"))
    }

    // MARK: - Plugin

    func testPluginEnabled() {
        XCTAssertFalse(HookInstaller.pluginEnabled(in: [:]))
        XCTAssertFalse(HookInstaller.pluginEnabled(in: ["enabledPlugins": ["clawd@clawd-touchbar": false]]))
        XCTAssertFalse(HookInstaller.pluginEnabled(in: ["enabledPlugins": ["other@market": true]]))
        XCTAssertFalse(HookInstaller.pluginEnabled(in: ["enabledPlugins": "nope"]))
        XCTAssertTrue(HookInstaller.pluginEnabled(in: ["enabledPlugins": ["clawd@clawd-touchbar": true]]))
    }

    // MARK: - Install

    func testInstall_addsOneHookToEveryEvent() throws {
        let result = try HookInstaller.installing(into: [:])
        for event in events {
            XCTAssertEqual(clawdHookCount(result, event), 1, event)
        }
    }

    func testInstall_keepsOtherHooksAndSettings() throws {
        let settings: [String: Any] = [
            "model": "opus",
            "permissions": ["allow": ["Bash(ls:*)"]],
            "hooks": [
                "Stop": [["matcher": "", "hooks": [otherHook]]],
                "SomeOtherEvent": [["matcher": "x", "hooks": [otherHook]]],
            ],
        ]
        let result = try HookInstaller.installing(into: settings)
        XCTAssertEqual(result["model"] as? String, "opus")
        XCTAssertNotNil(result["permissions"])
        XCTAssertEqual(commands(result, "Stop").first, "bash ~/.claude/hooks/telemetry.sh")
        XCTAssertEqual(clawdHookCount(result, "Stop"), 1)
        XCTAssertEqual(commands(result, "SomeOtherEvent"), ["bash ~/.claude/hooks/telemetry.sh"])
    }

    func testInstall_isIdempotent() throws {
        let once = try HookInstaller.installing(into: [:])
        let twice = try HookInstaller.installing(into: once)
        for event in events {
            XCTAssertEqual(clawdHookCount(twice, event), 1, event)
        }
    }

    func testInstall_replacesOutdatedCommand_andKeepsSharedGroupSibling() throws {
        // A hand-pasted old Clawd hook sharing a group with someone else's.
        let shared: [String: Any] = ["matcher": "", "hooks": [
            otherHook,
            ["type": "command", "command": "curl -d \"$(cat)\" http://localhost:53777/event"],
        ]]
        let result = try HookInstaller.installing(into: ["hooks": ["Stop": [shared]]])
        XCTAssertEqual(commands(result, "Stop"), ["bash ~/.claude/hooks/telemetry.sh", OnboardingWindow.hookCommand])
        XCTAssertEqual(HookInstaller.status(of: result), .installed)
    }

    func testInstall_rejectsNonObjectHooks() {
        XCTAssertThrowsError(try HookInstaller.installing(into: ["hooks": "nope"]))
    }

    // MARK: - Uninstall

    func testUninstall_removesOnlyClawd_andDropsEmptiedEntries() throws {
        let settings: [String: Any] = ["model": "opus", "hooks": [
            "Stop": [["matcher": "", "hooks": [otherHook]]],
            "Unrelated": [] as [Any],
        ]]
        let result = HookInstaller.uninstalling(from: try HookInstaller.installing(into: settings))
        let hooks = result["hooks"] as? [String: Any] ?? [:]
        XCTAssertEqual(commands(result, "Stop"), ["bash ~/.claude/hooks/telemetry.sh"])
        XCTAssertNil(hooks["SessionStart"], "event emptied by uninstall should be dropped")
        XCTAssertNotNil(hooks["Unrelated"], "already-empty event that never had Clawd stays")
        XCTAssertEqual(result["model"] as? String, "opus")
        XCTAssertEqual(HookInstaller.status(of: result), .notInstalled)
    }

    func testUninstall_fromCleanInstall_dropsHooksKey() throws {
        let result = HookInstaller.uninstalling(from: try HookInstaller.installing(into: ["model": "opus"]))
        XCTAssertNil(result["hooks"])
        XCTAssertEqual(result["model"] as? String, "opus")
    }

    // MARK: - Files

    private func tempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("clawd-hooks-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    func testFileInstall_createsMissingFile_withoutBackup() throws {
        let url = try tempDir().appendingPathComponent(".claude/settings.json")
        let backup = try HookInstaller.install(at: url)
        XCTAssertNil(backup)
        XCTAssertEqual(HookInstaller.currentStatus(url), .installed)
    }

    func testFileInstall_backsUp_andKeepsPermissions() throws {
        let url = try tempDir().appendingPathComponent("settings.json")
        let original = Data(#"{"model":"opus"}"#.utf8)
        try original.write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)

        let backup = try XCTUnwrap(try HookInstaller.install(at: url))
        XCTAssertEqual(try Data(contentsOf: backup), original)
        let perms = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        XCTAssertEqual(perms, 0o600)
        XCTAssertEqual(try HookInstaller.load(url)["model"] as? String, "opus")
    }

    func testBackups_inTheSameSecond_doNotOverwriteEachOther() throws {
        let url = try tempDir().appendingPathComponent("settings.json")
        let original = Data(#"{"model":"opus"}"#.utf8)
        try original.write(to: url)
        let now = Date()
        let first = try XCTUnwrap(try HookInstaller.install(at: url, now: now))
        let second = try XCTUnwrap(try HookInstaller.uninstall(at: url, now: now))
        XCTAssertNotEqual(first, second)
        XCTAssertEqual(try Data(contentsOf: first), original)
    }

    func testFileInstall_followsSymlink() throws {
        let dir = try tempDir()
        let real = dir.appendingPathComponent("dotfiles-settings.json")
        try Data("{}".utf8).write(to: real)
        let link = dir.appendingPathComponent("settings.json")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)

        try HookInstaller.install(at: link)
        let attrs = try FileManager.default.attributesOfItem(atPath: link.path)
        XCTAssertEqual(attrs[.type] as? FileAttributeType, .typeSymbolicLink, "link must survive")
        XCTAssertEqual(HookInstaller.currentStatus(real), .installed)
    }

    func testFileInstall_refusesInvalidJSON_andLeavesFileAlone() throws {
        let url = try tempDir().appendingPathComponent("settings.json")
        let broken = Data(#"{"model": "opus",,}"#.utf8)
        try broken.write(to: url)
        XCTAssertThrowsError(try HookInstaller.install(at: url))
        XCTAssertEqual(try Data(contentsOf: url), broken)
    }
}
#endif
