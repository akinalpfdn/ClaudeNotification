# Procedurally synthesizes a soft two-note chime into notify.wav (16-bit mono PCM).
# No stock assets - every sample is computed. Re-run with different params to
# reshape the sound (louder/softer, higher/lower, longer/shorter tail).
param(
    [string]$OutPath = (Join-Path $PSScriptRoot 'notify.wav'),
    [double]$Amp     = 0.20,       # overall loudness (0..1); lower = softer
    [double]$Freq1   = 587.33,     # note 1 - D5
    [double]$Freq2   = 783.99,     # note 2 - G5 (gentle rising fourth)
    [double]$Decay   = 4.0         # higher = shorter, tighter tail
)

$sr = 44100

function Add-Tone {
    param($buf, [double]$startSec, [double]$freq, [double]$durSec, [double]$amp, [int]$sr, [double]$decay)
    $start = [int]($startSec * $sr)
    $n     = [int]($durSec  * $sr)
    for ($i = 0; $i -lt $n; $i++) {
        $idx = $start + $i
        if ($idx -ge $buf.Length) { break }
        $t      = $i / $sr
        $env    = [math]::Exp(-$decay * $t / $durSec)      # smooth exponential fade-out
        $attack = [math]::Min(1.0, $t / 0.012)             # 12 ms fade-in => no click
        $wave   = [math]::Sin(2 * [math]::PI * $freq * $t) + 0.12 * [math]::Sin(4 * [math]::PI * $freq * $t)
        $buf[$idx] += $amp * $env * $attack * $wave
    }
}

$total = [int](0.75 * $sr)
$buf   = New-Object 'double[]' $total
Add-Tone $buf 0.00 $Freq1 0.45 $Amp $sr $Decay
Add-Tone $buf 0.13 $Freq2 0.58 $Amp $sr $Decay

# Convert to little-endian 16-bit PCM with a hard clamp
$pcm = New-Object 'byte[]' ($total * 2)
for ($i = 0; $i -lt $total; $i++) {
    $v = $buf[$i]
    if ($v -gt 1) { $v = 1 } elseif ($v -lt -1) { $v = -1 }
    $s = [int][math]::Round($v * 32767)
    $pcm[$i * 2]     = [byte]($s -band 0xFF)
    $pcm[$i * 2 + 1] = [byte](($s -shr 8) -band 0xFF)
}

# Wrap in a RIFF/WAVE container
$ms = New-Object System.IO.MemoryStream
$bw = New-Object System.IO.BinaryWriter $ms
$bw.Write([System.Text.Encoding]::ASCII.GetBytes('RIFF'))
$bw.Write([int](36 + $pcm.Length))
$bw.Write([System.Text.Encoding]::ASCII.GetBytes('WAVE'))
$bw.Write([System.Text.Encoding]::ASCII.GetBytes('fmt '))
$bw.Write([int]16)
$bw.Write([int16]1)               # PCM
$bw.Write([int16]1)               # mono
$bw.Write([int]$sr)
$bw.Write([int]($sr * 2))         # byte rate
$bw.Write([int16]2)               # block align
$bw.Write([int16]16)              # bits per sample
$bw.Write([System.Text.Encoding]::ASCII.GetBytes('data'))
$bw.Write([int]$pcm.Length)
$bw.Write($pcm)
$bw.Flush()
[System.IO.File]::WriteAllBytes($OutPath, $ms.ToArray())
$bw.Dispose(); $ms.Dispose()
Write-Output ("wrote " + $OutPath + " (" + [math]::Round((Get-Item $OutPath).Length / 1KB, 1) + " KB)")
