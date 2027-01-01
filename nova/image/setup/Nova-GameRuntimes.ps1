# SPDX-License-Identifier: BSD-2-Clause-Patent
# Copyright (c) 2026, Notime2d8
# Nova-GameRuntimes.ps1 - runs as SYSTEM from the task NovaGameRuntimes at every start until it is done.
# Installs what many games expect and Windows lacks: Visual C++ 2010 to 2022 for 32-bit and x64 programs, and the
# DirectX files of June 2010 (d3dx9_*, xinput1_3, XAudio2_7). From Microsoft's own servers, so it waits for the
# internet; a file is only started when it carries Microsoft's valid signature. Using it accepts Microsoft's licence
# terms for them. NovaTools\no-game-runtimes.txt leaves it out.
# Log: C:\NovaTools\Logs\GameRuntimes.log
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$log = Join-Path $env:SystemDrive 'NovaTools\Logs\GameRuntimes.log'
. (Join-Path $PSScriptRoot 'Nova-Common.ps1')
$task = 'NovaGameRuntimes'
$dir = Join-Path $env:SystemDrive 'NovaTools\GameRuntimes'      # only administrators may write here
$doneFile = Join-Path $setup 'game-runtimes-done.txt'
$ms = 'https://download.microsoft.com/download'
$new = '/install', '/quiet', '/norestart'
$old = '/q', '/norestart'
$list = @(
    @('vc14_x86', 'https://aka.ms/vs/17/release/vc_redist.x86.exe', $new),
    @('vc14_x64', 'https://aka.ms/vs/17/release/vc_redist.x64.exe', $new),
    @('vc13_x86', 'https://aka.ms/highdpimfc2013x86enu', $new),
    @('vc13_x64', 'https://aka.ms/highdpimfc2013x64enu', $new),
    @('vc12_x86', "$ms/1/6/B/16B06F60-3B20-4FF2-B699-5E9B7962F9AE/VSU_4/vcredist_x86.exe", $new),
    @('vc12_x64', "$ms/1/6/B/16B06F60-3B20-4FF2-B699-5E9B7962F9AE/VSU_4/vcredist_x64.exe", $new),
    @('vc10_x86', "$ms/1/6/5/165255E7-1014-4D0A-B094-B6A430A6BFFC/vcredist_x86.exe", $old),
    @('vc10_x64', "$ms/1/6/5/165255E7-1014-4D0A-B094-B6A430A6BFFC/vcredist_x64.exe", $old),
    @('dx2010', "$ms/8/4/A/84A35BF1-DAFE-4AE8-82AF-AD2AE20B6B14/directx_Jun2010_redist.exe", $null)
)
function Test-Microsoft([string]$path) {
    $s = Get-AuthenticodeSignature -LiteralPath $path
    return $s.Status -eq 'Valid' -and $s.SignerCertificate.Subject -match '(^|, )O=Microsoft Corporation(,|$)'
}
# 0 done, 3010 done after a restart, 1638 and 5100 a newer one is there. $null: not finished in time.
function Start-Setup([string]$exe, [string[]]$arguments, [int]$minutes) {
    $code = Invoke-Timed $exe ($arguments -join ' ') $minutes
    Say "   $(Split-Path $exe -Leaf): $(if ($null -eq $code) { "not finished after $minutes minutes" } else { "code $code" })"
    return $code -in 0, 3010, 1638, 5100
}
try {
    if (Test-Path -LiteralPath (Join-Path $env:SystemDrive 'NovaTools\no-game-runtimes.txt')) {
        Say 'Game runtimes: left out by no-game-runtimes.txt.'
        Unregister-ScheduledTask -TaskName $task -Confirm:$false -ErrorAction SilentlyContinue
        exit 0
    }
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    $done = @(if (Test-Path -LiteralPath $doneFile) { Get-Content -LiteralPath $doneFile })
    $left = 0
    foreach ($one in $list) {
        $name, $url, $arguments = $one
        if ($done -contains $name) { continue }
        $ok = $false
        $exe = Join-Path $dir "$name.exe"
        try {
            & curl.exe -sfL --proto '=https' --proto-redir '=https' --retry 3 --max-time 1200 -o $exe $url
            if ($LASTEXITCODE -ne 0) { Say "   ${name}: not downloaded (curl $LASTEXITCODE); tried again at the next start." }
            elseif (-not (Test-Microsoft $exe)) { Say "   ${name}: not signed by Microsoft, not started." }
            elseif ($arguments) { $ok = Start-Setup $exe $arguments 15 }
            else {
                $dx = Join-Path $dir 'dx'
                $ok = (Start-Setup $exe @('/Q', '/C', "/T:$dx") 15) -and (Test-Microsoft (Join-Path $dx 'DXSETUP.exe')) -and
                    (Start-Setup (Join-Path $dx 'DXSETUP.exe') @('/silent') 60)
            }
        } catch { Say "   ${name}: $($_.Exception.Message)" }
        if ($ok) { Add-Line $doneFile $name } else { $left++ }
        Remove-Item -LiteralPath $exe -Force -ErrorAction SilentlyContinue
    }
    Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue
    if ($left) { Say "Game runtimes: $left left for the next start." }
    else {
        Say 'Game runtimes: all installed.'
        Unregister-ScheduledTask -TaskName $task -Confirm:$false -ErrorAction SilentlyContinue
    }
} catch { Say "Game runtimes: FAILED: $($_.Exception.Message) (line $($_.InvocationInfo.ScriptLineNumber))" }
exit 0
