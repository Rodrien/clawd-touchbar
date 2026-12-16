---
aliases: [Tap to jump, Session focus]
tags: [feature, touch-bar, menu-bar, orca]
---

# Tap to jump

Tapping a Clawd takes you to the terminal running its Claude Code session. In Orca you land on the session's own pane, and in Terminal or iTerm2 on its tab. In any other app, the app comes to the front.

Back to [the index](README.md).

## What to tap

| You tap | Clawd jumps to |
|---|---|
| A Clawd on the Touch Bar | That Clawd's session. A small subagent Clawd jumps to its parent session. |
| An empty part of the Touch Bar stage | The session that needs you most: first one **asking** for input (a permission prompt, a question, a plan to approve), then one that just **failed**, then one that just **finished** its turn. With only one session running, any tap goes to it. |
| A session row in the menu bar menu | That session, exactly as if you'd tapped its Clawd. |

If no session matches, nothing happens.

## Where you land

| App hosting the session | Lands on | Needs |
|---|---|---|
| **Orca** | The session's worktree, tab and split pane, with the Orca window brought forward | The `orca` CLI, which ships inside Orca.app. Nothing to set up. |
| **Terminal** | The session's window and tab, un-minimised and in front | Automation permission (asked once, see [Permissions](#permissions)) |
| **iTerm2** | The session's window, tab and split | Automation permission (asked once) |
| Ghostty, VS Code, Cursor, Warp, anything else | The app. Which window or tab is in front is up to the app. | Nothing |

No Accessibility permission is needed for any of these.

## How it works

A hook event tells Clawd a session's id (`session_id`) and working directory (`cwd`), but not which process or window it's in. So a tap runs through four steps, all off the main thread:

```mermaid
flowchart TD
    tap[Tap on a Clawd, the stage, or a menu row] --> target[Pick the session<br/>MascotRegistry.focusTarget]
    target --> pid{"a file in ~/.claude/sessions<br/>has this session id?"}
    pid -- yes --> proc[That claude process]
    pid -- no --> cwd[claude processes whose<br/>working directory matches]
    cwd --> proc
    proc --> host[Walk up parent processes<br/>to the first GUI app]
    host --> orca{"Host is Orca and the process<br/>has ORCA_TERMINAL_HANDLE?"}
    orca -- yes --> sw["orca terminal switch --terminal HANDLE"]
    sw -- ok --> raise1[Bring Orca forward]
    sw -- stale handle --> list["orca terminal list: find the pane<br/>by ORCA_PANE_KEY, switch to it"]
    list --> raise1
    orca -- no --> raise2[Bring the app forward]
    raise2 --> tab{"Terminal or iTerm2?"}
    tab -- yes --> as[AppleScript: select the tab<br/>whose tty matches the process]
    tab -- no --> done[Done]
```

### 1. Find the session's `claude` process

Claude Code writes one file per running process to `~/.claude/sessions/<pid>.json` (under `$CLAUDE_CONFIG_DIR` if set), holding that process's `sessionId`. Clawd looks for the file whose `sessionId` matches the tapped session, then checks the pid still belongs to a `claude` process, since a stale file can outlive its process and the pid can be reused.

That's what tells apart two sessions started in the same directory. If no file matches (an older Claude Code, say), Clawd falls back to the `claude` processes whose working directory equals the session's `cwd`, or is a parent of it, closest match first.

The native `claude` binary's process name is its version number (like `2.1.337`), so Clawd recognises it by `argv[0]` or by its executable path instead.

### 2. Find the app hosting it

From the `claude` process, Clawd walks up the parent processes until it reaches a regular GUI app: the terminal, editor or Orca window it runs in. Orca runs its terminals in a background helper, "Orca Agents.app", which isn't a parent of the UI process. Clawd maps the helper to the visible Orca app by bundle id.

### 3. Narrow it down to the pane or tab

**Orca.** Orca sets two variables in every terminal it opens, so they're in the `claude` process's environment:

| Variable | Example | Meaning |
|---|---|---|
| `ORCA_TERMINAL_HANDLE` | `term_8f3a…` | The terminal's handle for the Orca CLI |
| `ORCA_PANE_KEY` | `<tabId>:<leafId>` | Which tab and split pane it lives in |

Clawd reads them, along with `ORCA_CLI_BIN_DIR` and `ORCA_USER_DATA_PATH`, and runs `orca terminal switch --terminal <handle> --json`. That selects the worktree, tab and pane in the Orca window. Handles can change, after an Orca restart for example. When the switch fails, Clawd runs `orca terminal list --json`, finds the terminal whose `tabId` and `leafId` match `ORCA_PANE_KEY`, and switches to that one.

Details that matter:

- **Finding the CLI.** Clawd is launched by launchd, so `/usr/local/bin` isn't on its `PATH`. It tries, in order: `$ORCA_CLI_BIN_DIR/orca` from the session's environment, `/usr/local/bin/orca`, `/opt/homebrew/bin/orca`, and `Contents/Resources/bin/orca` inside the running Orca app, `/Applications/Orca.app` and `~/Applications/Orca.app`.
- **Minimal environment.** The CLI runs with launchd's basic environment plus the session's `ORCA_USER_DATA_PATH`, so a non-default Orca profile talks to the right runtime. Nothing that could point the CLI at a remote Orca server is passed along.
- **3-second timeout.** The CLI usually answers in about 0.2 s, and a whole switch takes about 0.4 s (0.9 s with the stale-handle fallback). A stuck runtime can't hold up the tap for long.
- **Only trusted inside Orca.** Anything started from an Orca terminal inherits these variables, a tmux server for example. Clawd only uses them when the hosting app really is Orca (`com.stablyai.orca`).
- **Switch, then raise.** `orca terminal switch` selects the pane but doesn't bring the window forward, so Clawd activates Orca right after. The window comes up already showing the pane.

The Orca code is in `Sources/Clawd/OrcaFocuser.swift`.

**Terminal and iTerm2.** Clawd brings the app forward first, then runs a short AppleScript through `/usr/bin/osascript`. The script finds the tab (in iTerm2, the split session) whose `tty` is the `claude` process's controlling terminal, such as `/dev/ttys004`, and selects it. The tty is checked to look like `/dev/tty…` before it's put into the script. The code is in `Sources/Clawd/TerminalTabFocuser.swift`.

**Everything else.** The app comes forward, and that's all.

### 4. Bring the app forward

Clawd is a background app (`LSUIElement`), and macOS 14 and later can ignore an `activate()` call from an app that isn't active. So Clawd activates the app, and if it still isn't in front a quarter of a second later, it "opens" the running app through `NSWorkspace`, which the system always honours.

The entry point for all four steps is `SessionFocuser.focus(_:)` in `Sources/Clawd/SessionFocuser.swift`.

## Permissions

| What | When | If you say no |
|---|---|---|
| **Automation** for Terminal or iTerm2 | The first tap on a session running in that app | The app still comes forward, just not on the right tab. Change it later in **System Settings › Privacy & Security › Automation › Clawd**. |
| Accessibility | Never | Not used |
| Anything for Orca | Never | The Orca CLI talks to Orca's local runtime directly |

To be asked again, reset the Automation permission:

```bash
tccutil reset AppleEvents dev.bhavya.clawd-touchbar
```

## Limitations

- **tmux and screen.** A session inside `tmux` or `screen` has the tmux or screen server as its parent, not a terminal app, so tapping it does nothing.
- **Same directory, no session file.** If Claude Code doesn't write `~/.claude/sessions/` (older versions), two sessions in the same directory can't be told apart, and you get whichever is found first.
- **Orca chat agents.** Orca agents that run as chats rather than terminal panes have no terminal handle, so tapping them only brings Orca forward.
- **Other apps** come forward on whatever window they choose.

## Troubleshooting

Clawd logs every tap to standard output. Run it from a terminal to watch:

```bash
pkill -x Clawd; ./Clawd.app/Contents/MacOS/Clawd
```

Then tap. You'll see one of:

| Log line | Meaning |
|---|---|
| `focus Orca terminal term_… for /path` | The Orca pane was selected. |
| `focus Terminal tab /dev/ttys004 for /path` | The Terminal or iTerm2 tab was selected. |
| `focus Orca for /path` | Orca came forward, but the pane switch didn't work. See below. |
| `focus nothing (no terminal app found) for /path` | No hosting app found: a tmux or screen session, or the process has exited. |
| `tap -> no session to focus` | The tap didn't resolve to a session (empty stage, nothing asking, several sessions live). |

If Orca comes forward but the pane doesn't change, check the pieces by hand:

```bash
# Is the CLI there and the runtime reachable?
orca status

# Does the session's claude process carry the two Orca variables?
# (Filtered on purpose: its environment also holds Orca hook tokens.)
# (PID is in the session's file in ~/.claude/sessions/)
ps eww -o command= -p PID | tr ' ' '\n' | grep -E '^ORCA_(TERMINAL_HANDLE|PANE_KEY)='

# Does the handle switch on its own?
orca terminal switch --terminal term_… --json
orca terminal list --json
```
