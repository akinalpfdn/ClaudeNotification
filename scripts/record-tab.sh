#!/bin/bash
#
# record-tab.sh -- UserPromptSubmit hook.
#
# Only does work in terminals whose tab object has no tty (currently Ghostty).
# The moment the user submits a prompt, the tab they typed into is the selected
# one -- that is when we can identify it without guessing.
#
# Everywhere else the tty match is enough and this exits immediately.

set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export RECORD_FILE="$HOME/.claude/claude-notification/tabs.json"
# shellcheck source=/dev/null
source "$HERE/terminal-adapters.sh"

payload=$(cat)
session=$(jq -r '.session_id // ""' <<<"$payload" 2>/dev/null)

[[ -n "$session" ]] || exit 0

case "$(terminal_id)" in
  com.mitchellh.ghostty) ghostty_record "$session" >/dev/null 2>&1 || true ;;
esac

exit 0
