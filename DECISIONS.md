# Decisions

## 2026-07-16 — Click-to-focus, and it outranks the toast backend
**Chosen:** Clicking a notification focuses the window the session belongs to. New `clickToFocus` config key, default `true`. When it is on and a window resolves, the popup backend is used **even if `mode` is `"toast"`**. This supersedes the 2026-07-05 auto-detect decision for the default configuration.
**Alternatives:** (a) leave the backend alone and let the feature silently not work under toasts; (b) support clicking on toasts too; (c) default `clickToFocus` to `false` so nobody's behaviour changes.
**Why:** Catching a toast's click needs a registered AppId plus a handler process alive to receive the activation; this notifier exits seconds after firing. Under (a) a toast user gets a notification that looks clickable and isn't — worse than not shipping it. (b) is a large amount of machinery for one interaction. On (c): the project's whole premise is that toasts silently vanish for many users, so the popup is already the flagship path, and a feature defaulted off is a feature nobody finds. Users who want toasts have one explicit switch.
**Measured before building, not assumed.** (1) A real `async: true` hook *can* walk its ancestry: `bash -> bash -> claude.exe -> Code.exe -> Code.exe(owns window)`. (2) `SetForegroundWindow` succeeds from the `WS_EX_NOACTIVATE` popup on a real click — foreground moved from WhatsApp to the target window — so no `AttachThreadInput` hack is needed. (3) **`MainWindowHandle` is unusable**: one `Code.exe` main process owns every VS Code window, and it returned two different windows on two runs minutes apart. Matching a window title against the payload `cwd` is therefore load-bearing, not a refinement; the obvious implementation would focus the wrong project intermittently.
**Trade-offs:** Existing toast users who upgrade get popups until they set `clickToFocus:false` — called out in the README and printed by the installer. Title matching depends on VS Code's `window.title` containing the folder name; a user who customised it away falls back to the first window of the owning process. Non-IDE terminals resolve to the terminal window, not the specific tab.
**Revisit if:** Claude Code exposes the owning window/PID in the hook payload (the ancestry walk and title matching both become unnecessary), or a toast activation path lands that doesn't need a resident listener.

---

## 2026-07-16 — Permission pings come from `PermissionRequest`, not `Notification`
**Chosen:** Register a third hook, `PermissionRequest`, to fire the permission notification, and narrow the `Notification` hook with `matcher: "idle_prompt|auth_success|agent_needs_input|elicitation_dialog"`.
**Alternatives:** (a) keep `Notification` alone and rely on its documented `permission_prompt` type; (b) hook both events unmatched and de-duplicate inside the script with a timestamp file.
**Why:** Measured, not assumed. A logging hook on both events, with a deliberately triggered permission prompt inside the VS Code extension, logged two `PermissionRequest` events and **zero** `Notification` events. The extension renders the permission dialog in its own UI and never routes it through the notification channel, so the documented `permission_prompt` type never arrives there — the tool stayed silent on the single prompt it exists to announce, until the unrelated 60-second idle notification fired. `PermissionRequest` fires in both terminal and extension. The matcher exists because in a plain terminal `permission_prompt` *does* fire, and both hooks would then pop for one prompt; an explicit type whitelist is cleaner than a timing-based debounce.
**Trade-offs:** Three hooks to merge and unmerge instead of two. The matcher is a whitelist, so a *new* notification type added upstream is silently ignored until we add it. `PermissionRequest` can allow/deny via stdout, so the notifier must never print — mitigated by `async: true` (Claude Code doesn't read an async hook's output) plus a no-stdout rule documented in the script header and covered by a test.
**Revisit if:** `Notification: permission_prompt` starts firing in the IDE extensions — then the extra hook is redundant and `Notification` alone would do.

---

## 2026-07-05 — Windows-only for v1
**Chosen:** Ship v1 as Windows-only (PowerShell + WinForms).
**Alternatives:** Cross-platform (macOS `terminal-notifier`/`osascript`, Linux `notify-send`).
**Why:** The working implementation is entirely Windows/PowerShell/WinForms. Cross-platform means separate notification backends per OS — a large, separate effort. A solid Windows v1 now beats a delayed, half-tested cross-platform v1.
**Trade-offs:** Non-Windows users can't use it yet.
**Revisit if:** There is real demand or contributors for macOS/Linux.
User decision.

---

## 2026-07-05 — Auto-detect backend (toast vs popup)
**Chosen:** At runtime, use a native Windows toast when toasts are enabled and BurntToast is available; otherwise fall back to a focus-safe popup window. Both play a soft chime.
**Alternatives:** popup-only (the original workaround), toast-only (standard).
**Why:** Toast-only silently fails for users whose Windows notifications are globally disabled (`ToastEnabled=0`) — the exact problem that motivated this tool. Popup-only ignores that most users prefer native toasts. Auto-detect serves both and degrades gracefully.
**Trade-offs:** Two code paths to maintain.
**Revisit if:** One path proves unreliable in the field.
User decision.

---

## 2026-07-05 — Procedural sound, generated at install
**Chosen:** Synthesize the chime (`gen-sound.ps1`) into `notify.wav` at install time; do not commit the wav.
**Alternatives:** Ship a prebuilt wav; use a Windows system sound.
**Why:** Keeps the repo lean, makes the sound fully tweakable via parameters, and the whole point is a *soft* sound (system sounds are harsh). Runtime falls back to a system sound if the wav is missing.
**Trade-offs:** Install must run PowerShell to synthesize; a bare file-copy without install has no custom sound.
**Revisit if:** Users want to choose from multiple bundled sounds.

---

## 2026-07-05 — Non-destructive settings.json merge
**Chosen:** The installer reads the existing `~/.claude/settings.json`, backs it up, and merges only the `Notification` + `Stop` hooks (idempotent), preserving everything else.
**Alternatives:** Overwrite settings.json from a template.
**Why:** Users' settings.json holds permissions, model, other hooks, etc. Overwriting would destroy their configuration.
**Trade-offs:** Merge logic is more complex than a template write.
**Revisit if:** Never — non-destructive is mandatory.

---

## 2026-07-05 — MIT license
**Chosen:** MIT.
**Alternatives:** Apache-2.0, GPL.
**Why:** Simplest permissive license for a small utility; maximizes adoption.
**Trade-offs:** No explicit patent grant (Apache) / no copyleft (GPL).
**Revisit if:** The project grows and needs patent protection.

---

## 2026-07-05 — Prepare locally, user pushes to GitHub
**Chosen:** Build the repo locally with `git init` + first commit; the user creates the GitHub remote and pushes.
**Alternatives:** Create + push via `gh` CLI.
**Why:** `gh` is not installed, and publishing is an outward-facing action the user should control.
**Trade-offs:** One manual step for the user.
User decision.
