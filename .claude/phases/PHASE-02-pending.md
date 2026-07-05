# Phase 02 — Installer & Settings Integration
Status: PENDING

## Goal
One command installs/uninstalls the tool: lays down the scripts + sound and non-destructively wires the Notification + Stop hooks into `~/.claude/settings.json`.

## Tasks
- [ ] `install.ps1`: copy scripts to `~/.claude/claude-notification/`, generate `notify.wav`
- [ ] Non-destructive JSON merge of `Notification` + `Stop` hooks (idempotent; backup settings.json first)
- [ ] Detect `disableAllHooks: true` and warn loudly; require `-Force` to flip it
- [ ] `-Uninstall`: remove our hooks + installed files, leave the rest of settings.json intact
- [ ] Clear post-install message (restart Claude Code / open `/hooks` to load)
- [ ] Optional flags: `-Mode`, `-NoSound` to seed config.json at install

## Acceptance Criteria
- Fresh install adds hooks without touching unrelated settings; re-run is idempotent (no duplicates)
- Uninstall restores settings.json to its pre-install shape (minus our hooks)
- A timestamped backup is created before any modification
- Works when settings.json is missing, empty, or already has other hooks

## Decisions Made This Phase
(append as you go)
