<#
    install.ps1 - Install / uninstall ClaudeNotification for Claude Code (Windows).

    Copies the notification scripts into ~/.claude/claude-notification, generates
    the chime, and NON-DESTRUCTIVELY merges the Notification + Stop hooks into
    ~/.claude/settings.json (a timestamped backup is written first). Re-running is
    idempotent. Nothing else in settings.json is touched.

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
    $raw = Get-Content $settingsPath -Raw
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
            foreach ($ev in 'Notification', 'Stop') {
                if ($s.hooks.PSObject.Properties.Name -contains $ev) {
                    $kept = @(@($s.hooks.$ev) | Where-Object { -not (Test-OurGroup $_) })
                    if ($kept.Count -eq 0) { $s.hooks.PSObject.Properties.Remove($ev) }
                    else { $s.hooks.$ev = $kept }
                }
            }
            if (@($s.hooks.PSObject.Properties.Name).Count -eq 0) { $s.PSObject.Properties.Remove('hooks') }
            Save-Settings $s
            Write-Ok "Removed our Notification/Stop hooks (left everything else intact)"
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

# 1) copy scripts
New-Item -ItemType Directory -Path $InstallDir -Force | Out-Null
foreach ($f in 'claude-notify.ps1', 'gen-sound.ps1', 'config.json') {
    Copy-Item (Join-Path $srcDir $f) (Join-Path $InstallDir $f) -Force
}
Write-Ok "Copied scripts to $InstallDir"

# 2) seed config from flags
if ($Mode -or $NoSound) {
    $cfgPath = Join-Path $InstallDir 'config.json'
    $c = Get-Content $cfgPath -Raw | ConvertFrom-Json
    if ($Mode)    { $c.mode = $Mode }
    if ($NoSound) { $c.sound = $false }
    [System.IO.File]::WriteAllText($cfgPath, ($c | ConvertTo-Json -Depth 8), (New-Object System.Text.UTF8Encoding $false))
    Write-Ok "config.json seeded (mode=$($c.mode), sound=$($c.sound))"
}

# 3) generate the chime
if (-not $NoSound) {
    & (Join-Path $InstallDir 'gen-sound.ps1') | Out-Null
    Write-Ok "Generated notify.wav"
}

# 4) merge hooks into settings.json (non-destructive)
if (-not (Test-Path $ClaudeDir)) { New-Item -ItemType Directory -Path $ClaudeDir -Force | Out-Null }
Backup-Settings
$s = Read-Settings
Confirm-Prop $s 'hooks' ([PSCustomObject]@{})

$exe      = 'powershell -NoProfile -ExecutionPolicy Bypass -File'
$notifCmd = '{0} "{1}\claude-notify.ps1"' -f $exe, $InstallDir
$stopCmd  = '{0} "{1}\claude-notify.ps1" -Message "Task done"' -f $exe, $InstallDir

foreach ($pair in @(@{ ev = 'Notification'; cmd = $notifCmd }, @{ ev = 'Stop'; cmd = $stopCmd })) {
    Confirm-Prop $s.hooks $pair.ev @()
    $group = [PSCustomObject]@{ hooks = @([PSCustomObject]@{ type = 'command'; command = $pair.cmd; async = $true }) }
    $kept  = @(@($s.hooks.$($pair.ev)) | Where-Object { -not (Test-OurGroup $_) })   # drop our old copy => idempotent
    $kept += $group
    $s.hooks.$($pair.ev) = $kept
}
Write-Ok "Merged Notification + Stop hooks"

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

# 6) show one notification so the user sees it working
if (-not $SkipTest) {
    '{"message":"ClaudeNotification installed successfully"}' |
        powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $InstallDir 'claude-notify.ps1')
}

Write-Host "Restart Claude Code (or open /hooks once) so the hooks load." -ForegroundColor Green
Write-Host "You'll get a ping when Claude needs input and when it finishes a turn." -ForegroundColor Green
