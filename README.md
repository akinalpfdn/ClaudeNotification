<div align="center">

# 🔔 ClaudeNotification

**Stop babysitting your Claude Code runs.**
Get a soft chime and a clean popup the moment Claude needs your input, asks for permission, or finishes a task — so you can walk away and get pulled back *exactly* when it matters.

![Platform](https://img.shields.io/badge/platform-Windows%2010%2F11-0078D6?logo=windows&logoColor=white)
![Platform](https://img.shields.io/badge/platform-macOS%2013%2B-000000?logo=apple&logoColor=white)
![PowerShell](https://img.shields.io/badge/PowerShell-5.1%2B-5391FE?logo=powershell&logoColor=white)
![For Claude Code](https://img.shields.io/badge/for-Claude%20Code-D97757)
![License](https://img.shields.io/badge/license-MIT-3DA639)
![Stars](https://img.shields.io/github/stars/akinalpfdn/ClaudeNotification?style=flat&logo=github)

</div>

---

Claude Code can already notify you… **if** Windows toasts are enabled. Turn Windows notifications off — like a lot of people do — and every toast silently vanishes. You go make coffee, come back twenty minutes later, and Claude has been sitting there waiting for a single yes/no the whole time.

**ClaudeNotification fixes that.** It checks whether toasts actually work and, when they don't, falls back to a lightweight popup window that shows up *no matter what your Windows settings say* — with a soft, synthesized chime so you hear it even when you're heads-down in something else.

<!-- ▶ Add a short demo gif here — it sells this better than any paragraph:  ![demo](docs/demo.gif) -->

## ✨ Features

- 🏷️ **Tells you which Claude** — running three at once? The notification is titled with that chat's name, not a generic "Claude Code".
- 🖱️ **Click it to jump back** — clicking the notification brings the exact window this Claude session is running in back to the front. The right one, even with several VS Code windows open. ([caveat](#-click-to-focus-and-toasts))
- 🧠 **Smart backend** — native Windows toast when it works, a focus-safe popup when it doesn't. Decided automatically at runtime.
- 🎯 **Never steals focus** — appears top-most in the corner without yanking you out of a fullscreen video or game.
- 🎵 **Soft procedural chime** — a gentle two-note sine tone, synthesized from scratch (no harsh system beep). Reshape the pitch, volume, and tail in one line.
- 🔔 **Three triggers** — *"needs permission"*, *"waiting for your input"*, and *"finished the turn."*
- 🗣️ **Says what it wants** — permission pings name the actual call: *"Needs permission: Bash — npm test"*, not a generic nag.
- 🛟 **Non-destructive installer** — merges into your existing `settings.json` without touching anything else, backs it up first, and is safe to re-run.
- 🧹 **One-command uninstall.**

## 🚀 Quick start

```powershell
git clone https://github.com/akinalpfdn/ClaudeNotification.git
cd ClaudeNotification
powershell -ExecutionPolicy Bypass -File .\install.ps1
```

On macOS:

```sh
git clone https://github.com/akinalpfdn/ClaudeNotification.git
cd ClaudeNotification
./install.sh
```

Restart Claude Code (or open `/hooks` once) so the hooks load — you'll get a test ping right away. That's it.

### Already have it installed? Just re-run it

```powershell
git pull
powershell -ExecutionPolicy Bypass -File .\install.ps1
```

There's no separate update script — `install.ps1` *is* the updater. It replaces its own hooks rather than stacking new ones (so you can't end up with double popups), adds any hook a new version introduces, and leaves your `config.json` and your custom `notify.wav` alone. Your `settings.json` is backed up first, and everything in it that isn't ours is untouched.

### Install options

| Command | Effect |
|---------|--------|
| `install.ps1` | Install / update (idempotent) |
| `install.ps1 -Mode toast` | Force a backend: `auto` (default), `toast`, or `popup` |
| `install.ps1 -NoSound` | Install without the chime |
| `install.ps1 -Force` | Also flip `disableAllHooks: true` → `false` if it's set |
| `install.ps1 -Uninstall` | Remove the hooks and installed files |

## ⚙️ Configuration

The installer drops a `config.json` in `~/.claude/claude-notification/`. Edit it any time — re-running the installer preserves whatever you changed. (To reset a value to its default, delete the key; to reset everything, delete the file and re-run.)

| Key | Default | Meaning |
|-----|---------|---------|
| `mode` | `"auto"` | `auto` \| `toast` \| `popup` |
| `sound` | `true` | Play the chime |
| `durationSeconds` | `4.5` | How long the popup stays on screen |
| `accentColor` | `"#40C4FF"` | Popup accent bar + title color |
| `title` | `"Claude Code"` | Notification title — used only when `sessionInTitle` is off or no session name is found |
| `sessionInTitle` | `true` | Title the notification with the chat's name instead of a static string |
| `clickToFocus` | `true` | Click the notification to focus the session's window. **Forces the popup backend** — see below |

### 🏷️ Which Claude is that?

Run three Claudes at once and "Task done" tells you nothing. With `sessionInTitle` on (the default) the notification is titled with the chat's own name instead:

```
Fix notification system for manual edits and permissions
Needs permission: Bash — npm test
```

The name comes from the chat title Claude generates for the session, read out of the transcript the hook payload points at. Before Claude has named a new chat, the project folder is used instead. Set `sessionInTitle: false` to go back to a static `title`.

Not taken from the IDE window title, deliberately: that's truncated, and it actually tracks the *active editor tab* — open a `.ts` file and the window title becomes that filename, so notifications would start naming the wrong thing.

### 🖱️ Click-to-focus and toasts

**`clickToFocus` overrides `mode`, including an explicit `"mode": "toast"`.** With it on you always get the popup.

That's not laziness — a toast's click can only be caught by a registered AppId with a handler process still alive to receive it, and this notifier exits a few seconds after it fires. A toast would silently drop the feature and leave you clicking a notification that does nothing. Forcing the popup is the honest option.

**So: if you want native toasts, set `"clickToFocus": false`.** You keep the chime and the toast, you just lose the click.

> **Upgrading from a version before this?** `clickToFocus` defaults to `true`, so if you were getting toasts you'll now get popups instead. Set `"clickToFocus": false` in `config.json` to get your toasts back.

How it finds the right window: the notifier walks its own process ancestry (it's a child of `claude.exe`, which is a child of your terminal or IDE) up to the first ancestor that owns a window, then matches a window title against the `cwd` in the hook payload. The title match matters more than it sounds — one `Code.exe` process owns *every* VS Code window, so the obvious `MainWindowHandle` shortcut returns an arbitrary one of them and will happily focus the wrong project.

**How well it works depends on where you run Claude:**

| Where | What you get |
|-------|--------------|
| **VS Code / JetBrains** | Exact. The window title carries the workspace name, so the right window is picked even with several open. |
| **Windows Terminal** | The window is focused, but not a specific **tab** — and its title is usually just `powershell`, so there's no project name to match on. With one terminal window that's fine; with several, it focuses the first one it finds, which may be the wrong one. |

The terminal gap isn't an oversight: Windows Terminal runs your shell over ConPTY, so `GetConsoleWindow()` hands back a hidden pseudo-console rather than the real window, and there's no public API to activate a particular tab. Getting pulled back to the terminal window is the best available answer.

### 🎚️ Make the sound yours

The chime is generated by `gen-sound.ps1` — re-run it with different parameters to reshape it. Your `notify.wav` is never regenerated behind your back; delete it and re-run the installer to get the default back:

```powershell
# softer, lower, longer tail
powershell -File "$env:USERPROFILE\.claude\claude-notification\gen-sound.ps1" -Amp 0.12 -Freq1 440 -Freq2 587 -Decay 2.5
```

| Param | Meaning |
|-------|---------|
| `-Amp` | Loudness (0–1); lower = softer |
| `-Freq1` / `-Freq2` | The two note pitches (Hz) |
| `-Decay` | Higher = shorter, tighter tail |

## 🛠️ How it works

ClaudeNotification registers three [Claude Code hooks](https://code.claude.com/docs/en/hooks) in `~/.claude/settings.json`:

| Hook | Fires when |
|------|-----------|
| **`PermissionRequest`** | Claude asks permission for a tool call |
| **`Notification`** | Claude is idle waiting for input (matched to `idle_prompt\|auth_success\|agent_needs_input\|elicitation_dialog`) |
| **`Stop`** | Claude finishes a turn |

All three call `claude-notify.ps1`, which reads the hook's JSON payload, decides toast vs popup, plays the chime, and shows the alert. Hooks run `async` so they never block your session, and every error is swallowed so a hook can't break Claude Code.

### Why permission uses its own hook

`Notification` advertises a `permission_prompt` type, so the obvious wiring is to hang everything off `Notification` alone. **Don't** — inside the VS Code / JetBrains extensions that event never arrives. The extension draws the permission dialog in its own UI and it never reaches the notification channel, so a `Notification`-only setup goes quiet on exactly the prompt you most need to hear, and you only find out 60 seconds later when the *idle* notification finally fires.

`PermissionRequest` fires in both the terminal and the extensions, so it owns the permission ping. `Notification` is then matched down to the non-permission types, which keeps a plain terminal — where `permission_prompt` *does* fire — from showing two popups for one prompt.

`PermissionRequest` can also *decide* a permission by writing JSON to stdout. `claude-notify.ps1` never writes to stdout, and the hook is registered `async` (whose output Claude Code doesn't read at all), so it can only ever observe your prompts — never answer them for you.

## 🧹 Uninstall

```powershell
powershell -ExecutionPolicy Bypass -File .\install.ps1 -Uninstall
```

```sh
./install.sh --uninstall     # macOS
```

Removes **only** our hooks (leaving the rest of your settings untouched) and deletes the installed folder.

## 🩺 Troubleshooting

**No notification at all?**
1. Restart Claude Code — hooks load at startup, and a *new chat does not reload them.* Or open `/hooks` once.
2. Make sure `disableAllHooks` isn't `true` in `~/.claude/settings.json` (re-run install with `-Force` to fix).
3. In `/hooks`, confirm `PermissionRequest`, `Notification` and `Stop` each list a hook.

**Everything pings except permission prompts?** You're on a version installed before `PermissionRequest` was wired up — re-run `install.ps1` (it's idempotent and will replace the old hooks). Then open `/hooks` and check that **`PermissionRequest` is actually listed**: it's a newer Claude Code hook event, and if your Claude Code is old enough not to know it, the entry sits in `settings.json` doing nothing. Update Claude Code in that case.

**Permission prompts never fire because nothing ever asks** — check your permission mode. In `acceptEdits` mode Edit/Write are auto-approved and never prompt at all; in `bypassPermissions` nothing prompts. That's a permission-mode question, not a notification bug: run `/permissions` to see where you are.

**The "Task done" popup fires on every turn** — that's by design (`Stop` fires whenever Claude finishes). To silence just that one, delete the `Stop` block from your `settings.json` `hooks` section; the input/permission ping keeps working.

**Only the toast fails** — your Windows toasts are off. Set `"mode": "popup"` in `config.json` and you'll always get the popup.

**I set `"mode": "toast"` but keep getting popups** — that's `clickToFocus` winning, by design. Set `"clickToFocus": false`. See [above](#-click-to-focus-and-toasts).

**Clicking does nothing / focuses the wrong window** — the notifier matches a window title against the payload's `cwd`. If you've customised VS Code's `window.title` so it no longer contains the folder name, there's nothing to match on and it falls back to the first window it finds. Restoring `${rootName}` in `window.title` fixes it. In a terminal there's no project name in the title to begin with — see the [table above](#-click-to-focus-and-toasts).

## 🍎 macOS

Same idea, native tooling: `install.sh`, plain bash, AppleScript. Nothing to install
beyond `jq` — no Homebrew packages, no menu-bar helper.

Works in **Terminal.app**, Ghostty, iTerm2 and WezTerm.

### What you get

- **A chime and a notification** the moment Claude needs permission, goes idle, or
  finishes a turn — the same three triggers as the Windows build.
- **Titled with the session**, taken from the terminal tab's own title, so with
  several Claudes running you can see at a glance which one wants you. Running
  three? The notification says which.
- **The right tab is already open when you get back.** The session's tab is
  selected the moment the notification fires, in the background, without pulling
  focus. Switch to your terminal and you are where the notification came from.
- **Quiet while you are watching.** Nothing fires while the terminal is
  frontmost — otherwise the Stop hook chimes after every single turn.

### Configuration

`install.sh` drops `config.macos.json` in `~/.claude/claude-notification/`.
Re-running the installer keeps whatever you changed.

| Key | Default | Meaning |
|-----|---------|---------|
| `sound` | `true` | Play a chime |
| `soundFile` | `/System/Library/Sounds/Glass.aiff` | Any file `afplay` can read; 14 come with macOS |
| `title` | `"Claude"` | Notification title prefix |
| `sessionInTitle` | `true` | Append the tab title so you can tell sessions apart |
| `onlyWhenUnfocused` | `true` | Stay quiet while the terminal is frontmost |
| `focusTabOnNotify` | `true` | Select the session's tab when notifying |

### Install options

| Command | Effect |
|---------|--------|
| `./install.sh` | Install / update (idempotent) |
| `./install.sh --no-sound` | Install without the chime |
| `./install.sh --force` | Also flip `disableAllHooks: true` → `false` if it's set |
| `./install.sh --uninstall` | Remove the hooks and installed files |

### How the tab is identified

Terminal.app, iTerm2 and WezTerm expose each tab's tty, so the session's tty
matches it directly — no bookkeeping, and it survives a restart. Ghostty's tab
object has no tty, so its tab is noted on `UserPromptSubmit` instead: the moment
you submit a prompt, the tab you typed into is the selected one.

Anything else still gets the chime and the notification; only the tab step is
skipped.

### Notes

Notifications are posted by a tiny agent bundle (`~/Applications/ClaudeNotification.app`,
built by the installer) rather than through `osascript`, so they are attributed to
this tool instead of Script Editor.

Getting to the right tab is handled by selecting it up front rather than by the
notification's click. On macOS 26 a notification click cannot run code:
`NSUserNotification`, which every CLI notifier still builds on, no longer delivers
its callbacks. Selecting ahead of time is reliable and needs no permissions.

Verified on macOS 26.5.1 with Terminal.app and Ghostty. The iTerm2 and WezTerm
adapters are written against their documented APIs but were not exercised — they
fail closed, so a wrong guess costs the tab step and nothing else.

## 🌍 Linux?

Not yet. **PRs appreciated** — see [DECISIONS.md](DECISIONS.md) for the rationale.

## 💛 Contributing

Found a bug, want a new sound preset, or a `-NoStop` flag? Open an issue or a PR. If this saved you from staring at an idle terminal, a ⭐ helps others find it.

## 📄 License

[MIT](LICENSE) © 2026 [akinalpfdn](https://github.com/akinalpfdn)
