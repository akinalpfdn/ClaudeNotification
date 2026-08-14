#!/bin/bash
#
# claude-notify.sh -- the macOS notifier.
#
# Reads a hook event as JSON on stdin, posts a desktop notification, plays a
# chime, and selects the session's terminal tab in the background.
#
# It NEVER fails loudly (`exit 0` throughout). A notifier that breaks the run it
# is reporting on is worse than no notifier.
#
# Usage: claude-notify.sh [--message TEXT]

set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIG="$HERE/config.macos.json"
AGENT="$HOME/Applications/ClaudeNotification.app"
PENDING="$HOME/.claude/claude-notification/pending.txt"

export RECORD_FILE="$HOME/.claude/claude-notification/tabs.json"
# shellcheck source=/dev/null
source "$HERE/terminal-adapters.sh"

# Defaults, used when config.macos.json is missing or unreadable.
SOUND="true"
SOUND_FILE="/System/Library/Sounds/Glass.aiff"
TITLE="Claude"
SESSION_IN_TITLE="true"
ONLY_WHEN_UNFOCUSED="true"
FOCUS_TAB_ON_NOTIFY="true"

if [[ -r "$CONFIG" ]]; then
  row=$(jq -r '[.sound, .soundFile, .title, .sessionInTitle, .onlyWhenUnfocused,
                .focusTabOnNotify] | @tsv' "$CONFIG" 2>/dev/null)

  if [[ -n "$row" ]]; then
    IFS=$'\t' read -r a b c d e f <<<"$row"
    [[ "$a" == "true" || "$a" == "false" ]] && SOUND="$a"
    [[ -n "$b" && "$b" != "null" ]] && SOUND_FILE="$b"
    [[ -n "$c" && "$c" != "null" ]] && TITLE="$c"
    [[ "$d" == "true" || "$d" == "false" ]] && SESSION_IN_TITLE="$d"
    [[ "$e" == "true" || "$e" == "false" ]] && ONLY_WHEN_UNFOCUSED="$e"
    [[ "$f" == "true" || "$f" == "false" ]] && FOCUS_TAB_ON_NOTIFY="$f"
  fi
fi

override_message=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --message) override_message="${2:-}"; shift 2 ;;
    *) shift ;;
  esac
done

# Nothing to say while you are watching the terminal. Without this the Stop hook
# chimes after every single turn, which is noise rather than a signal.
if [[ "$ONLY_WHEN_UNFOCUSED" == "true" ]] && terminal_is_frontmost; then
  exit 0
fi

payload=$(cat)

field() {
  jq -r --arg k "$1" '.[$k] // ""' <<<"$payload" 2>/dev/null
}

event=$(field hook_event_name)
notification_type=$(field notification_type)
session=$(field session_id)
cwd=$(field cwd)

# What happened.
if [[ -n "$override_message" ]]; then
  message="$override_message"
else
  case "$event" in
    PermissionRequest)
      # PermissionRequest carries the tool call, so we can name it instead of
      # nagging generically.
      tool=$(field tool_name)
      message=${tool:+"Needs permission: $tool"}
      message=${message:-"Needs your permission"}
      ;;
    Notification)
      case "$notification_type" in
        permission_prompt)  message="Needs your permission" ;;
        agent_needs_input)  message="A subagent needs input" ;;
        auth_success)       message="Signed in" ;;
        *)                  message="Waiting for your input" ;;
      esac
      ;;
    Stop) message="Task done" ;;
    # An event we do not recognise gets no notification. Inventing a message
    # would make the whole thing feel unreliable.
    *) exit 0 ;;
  esac
fi

id=$(terminal_id)
tty=$(session_tty || echo "")

# Who it is about.
title="$TITLE"

if [[ "$SESSION_IN_TITLE" == "true" ]]; then
  name=$(session_tab_name "$id" "$tty" "$session" 2>/dev/null) || name=""
  [[ -n "$name" ]] || name=$(basename "${cwd:-}" 2>/dev/null)
  [[ -n "$name" && "$name" != "/" ]] && title="$TITLE — $name"
fi

# Select the session's tab now, WITHOUT raising the terminal.
#
# A notification click cannot run code on macOS 26 (see README), so the tab is
# put in place ahead of time: when the user switches back to the terminal they
# are already where the notification came from. We only ever do this while the
# terminal is in the background, so nothing they are looking at moves.
if [[ "$FOCUS_TAB_ON_NOTIFY" == "true" ]]; then
  focus_session_tab "$id" "$tty" "$session" "no" >/dev/null 2>&1 || true
fi

# Post through our own agent so that clicking the notification does nothing.
if [[ -d "$AGENT" ]]; then
  mkdir -p "$(dirname "$PENDING")" 2>/dev/null
  printf '%s\n%s\n' "${title//$'\n'/ }" "${message//$'\n'/ }" >"$PENDING" 2>/dev/null
  open -g -a "$AGENT" >/dev/null 2>&1
else
  # Agent missing: still notify. Clicking this one opens Script Editor, which is
  # why the agent exists, but a visible notification beats none.
  osascript - "$title" "$message" >/dev/null 2>&1 <<'APPLESCRIPT'
on run argv
  display notification (item 2 of argv) with title (item 1 of argv)
end run
APPLESCRIPT
fi

if [[ "$SOUND" == "true" && -r "$SOUND_FILE" ]]; then
  afplay "$SOUND_FILE" >/dev/null 2>&1 &
fi

exit 0
