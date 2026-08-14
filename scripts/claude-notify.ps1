<#
    claude-notify.ps1 - Claude Code desktop notification (Windows).

    Invoked by the Notification, PermissionRequest and Stop hooks. Shows a native
    Windows toast when toasts are enabled (and BurntToast is available); otherwise
    a focus-safe popup window. Always plays a soft procedural chime. Every failure
    is swallowed so a hook can never break your Claude Code session.

    Message source: -Message parameter, else the hook's JSON payload on stdin.
    Config: config.json next to this script (parameters override it).

    With clickToFocus on (the default), clicking the popup brings the window this
    session belongs to back to the front - which forces the popup backend, since a
    toast's click can't be caught without a registered AppId and a live listener.

    Never writes to stdout: a PermissionRequest hook's stdout is parsed as an
    allow/deny decision, and this script must only ever observe, never decide.
#>
param(
    [string]$Message,
    [string]$Title,
    [ValidateSet('auto', 'toast', 'popup')]
    [string]$Mode
)

$ErrorActionPreference = 'SilentlyContinue'
$root = $PSScriptRoot

# ---------------------------------------------------------------------------
# Config (config.json beside this script; explicit params win)
# ---------------------------------------------------------------------------
$cfg = [ordered]@{
    mode            = 'auto'
    sound           = $true
    durationSeconds = 4.5
    accentColor     = '#40C4FF'
    title           = 'Claude Code'
    clickToFocus    = $true
    sessionInTitle  = $true
}
$cfgPath = Join-Path $root 'config.json'
if (Test-Path $cfgPath) {
    try {
        # -Encoding UTF8: a title like "Bildirim düzelt" is UTF-8 on disk, and
        # PS 5.1 would otherwise read it as the ANSI code page and mangle it.
        $j = Get-Content $cfgPath -Raw -Encoding UTF8 | ConvertFrom-Json
        foreach ($k in @($cfg.Keys)) { if ($null -ne $j.$k) { $cfg[$k] = $j.$k } }
    } catch {}
}
if (-not $Mode) { $Mode = [string]$cfg.mode }
# $Title is resolved after the payload is read - it may name the chat.

# ---------------------------------------------------------------------------
# Resolve the message (explicit -Message wins, else read hook JSON from stdin)
#
# Notification payloads ship a ready-made `message`. PermissionRequest ones do
# not -- they carry `tool_name` + `tool_input`, so summarise the pending call to
# say what is actually being asked for ("Needs permission: Bash -- npm test").
# ---------------------------------------------------------------------------
function Get-ToolSummary($payload) {
    $tool = [string]$payload.tool_name
    if (-not $tool) { return $null }
    $in = $payload.tool_input
    if (-not $in) { return $tool }

    $detail = $null
    foreach ($k in 'command', 'url', 'pattern') {
        if ($in.$k) { $detail = [string]$in.$k; break }
    }
    if (-not $detail) {
        # Paths: the leaf is what identifies the file; the directory is noise.
        foreach ($k in 'file_path', 'notebook_path', 'path') {
            if ($in.$k) {
                $full = [string]$in.$k
                $leaf = $null
                try { $leaf = Split-Path $full -Leaf } catch {}
                $detail = if ($leaf) { $leaf } else { $full }
                break
            }
        }
    }
    if (-not $detail) { return $tool }

    $detail = ($detail -replace '\s+', ' ').Trim()
    if ($detail.Length -gt 90) { $detail = $detail.Substring(0, 89) + [char]0x2026 }
    return "$tool $([char]0x2014) $detail"
}

# Always drain stdin, even when -Message was passed: the Stop hook supplies its
# own text but the payload still carries the cwd that click-to-focus needs.
$payload = $null
if ([Console]::IsInputRedirected) {
    try {
        $raw = [Console]::In.ReadToEnd()
        if ($raw) { $payload = $raw | ConvertFrom-Json }
    } catch {}
}
if (-not $Message -and $payload) {
    if ($payload.message) {
        $Message = [string]$payload.message
    }
    elseif ($payload.hook_event_name -eq 'PermissionRequest') {
        $summary = Get-ToolSummary $payload
        $Message = if ($summary) { "Needs permission: $summary" } else { 'Needs your permission' }
    }
}
if (-not $Message) { $Message = 'Waiting for your input' }

$sessionCwd = if ($payload -and $payload.cwd) { [string]$payload.cwd } else { $null }

# ---------------------------------------------------------------------------
# Name the session, so three notifications from three Claudes stay tellable
# apart. The chat's generated name is in the transcript as `ai-title` records,
# rewritten as the chat evolves - the last one wins.
#
# Prefer that over the IDE window title, which shows the same name truncated
# AND is really the active editor tab: open a .ts file and the title becomes
# that filename, so a notification sourced from it would name the wrong thing.
# ---------------------------------------------------------------------------
function Get-SessionLabel($payload) {
    if (-not $payload) { return $null }
    $tp = [string]$payload.transcript_path
    if ($tp -and (Test-Path $tp)) {
        try {
            $sid = [string]$payload.session_id
            # Tail only: these files reach megabytes, and titles recur often.
            # -Encoding UTF8 is required: transcripts are UTF-8 but PS 5.1 reads
            # as the ANSI code page, which turns "düzelt" into "dÃ¼zelt".
            $lines = @(Get-Content $tp -Tail 400 -Encoding UTF8 -ErrorAction Stop)
            for ($i = $lines.Count - 1; $i -ge 0; $i--) {
                $o = $null
                try { $o = $lines[$i] | ConvertFrom-Json } catch { continue }
                if ($o.type -eq 'ai-title' -and $o.aiTitle) {
                    if (-not $sid -or -not $o.sessionId -or $o.sessionId -eq $sid) {
                        return [string]$o.aiTitle
                    }
                }
            }
        } catch {}
    }
    # Early in a chat there is no title yet; the folder still says which one.
    if ($payload.cwd) {
        try {
            $leaf = Split-Path ([string]$payload.cwd) -Leaf
            if ($leaf) { return $leaf }
        } catch {}
    }
    return $null
}

# Played from Show-Popup, timed to fire with the window (not before it).
function Play-Chime {
    if (-not $cfg.sound) { return }
    try {
        $wav = Join-Path $root 'notify.wav'
        if (Test-Path $wav) { (New-Object System.Media.SoundPlayer $wav).Play() }
        else { [System.Media.SystemSounds]::Asterisk.Play() }
    } catch {}
}

# Instant placeholder title; the real chat name replaces it once resolved.
$initialTitle = $Title
if (-not $initialTitle -and $cfg.sessionInTitle -and $payload -and $payload.cwd) {
    try { $initialTitle = Split-Path ([string]$payload.cwd) -Leaf } catch {}
}
if (-not $initialTitle) { $initialTitle = [string]$cfg.title }

# ---------------------------------------------------------------------------
# Click-to-focus: find the window this Claude session is running in.
#
# We are a child of claude.exe, which is a child of the terminal or IDE, so we
# walk our own ancestry to the first ancestor that owns a visible window.
#
# Do NOT use that process's MainWindowHandle. One Code.exe main process owns
# EVERY VS Code window, and MainWindowHandle returns an arbitrary one of them -
# measured returning a different window on two runs minutes apart. So enumerate
# the process's windows and match a title against the payload's cwd instead;
# the workspace name is in the title. cwd may sit below the workspace root, so
# try each parent directory name too.
# ---------------------------------------------------------------------------
function Get-FocusTarget([string]$cwd) {
    if (-not $cwd) { return [IntPtr]::Zero }
    try {
        if (-not ([System.Management.Automation.PSTypeName]'ClaudeNotifyWin').Type) {
            Add-Type @"
using System;
using System.Text;
using System.Collections.Generic;
using System.Runtime.InteropServices;
public static class ClaudeNotifyWin {
    public delegate bool EnumProc(IntPtr h, IntPtr l);
    [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc cb, IntPtr l);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] public static extern int  GetWindowTextLength(IntPtr h);
    [DllImport("user32.dll")] public static extern int  GetWindowText(IntPtr h, StringBuilder s, int c);
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int c);
    [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr h);
    public static List<IntPtr> WindowsOf(uint pid) {
        var r = new List<IntPtr>();
        EnumWindows((h, l) => {
            uint p; GetWindowThreadProcessId(h, out p);
            if (p == pid && IsWindowVisible(h) && GetWindowTextLength(h) > 0) r.Add(h);
            return true;
        }, IntPtr.Zero);
        return r;
    }
    public static string Title(IntPtr h) {
        int n = GetWindowTextLength(h);
        var sb = new StringBuilder(n + 1);
        GetWindowText(h, sb, sb.Capacity);
        return sb.ToString();
    }
}
"@
        }
    } catch { return [IntPtr]::Zero }

    $parent = @{}; $pname = @{}
    try {
        Get-CimInstance Win32_Process | ForEach-Object {
            $parent[[int]$_.ProcessId] = [int]$_.ParentProcessId
            $pname[[int]$_.ProcessId]  = [string]$_.Name
        }
    } catch { return [IntPtr]::Zero }

    # cwd leaf first, then each parent dir - the workspace root is often above cwd
    $names = @(); $p = $cwd
    while ($p) {
        $leaf = Split-Path $p -Leaf
        if ($leaf) { $names += $leaf }
        $up = Split-Path $p -Parent
        if (-not $up -or $up -eq $p) { break }
        $p = $up
    }

    $cur = $PID; $depth = 0
    while ($parent.ContainsKey($cur) -and $depth -lt 14) {
        $cur = $parent[$cur]
        if (-not $cur -or -not $pname.ContainsKey($cur)) { break }
        $depth++
        # explorer.exe is everyone's ancestor; focusing the desktop is never the intent
        if ($pname[$cur] -match '^(explorer|svchost|services|wininit|winlogon)\.exe$') { continue }
        $wins = @()
        try { $wins = [ClaudeNotifyWin]::WindowsOf([uint32]$cur) } catch {}
        if ($wins.Count -eq 0) { continue }
        foreach ($n in $names) {
            foreach ($w in $wins) {
                if ([ClaudeNotifyWin]::Title($w) -like "*$n*") { return $w }
            }
        }
        # No title match. Terminals land here: a Windows Terminal window is titled
        # after the active tab ("powershell"), not the project, and ConPTY hides
        # which window actually hosts us. Focusing its window still beats nothing;
        # with several terminal windows open this may pick the wrong one.
        return $wins[0]
    }
    return [IntPtr]::Zero
}

# ---------------------------------------------------------------------------
# Decide backend: toast only when the OS master toggle is on AND BurntToast exists
# ---------------------------------------------------------------------------
function Test-ToastEnabled {
    try {
        $v = (Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\PushNotifications').ToastEnabled
        return ($null -eq $v -or $v -ne 0)
    } catch { return $true }
}

# clickToFocus forces the popup, since a toast's click can't be caught from a
# script that exits seconds later. It no longer resolves the window up front to
# decide - the popup finds its own target once shown. Set clickToFocus:false to
# keep native toasts.
$useToast = switch ($Mode) {
    'toast' { $true }
    'popup' { $false }
    default { if ($cfg.clickToFocus) { $false }
              else { (Test-ToastEnabled) -and [bool](Get-Module -ListAvailable -Name BurntToast) } }
}

if ($useToast) {
    # A toast has no click-to-focus, so only the session name is needed, and it
    # shows with its own chime - there is no popup to stay in sync with.
    if (-not $Title -and $cfg.sessionInTitle) { $Title = Get-SessionLabel $payload }
    if (-not $Title) { $Title = [string]$cfg.title }
    Play-Chime
    try {
        Import-Module BurntToast -ErrorAction Stop
        # -Silent: our custom chime already played, don't double up
        New-BurntToastNotification -Text $Title, $Message -Silent | Out-Null
        return
    } catch { }   # fall through to the popup
}

# ---------------------------------------------------------------------------
# Focus-safe popup window (default, and fallback when toasts are unavailable)
# ---------------------------------------------------------------------------
function Show-Popup {
    param([string]$InitialTitle, [string]$Message, [string]$Accent, [double]$Seconds, $Payload, $Cfg)

    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing
    if (-not ([System.Management.Automation.PSTypeName]'ClaudeNotifyNative').Type) {
        Add-Type @"
using System;
using System.Runtime.InteropServices;
public static class ClaudeNotifyNative {
    [DllImport("user32.dll")] public static extern int  GetWindowLong(IntPtr h, int i);
    [DllImport("user32.dll")] public static extern int  SetWindowLong(IntPtr h, int i, int v);
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int c);
    [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h, IntPtr a, int x, int y, int cx, int cy, uint f);
}
"@
    }

    # Parse "#RRGGBB" accent (5.1 has no try-as-expression, so default then override)
    $col = [System.Drawing.Color]::FromArgb(64, 196, 255)
    try {
        $hex = $Accent.TrimStart('#')
        if ($hex.Length -ge 6) {
            $col = [System.Drawing.Color]::FromArgb(
                [Convert]::ToInt32($hex.Substring(0, 2), 16),
                [Convert]::ToInt32($hex.Substring(2, 2), 16),
                [Convert]::ToInt32($hex.Substring(4, 2), 16))
        }
    } catch {}

    $form = New-Object System.Windows.Forms.Form
    $form.FormBorderStyle = 'None'
    $form.StartPosition   = 'Manual'
    $form.ShowInTaskbar   = $false
    $form.TopMost         = $true
    $form.Width           = 380
    $form.Height          = 96
    $form.BackColor       = [System.Drawing.Color]::FromArgb(16, 18, 27)

    $bar = New-Object System.Windows.Forms.Panel
    $bar.Width = 5; $bar.Dock = 'Left'; $bar.BackColor = $col
    $form.Controls.Add($bar)

    $lblTitle = New-Object System.Windows.Forms.Label
    $lblTitle.Text = $InitialTitle; $lblTitle.ForeColor = $col
    $lblTitle.Font = New-Object System.Drawing.Font('Segoe UI', 11, [System.Drawing.FontStyle]::Bold)
    $lblTitle.SetBounds(20, 12, 344, 24)
    $lblTitle.AutoEllipsis = $true   # chat names run long; clip, don't wrap into the message
    $form.Controls.Add($lblTitle)

    $lblMsg = New-Object System.Windows.Forms.Label
    $lblMsg.Text = $Message; $lblMsg.ForeColor = [System.Drawing.Color]::White
    $lblMsg.Font = New-Object System.Drawing.Font('Segoe UI', 10)
    $lblMsg.SetBounds(20, 38, 350, 48)
    $lblMsg.AutoEllipsis = $true
    $form.Controls.Add($lblMsg)

    $wa = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
    $form.Location = New-Object System.Drawing.Point(($wa.Right - $form.Width - 16), ($wa.Bottom - $form.Height - 16))

    # Realize the handle hidden, flip to no-activate + topmost + tool-window,
    # then show without activating so a fullscreen app keeps focus.
    $GWL_EXSTYLE = -20; $NOACT = 0x08000000; $TOOL = 0x00000080; $TOP = 0x00000008
    $h = $form.Handle
    $ex = [ClaudeNotifyNative]::GetWindowLong($h, $GWL_EXSTYLE)
    [void][ClaudeNotifyNative]::SetWindowLong($h, $GWL_EXSTYLE, $ex -bor $NOACT -bor $TOOL -bor $TOP)
    [void][ClaudeNotifyNative]::ShowWindow($h, 4)                        # SW_SHOWNOACTIVATE
    [void][ClaudeNotifyNative]::SetWindowPos($h, [IntPtr](-1), 0, 0, 0, 0, (0x10 -bor 0x2 -bor 0x1))

    # Chime fires with the window, not before it, so the two land together.
    $form.Refresh()
    [System.Windows.Forms.Application]::DoEvents()
    Play-Chime

    # Lookups run on a background runspace (not this thread, or they'd freeze the
    # popup and hold it open until done - ~15s cold). The dwell timer below starts
    # now; results are applied only if they arrive before it elapses. A runspace,
    # not Start-Job, so Get-FocusTarget's ancestry walk sees this process's pid.
    $rsPs = $null; $rsHandle = $null
    if ($Cfg.sessionInTitle -or $Cfg.clickToFocus) {
        try {
            # Carry the functions in as text and dot-source them there:
            # InitialSessionState.Functions is null on PS 5.1, so its Add throws.
            $defs = ''
            foreach ($fn in 'Get-SessionLabel', 'Get-FocusTarget') {
                $defs += "function $fn {`n" + (Get-Item "function:$fn").Definition + "`n}`n"
            }
            # AddScript needs a STRING; a scriptblock keeps parent affinity and
            # BeginInvoke fails with "error creating the pipeline".
            $rs = [runspacefactory]::CreateRunspace(); $rs.Open()
            $rsPs = [powershell]::Create(); $rsPs.Runspace = $rs
            [void]$rsPs.AddScript({
                param($defs, $payload, $cwd, $doLabel, $doFocus)
                . ([scriptblock]::Create($defs))
                $r = @{ Label = $null; Target = [IntPtr]::Zero }
                if ($doLabel) { try { $r.Label  = Get-SessionLabel $payload } catch {} }
                if ($doFocus) { try { $r.Target = Get-FocusTarget $cwd }     catch {} }
                $r
            }.ToString())
            [void]$rsPs.AddArgument($defs)
            [void]$rsPs.AddArgument($Payload)
            [void]$rsPs.AddArgument([string]$Payload.cwd)
            [void]$rsPs.AddArgument([bool]$Cfg.sessionInTitle)
            [void]$rsPs.AddArgument([bool]$Cfg.clickToFocus)
            $rsHandle = $rsPs.BeginInvoke()
        } catch { $rsPs = $null; $rsHandle = $null }
    }

    # Every child gets the click handler (the labels sit on top and swallow
    # clicks). The click makes us the last-input process, so SetForegroundWindow
    # is allowed despite WS_EX_NOACTIVATE.
    $script:clicked = $false
    $applied = $false
    $end = (Get-Date).AddSeconds($Seconds)
    while ((Get-Date) -lt $end -and -not $script:clicked) {
        [System.Windows.Forms.Application]::DoEvents()
        Start-Sleep -Milliseconds 40

        if (-not $applied -and $rsHandle -and $rsHandle.IsCompleted) {
            $applied = $true
            $data = $null
            try { $out = $rsPs.EndInvoke($rsHandle); if ($out) { $data = $out[0] } } catch {}
            if ($data) {
                if ($Cfg.sessionInTitle -and $data.Label -and $data.Label -ne $InitialTitle) {
                    $lblTitle.Text = [string]$data.Label; $lblTitle.Refresh()
                }
                $target = [IntPtr]$data.Target
                if ($Cfg.clickToFocus -and $target -ne [IntPtr]::Zero) {
                    $onClick = {
                        $script:clicked = $true
                        try {
                            if ([ClaudeNotifyWin]::IsIconic($target)) {
                                [void][ClaudeNotifyWin]::ShowWindow($target, 9)   # SW_RESTORE
                            }
                            [void][ClaudeNotifyWin]::SetForegroundWindow($target)
                        } catch {}
                    }.GetNewClosure()
                    foreach ($c in @($form, $bar, $lblTitle, $lblMsg)) {
                        $c.Cursor = [System.Windows.Forms.Cursors]::Hand
                        $c.Add_Click($onClick)
                    }
                }
            }
        }
    }

    # Only dispose a runspace that has finished; a still-running one could block
    # on a slow lookup. The process exits right after this, which reclaims it.
    if ($rsHandle -and $rsHandle.IsCompleted -and $rsPs) { try { $rsPs.Runspace.Dispose(); $rsPs.Dispose() } catch {} }
    $form.Close(); $form.Dispose()
}

Show-Popup -InitialTitle $initialTitle -Message $Message -Accent ([string]$cfg.accentColor) `
           -Seconds ([double]$cfg.durationSeconds) -Payload $payload -Cfg $cfg
