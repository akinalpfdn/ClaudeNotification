<#
    install.ps1 - Install / uninstall ClaudeNotification for Claude Code (Windows).

    Copies the notification scripts into ~/.claude/claude-notification, generates
    the chime, and NON-DESTRUCTIVELY merges the Notification + PermissionRequest +
    Stop hooks into ~/.claude/settings.json (a timestamped backup is written
    first). Nothing else in settings.json is touched.

    Re-running is how you update: hooks are replaced rather than stacked, and your
    config.json and notify.wav are preserved.

    Usage:
      .\install.ps1                 # install / update
      .\install.ps1 -Mode toast     # force a backend (auto | toast | popup)
      .\install.ps1 -NoSound        # install without the chime
      .\install.ps1 -Force          # also flip disableAllHooks:true -> false
      .\install.ps1 -Uninstall      # remove the hooks and installed files
      .\install.ps1 -ClaudeDir X    # target a different .claude dir (testing)
#>
[CmdletBinding()]
param(
    [switch]$Uninstall,
    [switch]$Force,
    [switch]$NoSound,
    [switch]$SkipTest,
    [ValidateSet('auto', 'toast', 'popup')][string]$Mode,
    [string]$ClaudeDir  = (Join-Path $env:USERPROFILE '.claude'),
    [string]$InstallDir = (Join-Path $ClaudeDir 'claude-notification')
)

$ErrorActionPreference = 'Stop'
$settingsPath = Join-Path $ClaudeDir 'settings.json'
$srcDir       = Join-Path $PSScriptRoot 'scripts'

function Write-Step($m) { Write-Host "==> $m" -ForegroundColor Cyan }
function Write-Ok($m)   { Write-Host "    $m"   -ForegroundColor Green }
function Write-Note($m) { Write-Host "    ! $m" -ForegroundColor Yellow }

function Read-Settings {
    if (-not (Test-Path $settingsPath)) { return [PSCustomObject]@{} }
    # -Encoding UTF8 is not optional. settings.json is UTF-8 and can hold any
    # language; PS 5.1 reads as the ANSI code page by default, and since we
    # write UTF-8 back, every run would re-encode non-ASCII one layer deeper -
    # "düşmana" -> "dÃ¼ÅŸmana" -> worse - silently, and the JSON stays valid
    # so nothing complains. Measured: three installs took a real settings.json
    # from 69KB/0 mojibake to 101KB with every Turkish rule destroyed.
    $raw = Get-Content $settingsPath -Raw -Encoding UTF8
    if ([string]::IsNullOrWhiteSpace($raw)) { return [PSCustomObject]@{} }
    return ($raw | ConvertFrom-Json)
}

function Confirm-Prop($obj, [string]$name, $default) {
    if (-not ($obj.PSObject.Properties.Name -contains $name)) {
        $obj | Add-Member -NotePropertyName $name -NotePropertyValue $default
    }
}

# A hook group is "ours" if any of its commands calls claude-notify.ps1
function Test-OurGroup($grp) {
    foreach ($h in @($grp.hooks)) {
        if ($h.command -and $h.command -like '*claude-notify.ps1*') { return $true }
    }
    return $false
}

function Backup-Settings {
    if (Test-Path $settingsPath) {
        $bak = "$settingsPath.bak-$(Get-Date -Format 'yyyyMMdd-HHmmss')"
        Copy-Item $settingsPath $bak -Force
        Write-Ok "Backed up settings.json -> $(Split-Path $bak -Leaf)"
    }
}

function Save-Settings($s) {
    $json = $s | ConvertTo-Json -Depth 32
    $null = $json | ConvertFrom-Json    # validate before we overwrite anything
    [System.IO.File]::WriteAllText($settingsPath, $json, (New-Object System.Text.UTF8Encoding $false))
}

# ---------------------------------------------------------------------------
# Uninstall
# ---------------------------------------------------------------------------
if ($Uninstall) {
    Write-Step "Uninstalling ClaudeNotification"
    if (Test-Path $settingsPath) {
        $s = Read-Settings
        if (($s.PSObject.Properties.Name -contains 'hooks') -and $s.hooks) {
            Backup-Settings
            foreach ($ev in 'Notification', 'PermissionRequest', 'Stop') {
                if ($s.hooks.PSObject.Properties.Name -contains $ev) {
                    $kept = @(@($s.hooks.$ev) | Where-Object { -not (Test-OurGroup $_) })
                    if ($kept.Count -eq 0) { $s.hooks.PSObject.Properties.Remove($ev) }
                    else { $s.hooks.$ev = $kept }
                }
            }
            if (@($s.hooks.PSObject.Properties.Name).Count -eq 0) { $s.PSObject.Properties.Remove('hooks') }
            Save-Settings $s
            Write-Ok "Removed our Notification/PermissionRequest/Stop hooks (left everything else intact)"
        }
        else { Write-Note "No hooks block in settings.json; nothing to unmerge" }
    }
    if (Test-Path $InstallDir) {
        Remove-Item $InstallDir -Recurse -Force
        Write-Ok "Removed $InstallDir"
    }
    Write-Host ""
    Write-Host "Uninstalled. Restart Claude Code (or open /hooks) to unload." -ForegroundColor Green
    return
}

# ---------------------------------------------------------------------------
# Install
# ---------------------------------------------------------------------------
Write-Step "Installing ClaudeNotification"

# 1) copy scripts. Code is ours and always updates; config.json is the user's and
#    is handled below - re-running install is the documented way to update, so it
#    must never silently reset settings the README invites people to change.
New-Item -ItemType Directory -Path $InstallDir -Force | Out-Null
foreach ($f in 'claude-notify.ps1', 'gen-sound.ps1') {
    Copy-Item (Join-Path $srcDir $f) (Join-Path $InstallDir $f) -Force
}
Write-Ok "Copied scripts to $InstallDir"

# 2) config: defaults <- the user's existing values <- explicit flags. Merging by
#    key (rather than copying the file) keeps customisations across an upgrade
#    while still introducing any key a new version adds.
$cfgPath  = Join-Path $InstallDir 'config.json'
$c        = Get-Content (Join-Path $srcDir 'config.json') -Raw -Encoding UTF8 | ConvertFrom-Json
$kept     = @()
if (Test-Path $cfgPath) {
    try {
        # -Encoding UTF8: a custom `title` in any non-English language would
        # otherwise be re-encoded one layer deeper on every install.
        $old = Get-Content $cfgPath -Raw -Encoding UTF8 | ConvertFrom-Json
        foreach ($k in @($c.PSObject.Properties.Name)) {
            if (($old.PSObject.Properties.Name -contains $k) -and ($null -ne $old.$k)) {
                $c.$k = $old.$k
                $kept += $k
            }
        }
    }
    catch { Write-Note "config.json was unreadable - rewriting it with defaults" }
}
if ($Mode)    { $c.mode  = $Mode }
if ($NoSound) { $c.sound = $false }
[System.IO.File]::WriteAllText($cfgPath, ($c | ConvertTo-Json -Depth 8), (New-Object System.Text.UTF8Encoding $false))
if ($kept.Count) { Write-Ok "Kept your existing config.json ($($kept -join ', '))" }
else             { Write-Ok "Wrote config.json (mode=$($c.mode), sound=$($c.sound))" }

# clickToFocus forces the popup backend, so an upgrade can flip a toast user to
# popups without them changing anything. Say so rather than let them wonder.
if ($c.clickToFocus -and ($kept -notcontains 'clickToFocus')) {
    Write-Note "clickToFocus is ON: click a notification to bring this window forward."
    Write-Note "It uses the popup backend, not native toasts - a toast's click can't"
    Write-Note "be caught. Prefer toasts? Set clickToFocus:false in config.json."
}

# 3) generate the chime, but never overwrite one the user reshaped with
#    gen-sound.ps1 - delete notify.wav (or re-run gen-sound.ps1) to change it.
if (-not $NoSound) {
    $wav = Join-Path $InstallDir 'notify.wav'
    if (Test-Path $wav) {
        Write-Ok "Kept existing notify.wav (delete it to regenerate)"
    }
    else {
        & (Join-Path $InstallDir 'gen-sound.ps1') | Out-Null
        Write-Ok "Generated notify.wav"
    }
}

# 4) merge hooks into settings.json (non-destructive)
if (-not (Test-Path $ClaudeDir)) { New-Item -ItemType Directory -Path $ClaudeDir -Force | Out-Null }
Backup-Settings
$s = Read-Settings
Confirm-Prop $s 'hooks' ([PSCustomObject]@{})

$exe      = 'powershell -NoProfile -ExecutionPolicy Bypass -File'
$notifCmd = '{0} "{1}\claude-notify.ps1"' -f $exe, $InstallDir
$stopCmd  = '{0} "{1}\claude-notify.ps1" -Message "Task done"' -f $exe, $InstallDir

# Notification lists permission_prompt among its types, but the IDE extensions
# never emit it - they draw the permission dialog themselves and it never reaches
# the notification channel, so a Notification-only setup stays silent on exactly
# the prompt you most need to hear about. PermissionRequest fires there, so it
# owns the permission ping; Notification is matched down to everything else so a
# plain terminal (where permission_prompt does fire) doesn't get two popups.
$notifMatcher = 'idle_prompt|auth_success|agent_needs_input|elicitation_dialog'

$plan = @(
    @{ ev = 'Notification';      cmd = $notifCmd; matcher = $notifMatcher },
    @{ ev = 'PermissionRequest'; cmd = $notifCmd; matcher = $null },
    @{ ev = 'Stop';              cmd = $stopCmd;  matcher = $null }
)

foreach ($pair in $plan) {
    Confirm-Prop $s.hooks $pair.ev @()
    # async: fire-and-forget. On PermissionRequest this also means Claude Code
    # never reads our stdout, so the notifier cannot influence the allow/deny.
    $entry = @([PSCustomObject]@{ type = 'command'; command = $pair.cmd; async = $true })
    $group = if ($pair.matcher) { [PSCustomObject]@{ matcher = $pair.matcher; hooks = $entry } }
             else               { [PSCustomObject]@{ hooks = $entry } }
    $kept  = @(@($s.hooks.$($pair.ev)) | Where-Object { -not (Test-OurGroup $_) })   # drop our old copy => idempotent
    $kept += $group
    $s.hooks.$($pair.ev) = $kept
}
Write-Ok "Merged Notification + PermissionRequest + Stop hooks"

# 5) disableAllHooks guard
$dahOn = ($s.PSObject.Properties.Name -contains 'disableAllHooks') -and ($s.disableAllHooks -eq $true)
if ($dahOn) {
    if ($Force) {
        $s.disableAllHooks = $false
        Write-Ok "disableAllHooks was true -> set to false (-Force)"
    }
    else {
        Write-Note "disableAllHooks is TRUE in your settings.json - NO hooks will run."
        Write-Note "Re-run with -Force to flip it, or set it to false yourself."
    }
}

Save-Settings $s

Write-Host ""
Write-Host "Installed." -ForegroundColor Green
Write-Host "  scripts : $InstallDir"                     -ForegroundColor Gray
Write-Host "  settings: $settingsPath (backup created)"  -ForegroundColor Gray
Write-Host ""

# 6) show one notification so the user sees it working. Include a cwd so the test
#    ping exercises click-to-focus exactly like a real hook does.
if (-not $SkipTest) {
    $testPayload = [PSCustomObject]@{
        hook_event_name = 'Notification'
        cwd             = (Get-Location).Path
        message         = 'ClaudeNotification installed - click me to focus this window'
    } | ConvertTo-Json -Compress
    $testPayload | powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $InstallDir 'claude-notify.ps1')
}

Write-Host "Restart Claude Code (or open /hooks once) so the hooks load." -ForegroundColor Green
Write-Host "You'll get a ping when Claude asks permission, needs input, or finishes a turn." -ForegroundColor Green
