-- ClaudeNotification agent (macOS).
--
-- Its only job is to post the notification. Because the notification belongs to
-- THIS bundle, clicking it activates this app -- which deliberately does
-- nothing. `on reopen` is empty and LSUIElement keeps it out of the Dock, so a
-- click is a no-op rather than a surprise.
--
-- Posting with `osascript` instead would attribute the notification to Script
-- Editor, and clicking it would open Script Editor.
--
-- Title and body arrive through a file. Passing arguments to an applet with
-- `open --args` is not reliable.

on readPending()
  set p to (POSIX path of (path to home folder)) & ".claude/claude-notification/pending.txt"

  try
    set body to (read POSIX file p as «class utf8»)
  on error
    return {}
  end try

  set savedDelimiters to AppleScript's text item delimiters
  set AppleScript's text item delimiters to linefeed
  set lines_ to text items of body
  set AppleScript's text item delimiters to savedDelimiters

  return lines_
end readPending

on postNotification()
  set lines_ to readPending()

  if (count of lines_) < 2 then return

  set theTitle to item 1 of lines_
  set theBody to item 2 of lines_

  if theTitle is "" then return

  display notification theBody with title theTitle
end postNotification

on run
  postNotification()
end run

-- Clicking the notification reopens the app. Intentionally empty.
on reopen
end reopen
