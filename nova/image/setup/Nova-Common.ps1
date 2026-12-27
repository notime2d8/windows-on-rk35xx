# SPDX-License-Identifier: BSD-2-Clause-Patent
# Copyright (c) 2026, Notime2d8
# Shared by Nova-FirstSetup.ps1 and Nova-FirstLogon.ps1 (dot-sourced; $log is
# the caller's log file). Each line goes to C: and at once to the NOVA volume
# too, written through, so a crash leaves the last step readable on a PC.
$tools = Join-Path $env:SystemDrive 'NovaTools'
$setup = Join-Path $tools 'Setup'
New-Item -ItemType Directory -Force -Path (Join-Path $tools 'Logs') | Out-Null

function Get-NovaRoot {
    # The NOVA volume of the disk Windows runs from, or $null.
    try {
        $own = (Get-Partition -DriveLetter $env:SystemDrive.TrimEnd(':')).DiskNumber
        $v = Get-Partition -DiskNumber $own | Get-Volume -ErrorAction SilentlyContinue | Where-Object { $_.FileSystemLabel -eq 'NOVA' } | Select-Object -First 1
        if ($v) { if ($v.DriveLetter -and $v.DriveLetter -ne [char]0) { return "$($v.DriveLetter):\" } else { return $v.Path } }
    } catch { Write-Verbose "no NOVA volume: $_" }
    return $null
}
$novaRoot = Get-NovaRoot

function Add-Line([string]$path, [string]$line) {
    try {
        $f = New-Object IO.FileStream($path, [IO.FileMode]::Append, [IO.FileAccess]::Write, [IO.FileShare]::ReadWrite, 4096, [IO.FileOptions]::WriteThrough)
        try {
            $b = [Text.Encoding]::ASCII.GetBytes($line + "`r`n")
            $f.Write($b, 0, $b.Length)
            $f.Flush($true)
        } finally { $f.Dispose() }
    } catch { Write-Verbose "$path not written: $_" }
}
function Say([string]$text) {
    $line = '[{0}] {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $text
    Write-Host $line
    Add-Line $log $line
    if ($novaRoot) {
        $dir = Join-Path $novaRoot 'NovaLogs'
        if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir -ErrorAction SilentlyContinue | Out-Null }
        Add-Line (Join-Path $dir (Split-Path $log -Leaf)) $line
    }
}
function Invoke-Timed([string]$file, [string]$arguments, [int]$minutes) {
    # Runs a program, logs its output, returns its exit code or $null when it did not end in time.
    $out = Join-Path $env:TEMP 'nova-run.txt'
    $err = Join-Path $env:TEMP 'nova-run-err.txt'
    $p = Start-Process -FilePath $file -ArgumentList $arguments -PassThru -WindowStyle Hidden -RedirectStandardOutput $out -RedirectStandardError $err
    $null = $p.Handle      # keeps the exit code readable
    $ended = $p.WaitForExit($minutes * 60000)
    foreach ($f in $out, $err) {
        foreach ($l in @(Get-Content -LiteralPath $f -ErrorAction SilentlyContinue)) { if ($l.Trim()) { Say "      $($l.Trim())" } }
    }
    if (-not $ended) { return $null }
    return $p.ExitCode
}
