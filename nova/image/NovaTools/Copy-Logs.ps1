# SPDX-License-Identifier: BSD-2-Clause-Patent
# Copyright (c) 2026, Notime2d8
# Copy-Logs.ps1 - copies the Nova and Windows setup logs to NovaLogs\windows on
# the NOVA volume (FAT32) of the disk Windows runs from, so a PC can read them
# if Windows dies.
param([switch]$Quiet)
$ErrorActionPreference = 'Continue'
function Say([string]$t) { if (-not $Quiet) { Write-Host $t } }

# The other disk (microSD or eMMC) can have a NOVA volume too: only this one's.
$own = (Get-Partition -DriveLetter $env:SystemDrive.TrimEnd(':') -ErrorAction SilentlyContinue).DiskNumber
$vol = Get-Partition -DiskNumber $own -ErrorAction SilentlyContinue | Get-Volume -ErrorAction SilentlyContinue |
    Where-Object { $_.FileSystemLabel -eq 'NOVA' } | Select-Object -First 1
if (-not $vol) { Say 'No NOVA volume on this disk; logs stay in C:\NovaTools\Logs.'; return }
$root = if ($vol.DriveLetter -and $vol.DriveLetter -ne [char]0) { "$($vol.DriveLetter):\" } else { $vol.Path }
if (-not (Test-Path -LiteralPath (Join-Path $root 'NOVAPE.TAG'))) { Say "$root is not the Nova's volume."; return }
$out = Join-Path $root 'NovaLogs\windows'
New-Item -ItemType Directory -Force -Path $out | Out-Null

$logs = Join-Path $env:SystemDrive 'NovaTools\Logs'
if (Test-Path -LiteralPath $logs) { Copy-Item -Path (Join-Path $logs '*') -Destination $out -Recurse -Force }
$w = $env:SystemRoot
$files = @{
    'Panther-setupact.log' = "$w\Panther\setupact.log"; 'Panther-setuperr.log' = "$w\Panther\setuperr.log"
    'UnattendGC-setupact.log' = "$w\Panther\UnattendGC\setupact.log"; 'UnattendGC-setuperr.log' = "$w\Panther\UnattendGC\setuperr.log"
    'setupapi.dev.log' = "$w\INF\setupapi.dev.log"; 'setupapi.setup.log' = "$w\INF\setupapi.setup.log"
    'setupapi.offline.log' = "$w\INF\setupapi.offline.log"
}
foreach ($name in $files.Keys) {
    if (Test-Path -LiteralPath $files[$name]) { Copy-Item -LiteralPath $files[$name] -Destination (Join-Path $out $name) -Force }
}
foreach ($log in 'System', 'Application') {
    $tmp = Join-Path $env:TEMP "nova-$log.evtx"
    & wevtutil.exe epl $log $tmp /ow:true 2>$null
    if (Test-Path -LiteralPath $tmp) { Copy-Item -LiteralPath $tmp -Destination (Join-Path $out "$log.evtx") -Force; Remove-Item -LiteralPath $tmp -Force }
}
if (Test-Path -LiteralPath "$w\Minidump") { Copy-Item -LiteralPath "$w\Minidump" -Destination $out -Recurse -Force }
$vol | Write-VolumeCache -ErrorAction SilentlyContinue
Say "Logs copied to $out"
