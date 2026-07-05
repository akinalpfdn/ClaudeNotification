# Phase 01 — Core Notification Engine
Status: ACTIVE

## Goal
A self-contained runtime script that shows a Claude Code notification via an auto-detected backend (native toast if enabled, otherwise a focus-safe popup) and plays a soft procedural chime — never throwing into the hook.

## Tasks
- [x] `claude-notify.ps1`: resolve message from `-Message` param or hook JSON on stdin
- [x] Backend detection: `auto` (ToastEnabled + BurntToast) / `toast` / `popup`
- [x] Focus-safe WinForms popup (WS_EX_NOACTIVATE), bottom-right, auto-close, configurable accent + duration
- [x] Toast path via BurntToast (`-Silent`, so the custom chime isn't doubled)
- [x] `gen-sound.ps1`: parametric procedural chime → `notify.wav`
- [x] Sound playback with `SystemSounds` fallback when the wav is missing
- [x] `config.json` (mode / sound / duration / accent / title) read by the engine, params override
- [x] Windows PowerShell 5.1 compatible (hooks run under `powershell`, not `pwsh`)

## Acceptance Criteria
- Piped hook JSON shows the popup on a toasts-disabled machine and plays the chime
- No unhandled errors when BurntToast or notify.wav are absent
- `-Mode toast` / `-Mode popup` override the config
- Popup never steals focus from a fullscreen app

## Decisions Made This Phase
(append as you go)
