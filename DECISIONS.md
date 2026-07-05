# Decisions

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
