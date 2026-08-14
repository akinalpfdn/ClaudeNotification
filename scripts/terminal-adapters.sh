#!/bin/bash
#
# Terminal adapters.
#
# Every terminal exposes its tabs differently, so there is no single way to do
# this. Two identification strategies are used:
#
#   by tty    Terminal.app, iTerm2, WezTerm. The tab object reports its tty, so
#             it matches the session's tty directly. This is the sturdy one:
#             no bookkeeping, and it keeps working after a restart.
#
#   by record Ghostty. Its tab object does not expose a tty. Instead we note
#             which tab is selected at the moment the user submits a prompt --
#             they just typed there, so that tab is theirs by definition.
#
# Anything else falls back to activating the application, which is still better
# than nothing.
#
# VERIFIED ON: Terminal.app and Ghostty. iTerm2 and WezTerm are written against
# their documented APIs but were not installed on the machine this was developed
# on, so they are UNVERIFIED. They fail closed: if the lookup does not find the
# tab, the notification is still delivered and nothing breaks.

RECORD_FILE="${RECORD_FILE:-$HOME/.claude/claude-notification/tabs.json}"

# ---------------------------------------------------------------------------
# Shared helpers
# ---------------------------------------------------------------------------

# The session's tty.
#
# A hook script runs in a child process with no controlling terminal, so we walk
# up the parent chain and take the first process that has one (usually `claude`).
session_tty() {
  local pid=$$ line tty parent

  for _ in 1 2 3 4 5 6 7 8; do
    line=$(ps -o ppid=,tty= -p "$pid" 2>/dev/null) || return 1
    read -r parent tty <<<"$line"

    if [[ -n "$tty" && "$tty" != "??" && "$tty" != "?" ]]; then
      echo "/dev/$tty"

      return 0
    fi

    [[ -z "$parent" || "$parent" == "1" ]] && return 1
    pid="$parent"
  done

  return 1
}

# Which terminal are we in. Bundle identifier first, TERM_PROGRAM as a fallback.
terminal_id() {
  if [[ -n "${__CFBundleIdentifier:-}" ]]; then
    echo "$__CFBundleIdentifier"

    return
  fi

  case "${TERM_PROGRAM:-}" in
    ghostty)        echo "com.mitchellh.ghostty" ;;
    Apple_Terminal) echo "com.apple.Terminal" ;;
    iTerm.app)      echo "com.googlecode.iterm2" ;;
    WezTerm)        echo "com.github.wez.wezterm" ;;
    *)              echo "unknown" ;;
  esac
}

# Is the terminal the frontmost application right now?
#
# Uses `lsappinfo`, which needs no Accessibility permission. If the lookup fails
# we report "not frontmost" so the notification still goes out -- an extra ping
# beats a missed one.
terminal_is_frontmost() {
  local asn name

  asn=$(lsappinfo front 2>/dev/null) || return 1
  [[ -n "$asn" ]] || return 1

  name=$(lsappinfo info -only name "$asn" 2>/dev/null |
    sed -n 's/.*"LSDisplayName"="\(.*\)"/\1/p')
  [[ -n "$name" ]] || return 1

  case "$name" in
    Ghostty|iTerm2|Terminal|WezTerm|Alacritty|kitty|Warp|Code|Cursor) return 0 ;;
    *) return 1 ;;
  esac
}

activate_app() {
  [[ "$1" == "unknown" ]] && return 1
  open -b "$1" >/dev/null 2>&1
}

# ---------------------------------------------------------------------------
# Tab record (for terminals that do not expose a tty)
# ---------------------------------------------------------------------------

record_write() {
  local session="$1" value="$2" tmp

  [[ -n "$session" && -n "$value" ]] || return 1
  mkdir -p "$(dirname "$RECORD_FILE")" 2>/dev/null
  [[ -f "$RECORD_FILE" ]] || echo '{}' >"$RECORD_FILE"

  tmp=$(mktemp) || return 1

  # One entry per session: re-recording overwrites, so the file cannot grow
  # without bound.
  if jq --arg s "$session" --argjson v "$value" '.[$s] = $v' "$RECORD_FILE" >"$tmp" 2>/dev/null; then
    mv "$tmp" "$RECORD_FILE"
  else
    rm -f "$tmp"

    return 1
  fi
}

record_read() {
  [[ -r "$RECORD_FILE" ]] || return 1
  jq -e -r --arg s "$1" '.[$s] // empty' "$RECORD_FILE" 2>/dev/null
}

# ---------------------------------------------------------------------------
# Ghostty -- by record
# ---------------------------------------------------------------------------

ghostty_record() {
  local session="$1" out

  out=$(osascript <<'AS' 2>/dev/null
tell application "Ghostty"
  set w to front window
  return (id of w) & "|" & (id of (selected tab of w))
end tell
AS
  ) || return 1

  [[ "$out" == *"|"* ]] || return 1

  record_write "$session" "$(jq -n --arg w "${out%%|*}" --arg t "${out##*|}" \
    '{terminal:"ghostty", window:$w, tab:$t}')"
}

# `bring_to_front`: "yes" also raises the application. Pass "no" to select the
# tab silently -- used before a notification so the user is not yanked out of
# whatever they are doing.
ghostty_focus() {
  local window="$1" tab="$2" bring_to_front="${3:-yes}"

  osascript - "$window" "$tab" "$bring_to_front" >/dev/null 2>&1 <<'AS'
on run argv
  set windowId to item 1 of argv
  set tabId to item 2 of argv
  set bringToFront to (item 3 of argv is "yes")

  tell application "Ghostty"
    repeat with w in windows
      if (id of w) is windowId then
        repeat with t in tabs of w
          if (id of t) is tabId then
            select tab t

            if bringToFront then
              activate window w
              activate
            end if

            return true
          end if
        end repeat
      end if
    end repeat
  end tell

  return false
end run
AS
}

ghostty_tab_name() {
  osascript - "$1" 2>/dev/null <<'AS'
on run argv
  set tabId to item 1 of argv

  tell application "Ghostty"
    repeat with w in windows
      repeat with t in tabs of w
        if (id of t) is tabId then return name of t
      end repeat
    end repeat
  end tell

  return ""
end run
AS
}

# ---------------------------------------------------------------------------
# Terminal.app -- by tty
# ---------------------------------------------------------------------------

terminal_app_focus() {
  local tty="$1" bring_to_front="${2:-yes}"

  osascript - "$tty" "$bring_to_front" >/dev/null 2>&1 <<'AS'
on run argv
  set target to item 1 of argv
  set bringToFront to (item 2 of argv is "yes")

  tell application "Terminal"
    repeat with w in windows
      repeat with t in tabs of w
        try
          if (tty of t) is target then
            set selected tab of w to t
            -- Raising the window WITHIN the app does not steal focus; without
            -- it a multi-window setup surfaces the wrong window later.
            set index of w to 1

            if bringToFront then activate

            return true
          end if
        end try
      end repeat
    end repeat
  end tell

  return false
end run
AS
}

terminal_app_tab_name() {
  osascript - "$1" 2>/dev/null <<'AS'
on run argv
  set target to item 1 of argv

  tell application "Terminal"
    repeat with w in windows
      repeat with t in tabs of w
        try
          if (tty of t) is target then
            if (custom title of t) is not "" then return custom title of t

            return name of w
          end if
        end try
      end repeat
    end repeat
  end tell

  return ""
end run
AS
}

# ---------------------------------------------------------------------------
# iTerm2 -- by tty (UNVERIFIED: not installed during development)
# ---------------------------------------------------------------------------

iterm_focus() {
  local tty="$1" bring_to_front="${2:-yes}"

  osascript - "$tty" "$bring_to_front" >/dev/null 2>&1 <<'AS'
on run argv
  set target to item 1 of argv
  set bringToFront to (item 2 of argv is "yes")

  tell application "iTerm2"
    repeat with w in windows
      repeat with t in tabs of w
        repeat with s in sessions of t
          try
            if (tty of s) is target then
              select t
              select w

              if bringToFront then activate

              return true
            end if
          end try
        end repeat
      end repeat
    end repeat
  end tell

  return false
end run
AS
}

# ---------------------------------------------------------------------------
# WezTerm -- by tty (UNVERIFIED: not installed during development)
# ---------------------------------------------------------------------------

wezterm_focus() {
  local tty="$1" pane

  command -v wezterm >/dev/null 2>&1 || return 1

  pane=$(wezterm cli list --format json 2>/dev/null |
    jq -r --arg t "$tty" 'map(select(.tty_name == $t)) | .[0].pane_id // empty') || return 1

  [[ -n "$pane" ]] || return 1

  wezterm cli activate-pane --pane-id "$pane" >/dev/null 2>&1
}

# ---------------------------------------------------------------------------
# Public entry points
# ---------------------------------------------------------------------------

# Select the session's tab. `bring_to_front` defaults to "no".
focus_session_tab() {
  local id="$1" tty="$2" session="$3" bring_to_front="${4:-no}" record

  case "$id" in
    com.apple.Terminal)
      [[ -n "$tty" ]] && terminal_app_focus "$tty" "$bring_to_front"
      ;;
    com.googlecode.iterm2)
      [[ -n "$tty" ]] && iterm_focus "$tty" "$bring_to_front"
      ;;
    com.github.wez.wezterm)
      [[ -n "$tty" && "$bring_to_front" == "yes" ]] && wezterm_focus "$tty"
      ;;
    com.mitchellh.ghostty)
      record=$(record_read "$session" 2>/dev/null) || return 1
      [[ -n "$record" ]] || return 1
      ghostty_focus "$(jq -r '.window // empty' <<<"$record")" \
        "$(jq -r '.tab // empty' <<<"$record")" "$bring_to_front"
      ;;
    *)
      return 1
      ;;
  esac
}

# The terminal tab's title.
#
# This is what the notification is titled with. The working directory is a poor
# substitute: Claude Code's cwd is often not the project (`.../projects/.../x`),
# so the notification would name a directory the user does not recognise. The
# tab title is exactly the label they see in their own tab bar.
session_tab_name() {
  local id="$1" tty="$2" session="$3" name="" record

  case "$id" in
    com.apple.Terminal) name=$(terminal_app_tab_name "$tty") ;;
    com.mitchellh.ghostty)
      record=$(record_read "$session" 2>/dev/null) || return 1
      name=$(ghostty_tab_name "$(jq -r '.tab // empty' <<<"$record")")
      ;;
  esac

  # Claude Code may prefix the title with a status glyph; it adds nothing here.
  name="${name#"${name%%[![:space:]✳·•]*}"}"

  [[ -n "$name" ]] || return 1
  echo "$name"
}
