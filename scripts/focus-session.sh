#!/bin/bash
#
# focus-session.sh -- bring a session's terminal tab to the front.
#
# Not wired to a hook; it is here for anyone who wants to bind it to a
# launcher or a shortcut. The notifier only ever selects tabs silently.
#
# Usage: focus-session.sh <session-id> [terminal-bundle-id] [tty]

set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export RECORD_FILE="$HOME/.claude/claude-notification/tabs.json"
# shellcheck source=/dev/null
source "$HERE/terminal-adapters.sh"

session="${1:-}"
id="${2:-$(terminal_id)}"
tty="${3:-$(session_tty || echo "")}"

focus_session_tab "$id" "$tty" "$session" "yes" || true

# Even when the tab lookup fails, surfacing the application is useful.
activate_app "$id" || true

exit 0
