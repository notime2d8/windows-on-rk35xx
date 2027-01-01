# SPDX-License-Identifier: BSD-2-Clause-Patent
# Copyright (c) 2026, Notime2d8
# Nova-FirstLogon.ps1 - runs as SYSTEM from the task NovaFirstLogon at the first
# sign-in. Installs C:\NovaTools\Drivers\Desktop\* in the order of packages.json,
# the GPU driver last. A status report is written only when it does not run.
#
#   - One driver at a time, logged before and after. If Windows stops during
#     one, the next sign-in tries it once more; after a second stop it is left
#     out and the others go on.
#   - nova-skip.txt (on the NOVA volume or in C:\NovaTools), one package name
#     per line, leaves packages out: "gpu" the GPU driver, "all" everything.
#   - They are not in the driver store during Windows setup: a GPU driver that
#     starts there stalled the setup pages on another board.
#   - The video decoder, video encoder and NPU devices are there only while their options in
#     the firmware setup are on (the default); pnputil returns 259 otherwise.
# Log: C:\NovaTools\Logs\FirstLogon.log and NovaLogs\ on the NOVA volume.
$ErrorActionPreference = 'Stop'
$log = Join-Path $env:SystemDrive 'NovaTools\Logs\FirstLogon.log'
. (Join-Path $PSScriptRoot 'Nova-Common.ps1')
$task = 'NovaFirstLogon'
$doneFile = Join-Path $setup 'desktop-done.txt'
$nowFile = Join-Path $setup 'desktop-installing.txt'
$stoppedFile = Join-Path $setup 'desktop-stopped.txt'
# The same on the NOVA volume: C: can lose its last writes in a crash.
$nowFat = if ($novaRoot) { Join-Path $novaRoot 'NovaLogs\desktop-installing.txt' } else { $null }
$phaseFile = Join-Path $setup 'desktop-phase.txt'

# Setup signs in its own account (defaultuser0) first; wait for a real user's
# desktop. Returns $null then, otherwise why not (from the Vita Pro's script).
function Wait-Desktop {
    for ($i = 0; $i -lt 240; $i++) {
        $user = (Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue).UserName
        if ($user -like '*\defaultuser*') { return "sign-in of Windows setup itself ($user)" }
        $s = Get-ItemProperty 'HKLM:\SYSTEM\Setup' -ErrorAction SilentlyContinue
        $shell = Get-Process explorer -IncludeUserName -ErrorAction SilentlyContinue | Where-Object { $_.UserName -and $_.UserName -notlike '*\defaultuser*' }
        if ($shell -and $s.OOBEInProgress -ne 1 -and $s.SystemSetupInProgress -ne 1) { return $null }
        Start-Sleep -Seconds 5
    }
    return "no desktop after 20 minutes (user '$user')"
}
function Set-Flushed([string]$path, [string]$text) {
    if (Test-Path -LiteralPath $path) { Remove-Item -LiteralPath $path -Force }
    if ($text) { Add-Line $path $text }
}
function Set-Installing([string]$name) {
    Set-Flushed $nowFile $name
    if ($nowFat) { Set-Flushed $nowFat $name }
}
function Get-Lines([string]$path) {
    if (-not $path -or -not (Test-Path -LiteralPath $path)) { return @() }
    return @(Get-Content -LiteralPath $path | ForEach-Object { $_.Trim() } | Where-Object { $_ -and -not $_.StartsWith('#') })
}
function Status([string]$tag) {
    try {
        $code = Invoke-Timed (Join-Path $PSHOME 'powershell.exe') ('-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "{0}" -Tag {1}' -f (Join-Path $tools 'Get-NovaStatus.ps1'), $tag) 10
        if ($null -eq $code) { Say 'Status report: not finished after 10 minutes.' }
        & (Join-Path $tools 'Copy-Logs.ps1') -Quiet
    } catch { Say "Status report: $($_.Exception.Message)" }
}
# build.sh --ssh-key: before the drivers, so that the board can be reached while they install or when one fails.
function Set-Ssh {
    try {
        $svc = Get-Service sshd -ErrorAction SilentlyContinue
        if (-not (Test-Path -LiteralPath (Join-Path $tools 'RemoteAccess\nova_ed25519.pub')) -or ($svc -and $svc.Status -eq 'Running')) { return }
        Say 'SSH: this image carries a key; turning the SSH server on.'
        $code = Invoke-Timed (Join-Path $PSHOME 'powershell.exe') ('-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "{0}"' -f (Join-Path $tools 'RemoteAccess\Enable-NovaSsh.ps1')) 10
        if ($code -ne 0) { Say "SSH: not turned on (code $code)." }
    } catch { Say "SSH: $($_.Exception.Message)" }
}
# build.sh --wifi-profile: tried after each driver, because it needs the Wi-Fi driver. -Last says why it failed.
# -Last also tries for a minute and then deletes the folder either way: it holds the password in clear text.
function Set-WiFi([switch]$Last) {
    try {
        foreach ($x in @(Get-ChildItem (Join-Path $setup 'WiFi') -Filter *.xml -ErrorAction SilentlyContinue)) {
            for ($try = 1; ; $try++) {
                $r = & netsh.exe wlan add profile filename="$($x.FullName)" user=all
                if ($LASTEXITCODE -eq 0 -or -not $Last -or $try -ge 6) { break }
                Start-Sleep -Seconds 10
            }
            if ($LASTEXITCODE -eq 0) { Remove-Item -LiteralPath $x.FullName -Force; Say 'Wi-Fi: network added.' } elseif ($Last) { Say "Wi-Fi: not added ($r); add the network in Settings." }
        }
    } catch { if ($Last) { Say "Wi-Fi: $($_.Exception.Message)" } }
    finally { if ($Last) { Remove-Item -LiteralPath (Join-Path $setup 'WiFi') -Recurse -Force -ErrorAction SilentlyContinue } }
}
# 10-bit video (HEVC Main 10, VP9 profile 2, 10-bit AV1): off in the GPU driver
# by default. It reads the value when it starts, so this goes before it.
function Set-GpuVideo10Bit {
    try {
        $devices = @(Get-ChildItem -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Enum\ACPI\RKCP7410' -ErrorAction SilentlyContinue)
        if (-not $devices.Count) { Say '   10-bit video: no GPU device, not set.'; return }
        foreach ($d in $devices) {
            & reg.exe add "HKLM\SYSTEM\CurrentControlSet\Enum\ACPI\RKCP7410\$($d.PSChildName)\Device Parameters" /v UmdVideo10Bit /t REG_DWORD /d 1 /f | Out-Null
            Say "   10-bit video: on for GPU device $($d.PSChildName) (reg returned $LASTEXITCODE)."
        }
    } catch { Say "   10-bit video: not set: $($_.Exception.Message)" }
}
# Smart App Control off, before the restart that follows: Windows starts it in evaluation mode (2), from which it can
# switch itself on and block DXVK and other programs Microsoft does not know. On (1) is left alone: someone chose that.
function Disable-SmartAppControl {
    try {
        $now = (Get-ItemProperty -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control\CI\Policy' -ErrorAction SilentlyContinue).VerifiedAndReputablePolicyState
        if ($now -eq 1) { Say '   Smart App Control: on, left alone.'; return }
        & reg.exe add 'HKLM\SYSTEM\CurrentControlSet\Control\CI\Policy' /v VerifiedAndReputablePolicyState /t REG_DWORD /d 0 /f | Out-Null
        Say "   Smart App Control: off (reg returned $LASTEXITCODE)."
    } catch { Say "   Smart App Control: not set: $($_.Exception.Message)" }
}
# USB-C as it was tested on the board: the port driver does everything (Level 2; its INF starts at 0, read only) and
# the display driver takes monitors that are plugged in later (UsbcDp 2). Written last, for the restart that follows:
# both drivers read the values when they start, and both go back by themselves after failed starts.
function Set-UsbC([bool]$gpu) {
    try {
        $port = 'HKLM:\SYSTEM\CurrentControlSet\Services\novausbcpd'
        if (-not (Test-Path -LiteralPath $port)) { Say '   USB-C: port driver not installed, nothing set.'; return }
        & reg.exe add 'HKLM\SYSTEM\CurrentControlSet\Services\novausbcpd\Parameters' /v Level /t REG_DWORD /d 2 /f | Out-Null
        Say "   USB-C: port driver level 2 (reg returned $LASTEXITCODE)."
        if (-not $gpu) { return }
        foreach ($d in @(Get-ChildItem -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Enum\ACPI\RKCP7410' -ErrorAction SilentlyContinue)) {
            & reg.exe add "HKLM\SYSTEM\CurrentControlSet\Enum\ACPI\RKCP7410\$($d.PSChildName)\Device Parameters" /v UsbcDp /t REG_DWORD /d 2 /f | Out-Null
            Say "   USB-C monitors: on for GPU device $($d.PSChildName) (reg returned $LASTEXITCODE)."
        }
    } catch { Say "   USB-C: not set: $($_.Exception.Message)" }
}
# The Vulkan loader, which Windows does not have; a newer one from an installed program stays.
function Install-VulkanLoader {
    foreach ($f in @(@('vulkan-1-arm64x.dll', 'System32'), @('vulkan-1-x86.dll', 'SysWOW64'))) {
        $to = Join-Path $env:SystemRoot "$($f[1])\vulkan-1.dll"
        if (Test-Path -LiteralPath $to) { continue }
        try { Copy-Item -LiteralPath (Join-Path $tools "Vulkan\$($f[0])") -Destination $to; Say "   Vulkan loader copied to $($f[1])." }
        catch { Say "   Vulkan loader: $($f[1]) not done: $($_.Exception.Message)" }
    }
}
# RK3588 Control: speeds and temperatures. Its driver, rkclock, is one of the packages.
function Install-RkControl {
    try {
        $dir = Join-Path $env:ProgramFiles 'RkControl'
        $exe = Join-Path $dir 'RkControl.exe'
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        Copy-Item -Path (Join-Path $tools 'RkControl\*') -Destination $dir -Force
        $code = Invoke-Timed $exe '--profiles-on' 3
        if ($code -ne 0) { Say "   RK3588 Control: its power profiles were not set up (code $code)." }
        # In the start menu and on everyone's desktop.
        foreach ($link in (Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs'), [Environment]::GetFolderPath('CommonDesktopDirectory')) {
            $s = (New-Object -ComObject WScript.Shell).CreateShortcut((Join-Path $link 'RK3588 Control.lnk'))
            $s.TargetPath = $exe
            $s.Description = 'Speeds and temperatures of this computer'
            $s.Save()
        }
        Say '   RK3588 Control is in the start menu and on the desktop.'
    } catch { Say "   RK3588 Control: not done: $($_.Exception.Message)" }
}
# As the signed-in user, by a task that is removed again: this script is SYSTEM, which does not have the app, so
# Windows does not find it from here.
function Add-MediaPlayerShortcut {
    $name = 'NovaMediaPlayerShortcut'
    $link = Join-Path ([Environment]::GetFolderPath('CommonDesktopDirectory')) 'Media Player.lnk'
    try {
        $user = (Get-CimInstance Win32_ComputerSystem).UserName
        if (-not $user) { throw 'nobody is signed in' }
        $run = New-ScheduledTaskAction -Execute (Join-Path $PSHOME 'powershell.exe') -Argument ('-NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File "{0}" -WaitSeconds 60' -f (Join-Path $PSScriptRoot 'New-MediaPlayerShortcut.ps1'))
        $who = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Highest
        $set = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Minutes 3)
        Register-ScheduledTask -TaskName $name -Action $run -Principal $who -Settings $set -Force | Out-Null
        Start-ScheduledTask -TaskName $name
        for ($i = 0; $i -lt 45 -and -not (Test-Path -LiteralPath $link); $i++) { Start-Sleep -Seconds 2 }
        if (Test-Path -LiteralPath $link) { Say '   Media Player is on the desktop.' }
        else { Say "   Media Player shortcut: not made (code $((Get-ScheduledTaskInfo -TaskName $name).LastTaskResult))." }
    } catch { Say "   Media Player shortcut: $($_.Exception.Message)" }
    finally { Unregister-ScheduledTask -TaskName $name -Confirm:$false -ErrorAction SilentlyContinue }
}
# 32-bit Direct3D 8 and 9 games through DXVK: the GPU driver has no Direct3D 9. Windows' own files are kept in
# the program's folder; DxvkSwap.exe --off puts them back. The task repeats it at every start, because a Windows
# update can bring its files back. Only with the GPU driver: DXVK needs its Vulkan driver.
function Install-DxvkSwap([bool]$gpu) {
    if (-not $gpu) { Say '   DXVK: no GPU driver, left out.'; return }
    try {
        $dir = Join-Path $env:ProgramFiles 'DxvkSwap'
        $exe = Join-Path $dir 'DxvkSwap.exe'
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        Copy-Item -Path (Join-Path $tools 'DxvkSwap\*') -Destination $dir -Recurse -Force
        $code = Invoke-Timed $exe '--on' 2
        $set = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Minutes 5)
        $at = New-ScheduledTaskTrigger -AtStartup
        $at.Delay = 'PT1M'      # the card is busy with the sign-in until then
        Register-ScheduledTask -TaskName 'DxvkSwap' -User 'SYSTEM' -RunLevel Highest -Settings $set -Force `
            -Action (New-ScheduledTaskAction -Execute $exe) -Trigger $at | Out-Null
        if ($code -eq 0) { Say '   DXVK: on for 32-bit Direct3D 8 and 9 programs.' }
        else { Say "   DXVK: not all of it was set up (code $code); tried again at every start." }
    } catch { Say "   DXVK: not done: $($_.Exception.Message)" }
}
# Direct3D 12 games through vkd3d-proton: the GPU driver has none. The task runs as the signed-in user, with
# normal rights, and puts the files beside the games it finds. RK3588 Control turns it off.
function Install-D3d12Games([bool]$gpu) {
    if (-not $gpu) { Say '   Direct3D 12: no GPU driver, left out.'; return }
    try {
        $dir = Join-Path $env:ProgramFiles 'D3d12Games'
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        Copy-Item -Path (Join-Path $tools 'D3d12Games\*') -Destination $dir -Recurse -Force
        $set = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Hours 1)
        $at = New-ScheduledTaskTrigger -AtLogOn
        $at.Repetition = (New-ScheduledTaskTrigger -Once -At (Get-Date) -RepetitionInterval (New-TimeSpan -Minutes 1)).Repetition
        $who = New-ScheduledTaskPrincipal -GroupId 'S-1-5-32-545' -RunLevel Limited
        Register-ScheduledTask -TaskName 'D3d12Games' -Principal $who -Settings $set -Trigger $at -Force `
            -Action (New-ScheduledTaskAction -Execute (Join-Path $dir 'D3d12Games.exe')) | Out-Null
        Say '   Direct3D 12: on for the games that are found.'
    } catch { Say "   Direct3D 12: not done: $($_.Exception.Message)" }
}
# Visual C++ and the older DirectX files that games expect: after the restart, once there is internet.
function Install-GameRuntimes {
    try {
        $set = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -RunOnlyIfNetworkAvailable -StartWhenAvailable `
            -ExecutionTimeLimit (New-TimeSpan -Hours 4) -RestartCount 10 -RestartInterval (New-TimeSpan -Minutes 5)
        $at = New-ScheduledTaskTrigger -AtStartup
        $at.Delay = 'PT2M'
        $file = Join-Path $PSScriptRoot 'Nova-GameRuntimes.ps1'
        Register-ScheduledTask -TaskName 'NovaGameRuntimes' -User 'SYSTEM' -RunLevel Highest -Settings $set -Trigger $at -Force `
            -Action (New-ScheduledTaskAction -Execute (Join-Path $PSHOME 'powershell.exe') -Argument "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$file`"") | Out-Null
        Say '   Game runtimes: installed from Microsoft after the restart, once there is internet.'
    } catch { Say "   Game runtimes: not set up: $($_.Exception.Message)" }
}
# The video encoder for programs that record: opens its driver (package rkvenc) to them and registers it with Windows.
# encoder.ps1 records a second of each kind first and leaves everything as it was when that fails.
function Install-VideoEncoder {
    try {
        $dev = Get-PnpDevice -InstanceId 'ACPI\RKCP0580\*' -PresentOnly -ErrorAction SilentlyContinue | Select-Object -First 1
        if (-not $dev -or $dev.Status -ne 'OK') { return }      # its firmware option is off, or the package was left out
        $code = Invoke-Timed (Join-Path $PSHOME 'powershell.exe') ('-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "{0}" -On' -f (Join-Path $tools 'VideoEncoder\encoder.ps1')) 2
        if ($code -eq 0) { Say '   Video encoder: on.' } else { Say "   Video encoder: not turned on (code $code)." }
    } catch { Say "   Video encoder: not done: $($_.Exception.Message)" }
}
# Pin Control: the 40-pin header as a picture. One program, nothing else to set up.
function Install-PinControl {
    try {
        $dir = Join-Path $env:ProgramFiles 'PinControl'
        $exe = Join-Path $dir 'PinControl.exe'
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        Copy-Item -Path (Join-Path $tools 'PinControl\*') -Destination $dir -Force
        foreach ($link in (Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs'), [Environment]::GetFolderPath('CommonDesktopDirectory')) {
            $s = (New-Object -ComObject WScript.Shell).CreateShortcut((Join-Path $link 'Pin Control.lnk'))
            $s.TargetPath = $exe
            $s.Description = 'The pins of the 40-pin header'
            $s.Save()
        }
        Say '   Pin Control is in the start menu and on the desktop.'
    } catch { Say "   Pin Control: not done: $($_.Exception.Message)" }
}
function Install-Package($p) {
    $dir = Join-Path $tools "Drivers\Desktop\$($p.name)"
    $infs = @(Get-ChildItem -LiteralPath $dir -Filter *.inf -Recurse -ErrorAction SilentlyContinue)
    if ($p.inf) { $infs = @($infs | Where-Object { $_.Name -eq $p.inf }) }
    if (-not $infs.Count) { Say "   $($p.name): no INF in $dir"; return $false }
    if ($p.gpu) {
        # The GPU's own firmware must be there before the driver starts.
        $fw = Get-ChildItem -LiteralPath (Join-Path $tools 'Drivers') -Filter mali_csffw.bin -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($fw) {
            Copy-Item -LiteralPath $fw.FullName -Destination (Join-Path $env:SystemRoot 'System32\drivers\mali_csffw.bin') -Force
            Say '   mali_csffw.bin copied to System32\drivers.'
        } elseif (-not (Test-Path -LiteralPath (Join-Path $env:SystemRoot 'System32\drivers\mali_csffw.bin'))) {
            Say '   mali_csffw.bin is missing: the GPU driver is not installed.'
            return $false
        }
    }
    foreach ($inf in $infs) {
        Say "   $($p.name): pnputil /add-driver $($inf.Name) /install"
        $code = Invoke-Timed (Join-Path $env:SystemRoot 'System32\pnputil.exe') ('/add-driver "{0}" /install' -f $inf.FullName) 8
        if ($null -eq $code) { Say "   $($p.name): pnputil has not ended after 8 minutes."; return $null }
        # 0 done, 259 no such device or nothing better, 3010/1641 done after a restart.
        Say "   $($p.name): pnputil returned $code"
        if ($code -notin 0, 259, 3010, 1641) { return $false }
    }
    return $true
}

# The RG Vita Pro's clean-up (Tune\VitaTune.ps1), once: ads, suggestions, Widgets, the Copilot button, telemetry and
# background tasks. Here and not in setup, because its per-user values only reach a user who is signed in.
# Tune\NovaTune-Undo.cmd puts everything back.
function Enable-Tune {
    $ps1 = Join-Path $tools 'Tune\VitaTune.ps1'
    $mark = Join-Path $setup 'tune-done.txt'
    if ((Test-Path -LiteralPath $mark) -or -not (Test-Path -LiteralPath $ps1)) { return }
    Say 'Clean-up: turning off ads, suggestions and background tasks (two to three minutes).'
    $code = Invoke-Timed (Join-Path $PSHOME 'powershell.exe') ('-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "{0}" -Mode apply' -f $ps1) 10
    Say "   returned $code; $(Get-Content (Join-Path $tools 'Tune\tune-log.txt') -Tail 1 -ErrorAction SilentlyContinue). Log: C:\NovaTools\Tune\tune-log.txt"
    if ($null -ne $code) { Set-Flushed $mark 'done' }
}
# Copilot comes from Windows\InboxApps at an account's first sign-in. Nova-FirstSetup.ps1 keeps it out; this removes a
# copy that still arrived.
function Remove-Copilot {
    foreach ($p in @(Get-AppxPackage -AllUsers -Name 'Microsoft.Copilot' -ErrorAction SilentlyContinue)) {
        Remove-AppxPackage -Package $p.PackageFullName -AllUsers -ErrorAction Stop
        Say "Copilot: removed $($p.PackageFullName)."
    }
}
# Sound goes to the monitor, not to the headphone jack Windows picks. Once, after the GPU driver: the user's later choice stays.
function Set-SoundOutput {
    $mark = Join-Path $setup 'sound-done.txt'
    if (Test-Path -LiteralPath $mark) { return }
    try {
        $code = Invoke-Timed (Join-Path $PSHOME 'powershell.exe') ('-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "{0}"' -f (Join-Path $tools 'NovaSoundOutput.ps1')) 2
        if ($code -eq 0) { Set-Flushed $mark 'done' }
    } catch { Say "Sound output: $($_.Exception.Message)" }
}
# The 5-second boot menu (safe mode, rescue) is for a GPU driver that shows nothing. Someone who shut Windows down from
# the Start menu saw a picture, so then it goes: Windows starts at once. $since: the log's last entry before that.
function Test-SeenPicture([long]$since) {
    foreach ($e in @(Get-WinEvent -LogName System -FilterXPath "*[System[EventID=1074 and EventRecordID>$since]]" -ErrorAction SilentlyContinue)) {
        if ("$($e.Properties[0].Value)" -match '\\(StartMenuExperienceHost|explorer)\.exe') { return $true }
    }
    return $false
}
function Disable-BootMenu {
    & bcdedit.exe /timeout 0 | Out-Null
    if ($LASTEXITCODE) { throw "bcdedit returned $LASTEXITCODE" }
    & bcdedit.exe /deletevalue '{bootmgr}' displaybootmenu | Out-Null      # an error only means it was not set
    Say 'Boot menu: off, Windows starts at once. "bcdedit /timeout 5" as administrator brings it back.'
}
function Test-Gpu { [bool]@(Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.InstanceId -like 'ACPI\RKCP7410*' -and $_.Status -eq 'OK' }).Count }
function Clear-Windows {
    try { Enable-Tune } catch { Say "Clean-up: $($_.Exception.Message)" }
    try { Remove-Copilot } catch { Say "Copilot: $($_.Exception.Message)" }
}

try {
    $phase = "$(@(Get-Lines $phaseFile)[0])"
    # Everything is installed; only the boot menu is left (each sign-in until it is off).
    if ($phase -match '^boot-menu (\d+)$') {
        if (-not (Test-SeenPicture ([long]$Matches[1]))) { exit 0 }
        Disable-BootMenu
        Unregister-ScheduledTask -TaskName $task -TaskPath '\' -Confirm:$false -ErrorAction SilentlyContinue
        exit 0
    }
    # After the restart that follows the GPU driver.
    if ($phase -eq 'after-gpu') {
        $why = Wait-Desktop
        if ($why) { Say "Waiting for the next sign-in: $why."; exit 0 }
        Say 'Signed in after the last driver.'
        Start-Sleep -Seconds 10
        & (Join-Path $tools 'NovaBootDrivers.ps1') | ForEach-Object { Say "   $_" }
        Clear-Windows
        Set-SoundOutput
        if (Test-Gpu) {
            $last = Get-WinEvent -LogName System -MaxEvents 1 -ErrorAction SilentlyContinue
            Set-Flushed $phaseFile "boot-menu $([long]$last.RecordId)"
            Say 'All done.'
        } else {
            Unregister-ScheduledTask -TaskName $task -TaskPath '\' -Confirm:$false -ErrorAction SilentlyContinue
            Say 'All done, but the GPU driver does not run: the boot menu stays, and a report goes to the Desktop.'
            Status 'no-gpu'
        }
        try { & (Join-Path $tools 'Copy-Logs.ps1') -Quiet } catch { Say "Logs not copied: $($_.Exception.Message)" }
        exit 0
    }

    $why = Wait-Desktop
    if ($why) { Say "Waiting for the next sign-in: $why."; exit 0 }
    Say 'First sign-in: desktop drivers.'
    & (Join-Path $setup 'Set-NovaClock.ps1') | ForEach-Object { Say "   $_" }
    & (Join-Path $tools 'NovaBootDrivers.ps1') | ForEach-Object { Say "   $_" }
    Set-Ssh
    Start-Sleep -Seconds 10          # let the desktop finish drawing

    foreach ($cer in @(Get-ChildItem (Join-Path $tools 'Certs') -Filter *.cer -ErrorAction SilentlyContinue)) {
        foreach ($store in 'Root', 'TrustedPublisher') { & certutil.exe -f -addstore $store $cer.FullName | Out-Null }
    }

    Clear-Windows

    $skip = @(Get-Lines (Join-Path $tools 'nova-skip.txt'))
    if ($novaRoot) { $skip += Get-Lines (Join-Path $novaRoot 'nova-skip.txt') }
    # @(): a function's one-line list comes back as a plain string, and + would join two of them.
    $done = @(Get-Lines $doneFile)
    # A name left in this file means Windows stopped while that driver installed. Once can be a power cut: one more try.
    foreach ($bad in @(@(Get-Lines $nowFile) + @(Get-Lines $nowFat) | Select-Object -Unique)) {
        if (@(Get-Lines $stoppedFile) -notcontains $bad) {
            Add-Line $stoppedFile $bad
            Say "   Windows stopped while $bad was being installed; it is tried once more."
            continue
        }
        Say "   Windows stopped twice while $bad was being installed; it is left out from now on."
        Add-Line $doneFile $bad
        $done += $bad
    }
    Set-Installing ''

    $json = Get-Content -LiteralPath (Join-Path $tools 'packages.json') -Raw | ConvertFrom-Json
    $list = if ($json.packages) { $json.packages } else { $json }
    $packages = @(foreach ($p in $list) {
        if ("$($p.stage)" -notlike 'desktop*') { continue }
        [pscustomobject]@{ name = "$($p.name)"; order = [int]$p.order; inf = "$($p.inf)"; gpu = ("$($p.name)" -match '^mali'); off = ($p.install -eq $false -or $p.enabled -eq $false) }
    }) | Sort-Object gpu, order, name          # the GPU always last

    $gpuInstalled = $false
    foreach ($p in $packages) {
        if ($done -contains $p.name) { Say "   $($p.name): dealt with before"; continue }
        if ($p.off) { Say "   $($p.name): off in packages.json"; continue }
        if ($skip -contains 'all' -or $skip -contains $p.name -or ($p.gpu -and $skip -contains 'gpu')) { Say "   $($p.name): left out by nova-skip.txt"; continue }
        if ($p.gpu) {
            Say 'Everything but the GPU driver is done.'
            Set-WiFi -Last
            Set-GpuVideo10Bit
            Install-VulkanLoader
            Say 'Installing the GPU driver. The screen can blink or go black for a moment.'
        }
        Set-Installing $p.name
        $ok = Install-Package $p
        Set-Installing ''
        Add-Line $doneFile $p.name
        if ($null -eq $ok) { Say 'Stopping here; restart Windows to go on with the rest.'; exit 0 }
        if ($p.gpu -and $ok) { $gpuInstalled = $true }
        if (-not $p.gpu) { Set-WiFi }
        Start-Sleep -Seconds 1
    }

    Set-WiFi -Last       # when there was no GPU driver to install
    Install-RkControl
    Install-PinControl
    Install-VideoEncoder
    Add-MediaPlayerShortcut
    Disable-SmartAppControl
    $gpu = $gpuInstalled -or (Test-Gpu)      # not for one that was left out or refused
    Install-DxvkSwap $gpu
    Install-D3d12Games $gpu
    Install-GameRuntimes
    Set-UsbC $gpu
    Set-Flushed $phaseFile 'after-gpu'
    Say "Drivers done (GPU driver installed: $gpuInstalled). Restarting in 30 seconds."
    try { & (Join-Path $tools 'Copy-Logs.ps1') -Quiet } catch { Say "Logs not copied: $($_.Exception.Message)" }
    # No double quotes in the text: Windows PowerShell passes them on unescaped, shutdown.exe then sees extra words
    # and refuses (the first run never restarted).
    & shutdown.exe /r /t 30 /c 'The Nova restarts in 30 seconds to finish its drivers. If the screen stays black afterwards, switch it off and on and pick safe mode in the boot menu, then run C:\NovaTools\NovaGpuOff.cmd as administrator.'
    if ($LASTEXITCODE -ne 0) { Say "shutdown.exe returned $LASTEXITCODE; restarting with Restart-Computer."; Start-Sleep -Seconds 30; Restart-Computer -Force }
} catch {
    Say "FAILED: $($_.Exception.Message) (line $($_.InvocationInfo.ScriptLineNumber))"
}
exit 0
