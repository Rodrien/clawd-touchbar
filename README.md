# clawd-touchbar

A small animated mascot that lives on your Touch Bar and reacts to Claude Code. No Touch Bar? It runs from the menu bar instead.

![demo](assets/demo.gif)

Bring your old MacBook Pro's Touch Bar back to life. Clawd wakes when you start a session, thinks while Claude is reasoning, works while tools run, celebrates when they finish, and goes to sleep when the conversation ends.

## What is this?

A love letter to a piece of hardware Apple gave up on. If you have a 2016 to 2021 MacBook Pro with a Touch Bar, you've spent years watching it sit unused. Now it has a job: showing you the live state of your Claude Code session as an animated friend.

No notification spam, no window to manage. Just a small character above your keyboard, walking around, doing what you're doing, plus a tiny menu bar icon for the few times you need to tell it something.

On a Mac without a Touch Bar, or if you'd rather keep yours for other apps (uncheck **Touch Bar** in Settings), Clawd runs **menu-bar-only**: the menu bar icon shows how many sessions are waiting on you, and its menu lists every live session so you can jump straight to one.

## Install

Requirements:

- Any Mac. A 2016 to 2021 MacBook Pro with a Touch Bar gets the walking Clawds; every other Mac runs menu-bar-only
- macOS 13 (Ventura) or newer
- [Claude Code](https://claude.com/claude-code) installed

### Download

1. Download **[Clawd.dmg](../../releases/latest/download/Clawd.dmg)** from the [latest release](../../releases/latest), open it, and drag **Clawd** into **Applications**.
2. Clawd is ad-hoc signed, not notarized by Apple, so macOS blocks the first launch. Open it once, then go to **System Settings › Privacy & Security** and click **Open Anyway**. Or clear the quarantine flag from Terminal:
   ```bash
   xattr -dr com.apple.quarantine /Applications/Clawd.app
   ```

The download is a universal binary for Apple silicon and Intel Macs. Each release also has a `Clawd.zip` and a `SHA256SUMS.txt`.

### Build from source

Requires the macOS Command Line Tools (free, ~600MB): `xcode-select --install`. Then:

```bash
git clone https://github.com/b-barri/clawd-touchbar.git
cd clawd-touchbar
make
open Clawd.app
```

`make` compiles the Swift sources, bundles a tiny `.app`, and ad-hoc signs it. No Xcode, no Apple Developer Program, no 7-day expiry. The build takes about 15 seconds.

### Cutting a release

The [Build & Release](.github/workflows/release.yml) workflow runs the tests and builds the universal installer on every push and pull request. To publish one, push a version tag:

```bash
git tag v0.2.0 && git push origin v0.2.0
```

That creates a GitHub Release with `Clawd.dmg`, `Clawd.zip` and checksums attached. A tag with a suffix, like `v0.2.0-beta.1`, is published as a pre-release. To build the same installers locally, run `make dist VERSION=0.2.0 ARCHS="arm64 x86_64"` (output goes to `dist/`).

## Configure

Clawd listens on `127.0.0.1:53777` for hook events from Claude Code. The first launch shows a setup window. Click **Install Hooks** and Clawd adds itself to the 14 events below in `~/.claude/settings.json`. The same buttons live in **Settings › Hooks** (menu bar › **Settings…**), next to **Set Up by Hand…**, which reopens the setup window.

- **Your other hooks and settings are kept.** Clawd only adds, updates or removes its own entry, which it recognises by the `:53777/event` URL. That includes entries pasted by hand from an older snippet.
- **It backs up first.** Before every change, the current file is copied next to it as `settings.json.clawd-backup-<date>-<time>`.
- **It won't touch a file it can't parse.** If `settings.json` isn't valid JSON, Clawd says so and leaves it as it is.
- The file is rewritten with sorted keys and two-space indentation, so expect a reformatting diff if you keep it in a dotfiles repo. A symlinked `settings.json` stays a symlink, and the file keeps its permissions.
- The window shows whether the hooks are installed, missing on some events, or outdated. **Update Hooks** fixes the last two, and **Remove Hooks** takes Clawd's entries back out.

The full guide, including how to roll back from a backup, is in [docs/hook-installation.md](docs/hook-installation.md).

If you'd rather wire it by hand, the setup window also has the snippet with a **Copy** button. Or add this to your settings file:

```json
{
  "hooks": {
    "SessionStart":       [{ "matcher": "", "hooks": [{ "type": "command", "command": "curl -s -o /dev/null --connect-timeout 1 --max-time 2 -X POST -H 'Content-Type: application/json' --data-binary @- http://127.0.0.1:53777/event || true" }] }],
    "UserPromptSubmit":   [{ "matcher": "", "hooks": [{ "type": "command", "command": "curl -s -o /dev/null --connect-timeout 1 --max-time 2 -X POST -H 'Content-Type: application/json' --data-binary @- http://127.0.0.1:53777/event || true" }] }],
    "PreToolUse":         [{ "matcher": "", "hooks": [{ "type": "command", "command": "curl -s -o /dev/null --connect-timeout 1 --max-time 2 -X POST -H 'Content-Type: application/json' --data-binary @- http://127.0.0.1:53777/event || true" }] }],
    "PostToolUse":        [{ "matcher": "", "hooks": [{ "type": "command", "command": "curl -s -o /dev/null --connect-timeout 1 --max-time 2 -X POST -H 'Content-Type: application/json' --data-binary @- http://127.0.0.1:53777/event || true" }] }],
    "PostToolUseFailure": [{ "matcher": "", "hooks": [{ "type": "command", "command": "curl -s -o /dev/null --connect-timeout 1 --max-time 2 -X POST -H 'Content-Type: application/json' --data-binary @- http://127.0.0.1:53777/event || true" }] }],
    "PermissionRequest":  [{ "matcher": "", "hooks": [{ "type": "command", "command": "curl -s -o /dev/null --connect-timeout 1 --max-time 2 -X POST -H 'Content-Type: application/json' --data-binary @- http://127.0.0.1:53777/event || true" }] }],
    "Notification":       [{ "matcher": "", "hooks": [{ "type": "command", "command": "curl -s -o /dev/null --connect-timeout 1 --max-time 2 -X POST -H 'Content-Type: application/json' --data-binary @- http://127.0.0.1:53777/event || true" }] }],
    "Stop":               [{ "matcher": "", "hooks": [{ "type": "command", "command": "curl -s -o /dev/null --connect-timeout 1 --max-time 2 -X POST -H 'Content-Type: application/json' --data-binary @- http://127.0.0.1:53777/event || true" }] }],
    "StopFailure":        [{ "matcher": "", "hooks": [{ "type": "command", "command": "curl -s -o /dev/null --connect-timeout 1 --max-time 2 -X POST -H 'Content-Type: application/json' --data-binary @- http://127.0.0.1:53777/event || true" }] }],
    "PreCompact":         [{ "matcher": "", "hooks": [{ "type": "command", "command": "curl -s -o /dev/null --connect-timeout 1 --max-time 2 -X POST -H 'Content-Type: application/json' --data-binary @- http://127.0.0.1:53777/event || true" }] }],
    "PostCompact":        [{ "matcher": "", "hooks": [{ "type": "command", "command": "curl -s -o /dev/null --connect-timeout 1 --max-time 2 -X POST -H 'Content-Type: application/json' --data-binary @- http://127.0.0.1:53777/event || true" }] }],
    "SessionEnd":         [{ "matcher": "", "hooks": [{ "type": "command", "command": "curl -s -o /dev/null --connect-timeout 1 --max-time 2 -X POST -H 'Content-Type: application/json' --data-binary @- http://127.0.0.1:53777/event || true" }] }],
    "SubagentStart":      [{ "matcher": "", "hooks": [{ "type": "command", "command": "curl -s -o /dev/null --connect-timeout 1 --max-time 2 -X POST -H 'Content-Type: application/json' --data-binary @- http://127.0.0.1:53777/event || true" }] }],
    "SubagentStop":       [{ "matcher": "", "hooks": [{ "type": "command", "command": "curl -s -o /dev/null --connect-timeout 1 --max-time 2 -X POST -H 'Content-Type: application/json' --data-binary @- http://127.0.0.1:53777/event || true" }] }]
  }
}
```

Claude Code hot-reloads hooks. Save the file and send any prompt in a running session. Clawd should react.

If you already have hooks on some of these events (from another tool, say), add the Clawd entry as an extra matcher group alongside them. Clawd always replies with an empty body, so it never makes a permission decision or adds compaction instructions. Only `SessionStart`, `UserPromptSubmit`, `PreToolUse`, `PostToolUse`, `Notification` and `Stop` are strictly required; the rest sharpen the cues below, and Clawd falls back gracefully without them.

### Install as a Claude Code plugin

Instead of editing `settings.json`, you can install the same 14 hooks as a Claude Code plugin. This repo is also a plugin marketplace. In a Claude Code session:

```text
/plugin marketplace add Rodrien/clawd-touchbar
/plugin install clawd@clawd-touchbar
```

Or from your shell: `claude plugin marketplace add Rodrien/clawd-touchbar && claude plugin install clawd@clawd-touchbar`. Run `/reload-plugins` in any session that was already open. The plugin only carries the hooks, so you still need the Clawd app running.

**Use the plugin or the `settings.json` hooks, not both.** Claude Code runs a plugin's hooks separately from identical hooks in your settings, so with both installed every event reaches Clawd twice. Clawd drops copies that arrive within two seconds of each other, but keeping one set is cleaner: after installing the plugin, delete the Clawd entries from `~/.claude/settings.json`.

To update, run `claude plugin marketplace update clawd-touchbar`, then `claude plugin update clawd@clawd-touchbar`. To remove it, run `claude plugin uninstall clawd@clawd-touchbar`, then `claude plugin marketplace remove clawd-touchbar` if you want the marketplace gone too. The **Installed** and **Marketplaces** tabs in `/plugin` do the same from inside a session. More detail, including troubleshooting, in [`docs/claude-code-plugin.md`](docs/claude-code-plugin.md).

## What it does

Ten states, driven by Claude Code hook events:

| State | Trigger | What Clawd does |
|---|---|---|
| `waking` | `SessionStart`, `SubagentStart` | Brief alert pose. Settles into `idle` after 2 seconds. |
| `idle` | Settled, nothing pending | Chill animations: headphones, reading, bubble, conducting |
| `thinking` | `UserPromptSubmit` (no tool call yet) | Visible thought process |
| `working` | `PreToolUse` (non-blocking tools), `PreCompact` | Tool-aware sprite (see below); falls back to round-robin |
| `asking` | `PermissionRequest`, `PreToolUse` for `AskUserQuestion` / `ExitPlanMode`, or `Notification` with `permission_prompt` | Lightbulb pose. Unified "needs your response" signal. |
| `happy` | `PostToolUse` (tool succeeded), `PostCompact`, `SubagentStop` | Celebrates. Back to `idle` after 3 seconds. |
| `error` | `PostToolUseFailure`, `StopFailure`, or `Stop` with a tool call still unfinished | Downed Clawd with "ERROR". See below for where it goes next. |
| `notification` | Reserved for future non-blocking `Notification` types | Not currently triggered |
| `awaiting` | Clean `Stop` (Claude finished, your turn), or a tool call you interrupted | Attentive bubble pose. Falls through to `sleeping` after ~30 min of no events. |
| `sleeping` | Auto-fallthrough from `awaiting` after a long idle | Dozing on its feet or curled up with floating "z"s (alternates). Stays until next `SessionStart` or `UserPromptSubmit`. |

Where `error` goes next depends on what failed:

- **A tool call failed** (`PostToolUseFailure`): back to `thinking` after 3 seconds, since Claude keeps going and reacts to the failure. If you pressed Esc or rejected the call, there's no error at all; Clawd goes straight to `awaiting`.
- **The turn died on an API error** (`StopFailure`: rate limit, auth, server error): `awaiting` after 3 seconds, because the next move is yours.
- **Fallback** when `PostToolUseFailure` isn't hooked: a `Stop` that arrives while a tool call never reported back counts as a failure, then `sleeping` after 3 seconds.

Within the `working` state, the most common Claude Code tools route to specific sprites:

| Tool | Sprite | Reads as |
|---|---|---|
| `Bash` | typing | Hands on the keyboard |
| `Write`, `Edit` | building | Hammer + hard hat, making something |
| `Read` | reading | Sitting with a book |
| context compaction (`PreCompact`) | sweeping, squeezing like an accordion | Squashing the conversation down; he springs back up when it's done |
| anything else | round-robin through working pool | Typing, building, sweeping, carrying |

Clawd walks across the left half of the Touch Bar continuously, regardless of state. The Control Strip stays visible on the right. The state controls which sprite is shown; per state without a specific override, sprites round-robin through a pool so the same animation doesn't repeat in a row.

### One Clawd per session

Every live Claude Code session gets its own Clawd with its own state, so one session's tool call never masks another's. The first session keeps the classic orange; each additional one gets a different hue. Subagents (the Agent tool, forks, workflow agents) show up as smaller Clawds in their parent session's colour and leave when they hand their result back.

A Clawd appears on the first event its session sends, so sessions already running when you launch the app get one too. It leaves on `SessionEnd`, or after 45 minutes of silence (10 for subagents), since a closed terminal never says goodbye. When nothing is live, a single sleeping Clawd keeps the stage company.

### Tap to jump

Tap a Clawd to bring its session's terminal to the front. Tap an empty part of the stage to jump to whichever session needs you most: one asking for input first, then one that just failed, then one that just finished. With only one session running, any tap goes to it. The full guide, with how it works and troubleshooting, is in [docs/tap-to-jump.md](docs/tap-to-jump.md).

Clawd finds the session's `claude` process by its session id (Claude Code records each running process in `~/.claude/sessions/`), or by working directory if that fails. It then walks up the process's parents to the app hosting it (Terminal, iTerm2, Ghostty, VS Code, Cursor, Orca, ...) and brings that app forward. Where the app allows, it goes further:

| App | Lands on | How |
|---|---|---|
| Orca | The session's worktree, tab and pane | Orca puts a terminal handle in each terminal's environment; Clawd passes it to `orca terminal switch`. Needs the `orca` CLI, which ships inside Orca.app. |
| Terminal, iTerm2 | The session's window and tab (and split, in iTerm2) | AppleScript picks the tab whose tty is the session's. The first time, macOS asks whether Clawd may control the app. If you say no, Clawd just brings the app forward; to change your mind later, go to System Settings › Privacy & Security › Automation. |
| Anything else | The app | Brings the app forward. Which window or tab you land on is up to the app. |

No Accessibility permission is needed. Limitations:

- Sessions inside `tmux` or `screen` can't be traced back to a terminal app, so tapping them does nothing.
- If Clawd can't find the session's process by id (say, an older Claude Code that doesn't record it), two sessions in the same directory can't be told apart, and you get whichever it finds first.

### Menu bar

A small Clawd outline sits in the menu bar. While sessions are waiting on you (a permission prompt, a question, a plan to approve), it turns into the full-colour orange Clawd with a count next to it. Click it for:

| Item | What it does |
|---|---|
| Live sessions | One row per session: project folder, what it's doing, and how many subagents it has running. The dot matches its Clawd's colour on the Touch Bar; sessions waiting on you are in bold. Click a row to jump to its terminal, same as tapping its Clawd. |
| **Settings…** (⌘,) | Opens the Settings window. See [Settings](#settings). |
| **Quit Clawd** (⌘Q) | Quits and gives the Touch Bar back. |

### Settings

**Settings…** in the menu bar (⌘, while the menu is open) opens a Settings window with one tab per area. Every change takes effect immediately and is remembered across launches; there's nothing to apply.

| Tab | What's there |
|---|---|
| **General** | **Show Clawd on:** check **Touch Bar**, **Menu bar**, or both. At least one stays on: whichever is the only one checked is locked. Unchecking Menu bar hides the menu bar icon; to get back to Settings, open Clawd again from Applications or Spotlight. Turning the Touch Bar back on brings every live session's Clawd with it. To hand the Touch Bar back for just a moment, tap Clawd's logo in the Control Strip instead. On a Mac without a Touch Bar, the menu bar is the only option. **Startup:** **Launch Clawd at login**; macOS may ask you to approve it in System Settings › General › Login Items. |
| **Desktop Pet** | **Placement:** **Off**, **Along the Dock** or **Beside the Dock**, and a **Size** from Extra Small (Touch Bar size, ~15 pt) to Extra Large (~60 pt). See [Desktop pet](#desktop-pet). Independent of the Touch Bar setting, so you can have both. |
| **Appearance** | **Seasonal Clawds:** a Santa hat in December, and something else to wear for four other occasions; the caption says what's on now or what's next. On by default; uncheck it to keep Clawds as they are all year. **Mix all outfits, all year** gives each Clawd a random one instead, whatever the date. Off by default. See [Seasonal Clawds](#seasonal-clawds). **Playful Clawds:** idle Clawds high-five when they meet. On by default. See [Playful Clawds](#playful-clawds). |
| **Hooks** | Whether Clawd's hooks are installed, with **Install / Update / Remove Hooks**, and **Set Up by Hand…** for the snippet. See [Configure](#configure). |
| **Advanced** | **Demo mode** cycles every Clawd through all ten states, two seconds each. Handy for recording or checking sprites. Same as launching with `CLAWD_DEMO_CYCLE=1`. Needs Clawds on the Touch Bar or the desktop. |

### Desktop pet

Any Mac can also have its Clawds walk along the bottom of the screen, next to the Dock. Pick a placement and a size in **Settings › Desktop Pet** (menu bar › **Settings…**); both take effect immediately and are remembered. It's off by default.

- **Along the Dock:** Clawds walk the full width of the screen, standing on top of the Dock. When the Dock autohides or sits on the left or right, they walk on the bottom edge of the screen.
- **Beside the Dock:** Clawds stay in the empty space left and right of a bottom Dock and never cover its icons. With no Dock at the bottom, they walk the bottom edge.

They are the same Clawds as on the Touch Bar: one per session, smaller ones for subagents, same colours and states, and a single sleeping Clawd when nothing is live. Sleeping Clawds stay put. Click a Clawd to jump to its session's terminal; clicks anywhere else go straight through to whatever is underneath. Drag a Clawd to pick it up and let go to throw it: it bounces off the floor and the screen's edges, then walks back to its spot. Clawds hide while an app is full screen.

Clawd can't read the Dock's exact width without Accessibility access, so Beside the Dock estimates it from your Dock settings and errs on the wide side. More in [docs/desktop-pet.md](docs/desktop-pet.md).

### Seasonal Clawds

Every Clawd dresses up for the season: on the Touch Bar, on the desktop pet, subagents too.

| Outfit | When |
|---|---|
| Heart | Valentine's Day, February 10 to 14 |
| Green top hat | St. Patrick's Day, March 15 to 17 |
| Party hat | Clawd's birthday, May 30 and 31 |
| Witch hat | Halloween, October 24 to 31 |
| Santa hat | The holidays, December 1 to January 6 |

An outfit keeps its own colours whatever colour the session's Clawd is, and follows him through every animation, from bouncing to lying flat asleep. Can't wait for Halloween? Check **Mix all outfits, all year** and each Clawd wears one picked at random, whatever the date. Turn dressing up off any time in **Settings › Appearance › Seasonal Clawds** (menu bar › **Settings…**); it takes effect immediately and is remembered. How it works, and how to try an outfit out of season, is in [docs/seasonal-clawds.md](docs/seasonal-clawds.md).

### Playful Clawds

Two Clawds that are idle or waiting for you and walk into each other stop for a high-five, jump together, then head off the way they came. Each one waits 30 seconds before the next. Busy Clawds (thinking, working, asking, error) walk past each other, so you can always read what a session is doing. This works on the Touch Bar and the desktop pet. Turn it off in **Settings › Appearance › Playful Clawds**.

On the desktop you can also pick a Clawd up and throw it (see [Desktop pet](#desktop-pet)). The session's state still updates while Clawd is in the air and shows when he lands. More in [docs/playful-clawds.md](docs/playful-clawds.md).

## Known limitations

Read these before installing. They're real and they will affect you.

**Touch Bar takeover.** Clawd uses the same private framework Pock and MTMR use to draw its character. While Clawd is running, other apps cannot show their own Touch Bar items in the app region. You will lose Safari tabs, the Xcode debugger strip, Mail's reply shortcuts, QuickType suggestions, and any other contextual Touch Bar items. The Control Strip on the right (brightness, volume, mute) stays visible. Tap Clawd's logo in the Control Strip to hand the app region back for a while (Clawd keeps tracking sessions, and the logo dims); tap it again to bring Clawd back. To give the Touch Bar up for good, uncheck **Touch Bar** in **Settings › General**.

**macOS Tahoe `ControlStrip` regression.** On some macOS versions the `ControlStrip` daemon can crash, taking Clawd's anchor with it. Clawd cannot recover from a daemon crash. Run `killall ControlStrip` in Terminal to restart it.

**Crowded stage.** Each session and subagent adds a Clawd to a 600pt stage. Past five or six they start to overlap, and tapping picks whichever is closest to your finger.

**Tested hardware.** One Touch Bar machine: a 13-inch M1 MacBook Pro (2020). Menu-bar-only mode was tested on that same machine by launching with `CLAWD_SIMULATE_NO_TOUCHBAR=1`, which makes Clawd behave as if there were no Touch Bar. The DFRFoundation private API has shipped on every Touch Bar Mac since 2016 and on every macOS since 10.12, so other Touch Bar MBPs should work, but they're untested. Open an issue if your machine breaks.

**No tests on CommandLineTools-only installs.** XCTest only ships with full Xcode. The test suite (221 cases across hook parsing and duplicate filtering, state machine, the per-session registry, the menu bar summary, display-mode switching, onboarding snippets and hook installation, tap-to-jump session lookup, sprite frame decoding and caching, seasonal outfits, and the desktop pet's Dock geometry, walking and hit-testing) is gated on `canImport(XCTest)` and skips silently otherwise. Install Xcode, then `swift test`, to run them.

## Why is this a thing

The Touch Bar was Apple's most-ridiculed hardware decision of the last decade. It got removed from the MacBook Pro lineup in 2021, then orphaned in software. The hardware still works. Most apps stopped supporting it years ago.

Claude Code is the first tool in a while that genuinely needs an ambient state display. State changes constantly during a session: thinking, running tools, waiting for permission, finishing. A widget that lived in your menu bar would feel like another notification source. A widget on the Touch Bar, an inch above your keyboard, feels like a pet.

So here's a pet.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md) for how to build and test Clawd, name branches and open a pull request.

## Credits

- **[@rullerzhou-afk](https://github.com/rullerzhou-afk)** for [clawd-on-desk](https://github.com/rullerzhou-afk/clawd-on-desk), the sprite source. See [`NOTICE.md`](NOTICE.md) for per-sprite attribution.
- **[Pock](https://github.com/pigigaldi/Pock)** and **[MTMR](https://github.com/Toxblh/MTMR)**, the prior art for using DFRFoundation as a third-party app.
- **[avatsaev/touchbar_nyancat](https://github.com/avatsaev/touchbar_nyancat)** for the modal Touch Bar walking-animation pattern.
- **Anthropic**, for Claude Code, and for the Clawd character that the community made into a mascot. This project is not affiliated with or endorsed by Anthropic.

## License

[AGPL-3.0](LICENSE), inherited from the sprite source. See [`NOTICE.md`](NOTICE.md) for the full attribution chain.
