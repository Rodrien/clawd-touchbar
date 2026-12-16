---
aliases: [Hook installation, Install hooks, Setup window]
tags: [feature, setup, hooks]
---

# Hook installation

Clawd learns what Claude Code is doing through hooks: every hook event runs a `curl` that posts the event's JSON to Clawd on `127.0.0.1:53777`. The setup window can add those hooks to `~/.claude/settings.json` for you, keep them up to date, and take them back out.

## The setup window

It opens on first launch. Reopen it any time from the menu bar: **Show Setup…**.

| Status line | Button | What the button does |
|---|---|---|
| Not installed | **Install Hooks** | Adds Clawd's hook to all 14 events |
| Missing on some events, or outdated on some | **Update Hooks** | Adds the missing ones and replaces the outdated ones with the current command |
| ✓ Installed on all 14 events | (disabled) | |
| settings.json isn't valid JSON | (disabled) | Nothing. Fix the file, or use the snippet. |

**Remove Hooks** asks first, then takes out every Clawd hook and nothing else.

Below the buttons, the window still has the snippet with a **Copy** button for anyone who'd rather edit the file by hand.

Once hooks are in, send a message in any `claude` session. Claude Code reloads hooks without a restart. The window turns green when the first event arrives.

## What gets written

Each of these events gets one matcher group that matches everything and runs the curl command:

`SessionStart`, `UserPromptSubmit`, `PreToolUse`, `PostToolUse`, `Notification`, `Stop`, `SessionEnd`, `SubagentStart`, `SubagentStop`, `PostToolUseFailure`, `StopFailure`, `PermissionRequest`, `PreCompact`, `PostCompact`

```json
{ "matcher": "", "hooks": [{ "type": "command",
  "command": "curl -s -X POST -H 'Content-Type: application/json' --data-binary @- http://127.0.0.1:53777/event" }] }
```

Clawd always replies with an empty body, so these hooks never approve or block anything.

## How it treats your file

- **Clawd's hook is anything posting to `:53777/event`.** That's how it spots its own entries, including ones pasted from an older snippet with different curl flags. Those count as outdated and get replaced, not duplicated.
- **Everything else stays.** Other hooks on the same events, other events, other matcher groups and every other setting are left as they are. If Clawd's hook shares a matcher group with someone else's, only Clawd's entry is touched.
- **A backup first, every time.** Before writing, the current file is copied next to it as `settings.json.clawd-backup-YYYYMMDD-HHMMSS`. A second change in the same second gets a `-2` suffix rather than overwriting the first backup.
- **It never writes a file it can't read.** If `settings.json` isn't valid JSON, isn't an object, or has a `hooks` key that isn't an object, Clawd shows the problem and changes nothing.
- **A missing file is created**, along with `~/.claude/` if needed, without a backup since there's nothing to back up.
- **Symlinks are followed.** If `settings.json` links into a dotfiles repo, the target file is updated and the link stays a link.
- **Permissions are kept.** The file is written atomically (to a temporary file, then moved into place), which would normally reset a `0600` file to `0644`. Clawd puts the original permissions back.
- **Expect a reformat.** The file is rewritten with sorted keys and two-space indentation. If you keep it under version control, the first install shows up as a formatting diff.
- **Removing tidies up.** A matcher group or event left empty by the removal is dropped, and so is `hooks` if nothing is left in it. Ones that were already empty before are left alone.

The code is `Sources/Clawd/HookInstaller.swift`. Its pure functions (`status(of:)`, `installing(into:)`, `uninstalling(from:)`) work on the decoded JSON and are covered by `Tests/ClawdTests/HookInstallerTests.swift`. `install(at:)` and `uninstall(at:)` wrap them with the backup and the write.

## Undoing a change

Every change leaves a backup next to the file. To roll back:

```bash
ls ~/.claude/settings.json.clawd-backup-*
cp ~/.claude/settings.json.clawd-backup-20261216-120405 ~/.claude/settings.json
```

Backups are never cleaned up automatically. Delete old ones when you're happy.

## Troubleshooting

- **Installed, but Clawd doesn't react.** Check Clawd is running and listening: `curl -s -X POST --data '{}' http://127.0.0.1:53777/event` should return straight away. Then send a new prompt in a session; a session that's mid-turn picks up the hooks on its next event.
- **"settings.json isn't valid JSON".** Claude Code itself would reject the file too. Run `jq . ~/.claude/settings.json` to find the error.
- **Hooks keep showing as outdated.** Another tool or a settings sync may be rewriting the file with an older Clawd command. Click **Update Hooks**, or update the command at its source.
