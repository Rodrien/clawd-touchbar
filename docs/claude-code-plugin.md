---
aliases:
  - Claude Code plugin
  - Clawd plugin
  - Plugin marketplace
tags:
  - setup
  - hooks
  - claude-code
---

# Claude Code plugin

Clawd reacts to Claude Code through 14 hooks. Each hook pipes the event JSON to `curl`, which POSTs it to Clawd's listener on `127.0.0.1:53777`. You can install those hooks in one of two ways:

- **As a Claude Code plugin** (this note). Claude Code manages the hooks for you, and you add or remove them with `/plugin` commands.
- **In `~/.claude/settings.json`**, by pasting the snippet from Clawd's setup window or the README's [Configure](../README.md#configure) section.

Pick one. See [Use the plugin or settings.json, not both](#use-the-plugin-or-settingsjson-not-both).

The plugin contains only the hooks. You still need the Clawd app installed and running.

## Install

In a Claude Code session:

```text
/plugin marketplace add Rodrien/clawd-touchbar
/plugin install clawd@clawd-touchbar
```

The first command registers this repository as a marketplace named `clawd-touchbar`. The second installs the `clawd` plugin from it, at user scope, so it applies to every project on this Mac.

The same from your shell, without a session:

```bash
claude plugin marketplace add Rodrien/clawd-touchbar
claude plugin install clawd@clawd-touchbar
```

On Claude Code 2.1.275 or later you can do both in one step: `/plugin install clawd --marketplace Rodrien/clawd-touchbar`.

Sessions you start afterwards pick the hooks up. In a session that was already open, run `/reload-plugins`.

To confirm it worked, run `claude plugin details clawd`. The `Component inventory` should list `Hooks (14)`. Then send a prompt in any session and watch Clawd react.

## Update

The plugin is versioned in `plugins/clawd/.claude-plugin/plugin.json`. Auto-update is off by default for third-party marketplaces, so update by hand:

```bash
claude plugin marketplace update clawd-touchbar
claude plugin update clawd@clawd-touchbar
```

Or, in a session, open `/plugin`, go to **Marketplaces**, select `clawd-touchbar` and choose **Update marketplace**. The same menu has a toggle to turn auto-update on.

The hooks rarely change, so you rarely need to do this. Updating the Clawd app does not require updating the plugin.

## Uninstall

```bash
claude plugin uninstall clawd@clawd-touchbar
claude plugin marketplace remove clawd-touchbar   # optional: forget the marketplace too
```

Removing the marketplace also uninstalls any plugin you installed from it. In a session, the **Installed** tab in `/plugin` has the same **Disable** and **Uninstall** actions. Disabling keeps the plugin installed but stops its hooks.

If you uninstall the plugin and still want Clawd to work, add the hooks to `settings.json` instead.

## Use the plugin or settings.json, not both

Claude Code merges identical hooks across its settings files, so pasting the snippet into both `~/.claude/settings.json` and a project's `.claude/settings.json` still runs it once. It does not merge a plugin's hooks with settings hooks. With the plugin and the settings snippet both installed, every event runs `curl` twice and reaches Clawd twice.

Clawd copes with this: its listener drops an event whose JSON body matches one it received in the last two seconds. Copies from duplicate hooks arrive a few milliseconds apart, and real repeated events always differ in some field (`tool_use_id`, `prompt`, `agent_id`, ...), so nothing real is lost. Without that filter the damage was small but real:

- A `Stop` that arrives while a tool is still pending means the tool failed, and Clawd shows the error pose. The second copy of that `Stop` found nothing pending and switched Clawd straight to the "your turn" pose, so the error flashed for a few milliseconds.
- Every repeated event re-ran the sprite cross-fade and advanced the per-state sprite rotation twice, so states with two sprites always showed the same one.

Still, two `curl` processes per event is wasted work. After installing the plugin, take the Clawd entries out of `~/.claude/settings.json`: click **Remove Hooks** in the setup window, or delete by hand every hook whose command posts to `http://127.0.0.1:53777/event`, leaving any other hooks alone. Going the other way, if you prefer `settings.json`, uninstall the plugin.

### The setup window

Clawd's **Settings › Hooks** tab (and the setup window) is the settings route: its **Install Hooks** button writes the hooks into `settings.json`, and it also shows the snippet. It reads `enabledPlugins` in `~/.claude/settings.json`, so it knows when this plugin is enabled. It then says there's nothing to install, asks before installing the settings hooks anyway, and suggests **Remove Hooks** if both are present. See [Hook installation](hook-installation.md). The window's "Waiting…" indicator turns to "Connected!" on the first hook event of either kind, so you can still use it to check the plugin works.

## What the hook runs

Every one of the 14 events (`SessionStart`, `UserPromptSubmit`, `PreToolUse`, `PostToolUse`, `Notification`, `Stop`, `SessionEnd`, `SubagentStart`, `SubagentStop`, `PostToolUseFailure`, `StopFailure`, `PermissionRequest`, `PreCompact`, `PostCompact`) has one matcher group with an empty matcher and this command:

```sh
curl -s -o /dev/null --connect-timeout 1 --max-time 2 -X POST -H 'Content-Type: application/json' --data-binary @- http://127.0.0.1:53777/event || true
```

It's the same command the setup window and the README snippet use. Its flags keep the hook silent and fast when Clawd isn't there:

| Flag | Why |
|---|---|
| `--connect-timeout 1` | A loopback connection succeeds or is refused at once, so one second only matters in odd cases, such as a full listen queue. |
| `--max-time 2` | Caps the whole request. Without it, a Clawd that accepts the connection but never answers would hold the hook open until Claude Code's 600-second hook timeout, and `PreToolUse` hooks block the tool call while they run. Clawd normally answers in a few milliseconds. |
| `-o /dev/null` | On `SessionStart` and `UserPromptSubmit`, whatever a hook prints is added to Claude's context. Clawd replies with an empty body, but if some other program held port 53777 and answered with text, that text would reach Claude. |
| `\|\| true` | When Clawd isn't running, curl exits with code 7. Claude Code treats a non-zero exit as a hook error and may show a "hook failed" notice. With `\|\| true` the hook always exits 0. |

The hooks run synchronously, not with `async: true`, so Clawd sees events in the order they happen. With the timeouts above, a missing or stuck Clawd costs each event at most two seconds, and usually nothing.

The command never prints anything, and Clawd's reply is always empty, so the hooks never approve, block, or change anything in Claude Code.

## Troubleshooting

**Clawd doesn't react.** Check the pieces in order:

1. Clawd is running and listening: `lsof -nP -iTCP:53777 -sTCP:LISTEN` should list `Clawd`.
2. The plugin is installed and enabled: `claude plugin list` shows `clawd@clawd-touchbar` with `Status: ✔ enabled`.
3. The session has loaded it: run `/reload-plugins`, or start a new session.
4. Clawd receives events: send one by hand. Clawd should play its wake-up animation.
   ```bash
   echo '{"session_id":"manual-test","hook_event_name":"SessionStart"}' \
     | curl -s -X POST -H 'Content-Type: application/json' --data-binary @- http://127.0.0.1:53777/event
   ```
   That adds a test Clawd. Send the same with `"hook_event_name":"SessionEnd"` to remove it.
5. Open `/plugin` and check the **Errors** tab for a load error.

**`/plugin marketplace add` fails to clone.** For `owner/repo` sources, Claude Code tries SSH first when your GitHub SSH key works. The repository is public, so HTTPS is enough: set `CLAUDE_CODE_PLUGIN_PREFER_HTTPS=1` in your environment and try again.

**Events arrive twice.** Run Clawd from a terminal to see its log: `/Applications/Clawd.app/Contents/MacOS/Clawd`. A line like `clawd-touchbar: dropped duplicate PreToolUse` means the hooks are installed twice. Remove one set, as described in [Use the plugin or settings.json, not both](#use-the-plugin-or-settingsjson-not-both). A third copy, from a different settings snippet or a second plugin, would also be dropped, since the filter compares bodies, not counts.

**Claude Code seems slow while Clawd is stuck.** Each hook gives up after two seconds. If Clawd hangs, quit it from the menu bar or with `killall Clawd`. Once nothing listens on the port, the hooks fail at once.

**An update doesn't arrive.** Claude Code only installs a new copy when the plugin's `version` changes. If the repository changed but `plugin.json` still has the same version, `claude plugin update` reports that you're on the latest version. That is a maintainer issue; see below.

## For maintainers

The files:

```text
.claude-plugin/marketplace.json        marketplace "clawd-touchbar", one entry
plugins/clawd/.claude-plugin/plugin.json   plugin "clawd", holds the version
plugins/clawd/hooks/hooks.json         the 14 hooks
```

The plugin sits in `plugins/clawd/` rather than at the repository root so that installing it copies three small files into the plugin cache, not the Swift sources and sprites.

- **Versioning.** The version lives only in `plugin.json`. Don't also set it in the marketplace entry: `plugin.json` wins without warning and the validator flags the mismatch. Bump it whenever `hooks.json` changes, or users keep their cached copy. The plugin version is separate from the app version in `Info.plist`.
- **Keep the event list in sync** with `OnboardingWindow.handledEvents` and the README snippet when hooks are added or removed.
- **Validate** after every edit: `claude plugin validate --strict .` checks the marketplace and the plugin it lists, and `claude plugin validate --strict plugins/clawd` checks the plugin alone.
- **Test locally** without touching your own config by pointing Claude Code at a throwaway config directory:
  ```bash
  T=$(mktemp -d)
  HOME=$T CLAUDE_CONFIG_DIR=$T/.claude claude plugin marketplace add "$PWD"
  HOME=$T CLAUDE_CONFIG_DIR=$T/.claude claude plugin install clawd@clawd-touchbar
  HOME=$T CLAUDE_CONFIG_DIR=$T/.claude claude plugin details clawd
  ```
