#!/bin/bash
#
# install.sh -- install / uninstall ClaudeNotification for Claude Code (macOS).
#
# Mirrors install.ps1: copies the scripts into ~/.claude/claude-notification,
# builds the notification agent, and NON-DESTRUCTIVELY merges the Notification +
# PermissionRequest + Stop hooks into ~/.claude/settings.json (a timestamped
# backup is written first). Nothing else in settings.json is touched.
#
# Re-running is how you update: hooks are replaced rather than stacked, and your
# config.macos.json is kept.
#
#   ./install.sh                 install / update (idempotent)
#   ./install.sh --no-sound      install without the chime
#   ./install.sh --uninstall     remove the hooks and installed files
#   ./install.sh --force         also flip disableAllHooks:true -> false

set -uo pipefail

CLAUDE_DIR="$HOME/.claude"
INSTALL_DIR="$CLAUDE_DIR/claude-notification"
SETTINGS="$CLAUDE_DIR/settings.json"
AGENT="$HOME/Applications/ClaudeNotification.app"
SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")/scripts" && pwd)"

UNINSTALL=0
NO_SOUND=0
FORCE=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --uninstall) UNINSTALL=1 ;;
    --no-sound)  NO_SOUND=1 ;;
    --force)     FORCE=1 ;;
    -h|--help)   sed -n '2,20p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Unknown option: $1" >&2; exit 2 ;;
  esac
  shift
done

ok()   { printf '  \033[32m✓\033[0m %s\n' "$1"; }
note() { printf '  \033[33m·\033[0m %s\n' "$1"; }
step() { printf '\n\033[1m%s\033[0m\n' "$1"; }
die()  { printf '  \033[31m✗\033[0m %s\n' "$1" >&2; exit 1; }

[[ "$(uname -s)" == "Darwin" ]] || die "This installer is for macOS. Windows users: install.ps1"
command -v jq >/dev/null 2>&1 || die "jq is required: brew install jq"
command -v python3 >/dev/null 2>&1 || die "python3 is required: xcode-select --install"

backup_settings() {
  [[ -f "$SETTINGS" ]] || return 0

  local backup="$SETTINGS.backup-$(date +%Y%m%d-%H%M%S)"
  cp "$SETTINGS" "$backup" && ok "Backed up settings.json -> $(basename "$backup")"
}

# Our hook groups are recognised by the install path, so uninstall and re-install
# can find them without touching anyone else's hooks.
strip_our_hooks() {
  python3 - "$SETTINGS" "$INSTALL_DIR" <<'PY'
import io, json, sys

path, marker = sys.argv[1], sys.argv[2]

try:
    data = json.load(io.open(path, encoding="utf-8"))
except Exception:
    sys.exit(0)

hooks = data.get("hooks") or {}
removed = 0

for event in list(hooks):
    kept = [g for g in hooks[event]
            if not any(marker in (h.get("command") or "") for h in g.get("hooks", []))]
    removed += len(hooks[event]) - len(kept)

    if kept:
        hooks[event] = kept
    else:
        del hooks[event]

if hooks:
    data["hooks"] = hooks
else:
    data.pop("hooks", None)

io.open(path, "w", encoding="utf-8").write(
    json.dumps(data, ensure_ascii=False, indent=2) + "\n")
print(removed)
PY
}

# ---------------------------------------------------------------------------
# Uninstall
# ---------------------------------------------------------------------------
if [[ "$UNINSTALL" == "1" ]]; then
  step "Uninstalling ClaudeNotification"

  if [[ -f "$SETTINGS" ]]; then
    backup_settings
    removed=$(strip_our_hooks)
    ok "Removed ${removed:-0} hook group(s), left everything else intact"
  else
    note "No settings.json; nothing to unmerge"
  fi

  [[ -d "$AGENT" ]] && rm -rf "$AGENT" && ok "Removed the notification agent"
  [[ -d "$INSTALL_DIR" ]] && rm -rf "$INSTALL_DIR" && ok "Removed $INSTALL_DIR"

  printf '\nUninstalled. Restart Claude Code (or open /hooks) to unload.\n'
  exit 0
fi

# ---------------------------------------------------------------------------
# Install
# ---------------------------------------------------------------------------
step "Installing ClaudeNotification (macOS)"

# 1) scripts. The code is ours and always updates; config is the user's and is
#    merged below -- re-running is the documented way to update, so it must not
#    silently reset settings the README invites people to change.
mkdir -p "$INSTALL_DIR"

for f in claude-notify.sh terminal-adapters.sh record-tab.sh focus-session.sh; do
  cp "$SRC/$f" "$INSTALL_DIR/$f" || die "Could not copy $f"
  chmod +x "$INSTALL_DIR/$f"
done

ok "Copied scripts to $INSTALL_DIR"

# 2) config: defaults <- existing values <- explicit flags. Merging by key keeps
#    customisations across an upgrade while still introducing new keys.
config_result=$(python3 - "$SRC/config.macos.json" "$INSTALL_DIR/config.macos.json" "$NO_SOUND" <<'PY'
import io, json, os, sys

src, dst, no_sound = sys.argv[1], sys.argv[2], sys.argv[3] == "1"
config = json.load(io.open(src, encoding="utf-8"))
kept = []

if os.path.exists(dst):
    try:
        old = json.load(io.open(dst, encoding="utf-8"))

        for key in list(config):
            if key in old and old[key] is not None:
                config[key] = old[key]
                kept.append(key)
    except Exception:
        print("NOTE unreadable config.macos.json - rewriting with defaults")

if no_sound:
    config["sound"] = False

io.open(dst, "w", encoding="utf-8").write(
    json.dumps(config, ensure_ascii=False, indent=2) + "\n")
print("KEPT " + ", ".join(kept) if kept else "FRESH")
PY
)

case "$config_result" in
  KEPT*) ok "Kept your existing config (${config_result#KEPT })" ;;
  *)     ok "Wrote config.macos.json" ;;
esac

# 3) the notification agent.
#
#    Notifications are posted by this bundle so that clicking one activates an
#    app that deliberately does nothing. Posting with `osascript` would attribute
#    them to Script Editor and a click would open it.
#
#    Order matters: compile, then edit Info.plist, then sign. Editing the plist
#    after signing invalidates the signature and the notification never appears.
if command -v osacompile >/dev/null 2>&1; then
  mkdir -p "$HOME/Applications"
  rm -rf "$AGENT"

  if osacompile -o "$AGENT" "$SRC/notifier-agent.applescript" 2>/dev/null; then
    python3 - "$AGENT/Contents/Info.plist" <<'PY'
import io, plistlib, sys

path = sys.argv[1]
data = plistlib.load(io.open(path, "rb"))
# LSUIElement keeps it out of the Dock, so a click is invisible as well as inert.
data["LSUIElement"] = True
data["CFBundleIdentifier"] = "com.claudenotification.agent"
data["CFBundleName"] = "Claude"
plistlib.dump(data, io.open(path, "wb"))
PY
    codesign --force --deep --sign - "$AGENT" >/dev/null 2>&1
    /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister \
      -f "$AGENT" >/dev/null 2>&1
    ok "Built the notification agent"
  else
    note "Could not build the agent; notifications will fall back to osascript"
  fi
else
  note "osacompile not found; notifications will fall back to osascript"
fi

# 4) merge hooks into settings.json (non-destructive)
mkdir -p "$CLAUDE_DIR"
[[ -f "$SETTINGS" ]] || echo '{}' >"$SETTINGS"
backup_settings
strip_our_hooks >/dev/null

python3 - "$SETTINGS" "$INSTALL_DIR" <<'PY'
import io, json, sys

path, install_dir = sys.argv[1], sys.argv[2]
data = json.load(io.open(path, encoding="utf-8"))
hooks = data.get("hooks") or {}

notify = f"{install_dir}/claude-notify.sh"
record = f"{install_dir}/record-tab.sh"

def entry(command, args=None):
    # async: fire-and-forget. On PermissionRequest this also means Claude Code
    # never reads our stdout, so the notifier cannot influence allow/deny.
    hook = {"type": "command", "command": command, "async": True, "timeout": 10}

    if args:
        hook["args"] = args

    return [hook]

# Notification lists permission_prompt among its types, but the IDE extensions
# never emit it - PermissionRequest owns the permission ping there. Notification
# is matched down to everything else so a plain terminal does not get two.
plan = [
    ("Notification", "idle_prompt|auth_success|agent_needs_input|elicitation_dialog",
     entry(notify)),
    ("PermissionRequest", None, entry(notify)),
    ("Stop", None, entry(notify, ["--message", "Task done"])),
    # Identifies which tab the session lives in; see terminal-adapters.sh.
    ("UserPromptSubmit", None, entry(record)),
]

for event, matcher, hook in plan:
    group = {"matcher": matcher, "hooks": hook} if matcher else {"hooks": hook}
    hooks.setdefault(event, []).append(group)

data["hooks"] = hooks
io.open(path, "w", encoding="utf-8").write(
    json.dumps(data, ensure_ascii=False, indent=2) + "\n")
PY
ok "Merged Notification + PermissionRequest + Stop + UserPromptSubmit hooks"

# 5) disableAllHooks guard
if [[ "$(jq -r '.disableAllHooks // false' "$SETTINGS" 2>/dev/null)" == "true" ]]; then
  if [[ "$FORCE" == "1" ]]; then
    tmp=$(mktemp)
    jq '.disableAllHooks = false' "$SETTINGS" >"$tmp" && mv "$tmp" "$SETTINGS"
    ok "disableAllHooks was true -> set to false (--force)"
  else
    note "disableAllHooks is true: hooks will not run. Re-run with --force."
  fi
fi

printf '\nInstalled. Restart Claude Code (or open /hooks) to load the hooks.\n'
