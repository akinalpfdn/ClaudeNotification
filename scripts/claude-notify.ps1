<#
    claude-notify.ps1 - Claude Code desktop notification (Windows).

    Invoked by the Notification, PermissionRequest and Stop hooks. Shows a native
    Windows toast when toasts are enabled (and BurntToast is available); otherwise
    a focus-safe popup window. Always plays a soft procedural chime. Every failure
    is swallowed so a hook can never break your Claude Code session.

    Message source: -Message parameter, else the hook's JSON payload on stdin.
    Config: config.json next to this script (parameters override it).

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
}
$cfgPath = Join-Path $root 'config.json'
if (Test-Path $cfgPath) {
    try {
        $j = Get-Content $cfgPath -Raw | ConvertFrom-Json
        foreach ($k in @($cfg.Keys)) { if ($null -ne $j.$k) { $cfg[$k] = $j.$k } }
    } catch {}
}
if (-not $Title) { $Title = [string]$cfg.title }
if (-not $Mode)  { $Mode  = [string]$cfg.mode }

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

if (-not $Message) {
    if ([Console]::IsInputRedirected) {
        try {
            $raw = [Console]::In.ReadToEnd()
            if ($raw) {
                $p = $raw | ConvertFrom-Json
                if ($p.message) {
                    $Message = [string]$p.message
                }
                elseif ($p.hook_event_name -eq 'PermissionRequest') {
                    $summary = Get-ToolSummary $p
                    $Message = if ($summary) { "Needs permission: $summary" } else { 'Needs your permission' }
                }
            }
        } catch {}
    }
}
if (-not $Message) { $Message = 'Waiting for your input' }

# ---------------------------------------------------------------------------
# Soft procedural chime (played regardless of the visual backend)
# ---------------------------------------------------------------------------
if ($cfg.sound) {
    try {
        $wav = Join-Path $root 'notify.wav'
        if (Test-Path $wav) { (New-Object System.Media.SoundPlayer $wav).Play() }
        else { [System.Media.SystemSounds]::Asterisk.Play() }
    } catch {}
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

$useToast = switch ($Mode) {
    'toast' { $true }
    'popup' { $false }
    default { (Test-ToastEnabled) -and [bool](Get-Module -ListAvailable -Name BurntToast) }
}

if ($useToast) {
    try {
        Import-Module BurntToast -ErrorAction Stop
        # -Silent: our custom chime already played, don't double up
        New-BurntToastNotification -Text $Title, $Message -Silent | Out-Null
        return
    } catch {
        $useToast = $false   # fall through to the popup
    }
}

# ---------------------------------------------------------------------------
# Focus-safe popup window (default, and fallback when toasts are unavailable)
# ---------------------------------------------------------------------------
function Show-Popup {
    param([string]$Title, [string]$Message, [string]$Accent, [double]$Seconds)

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
    $lblTitle.Text = $Title; $lblTitle.ForeColor = $col
    $lblTitle.Font = New-Object System.Drawing.Font('Segoe UI', 11, [System.Drawing.FontStyle]::Bold)
    $lblTitle.SetBounds(20, 12, 344, 24)
    $form.Controls.Add($lblTitle)

    $lblMsg = New-Object System.Windows.Forms.Label
    $lblMsg.Text = $Message; $lblMsg.ForeColor = [System.Drawing.Color]::White
    $lblMsg.Font = New-Object System.Drawing.Font('Segoe UI', 10)
    $lblMsg.SetBounds(20, 38, 350, 48)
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

    $end = (Get-Date).AddSeconds($Seconds)
    while ((Get-Date) -lt $end) {
        [System.Windows.Forms.Application]::DoEvents()
        Start-Sleep -Milliseconds 40
    }
    $form.Close(); $form.Dispose()
}

Show-Popup -Title $Title -Message $Message -Accent ([string]$cfg.accentColor) -Seconds ([double]$cfg.durationSeconds)
