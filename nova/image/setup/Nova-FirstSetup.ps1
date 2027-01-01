# SPDX-License-Identifier: BSD-2-Clause-Patent
# Copyright (c) 2026, Notime2d8
# Nova-FirstSetup.ps1 - runs once as SYSTEM from SetupComplete.cmd, at the end
# of Windows setup and before the first sign-in. Every step is logged; a failed
# one does not stop the others. Can be run again by hand as administrator.
# Based on the RG Vita Pro's Vita-FirstSetup.ps1.
# Log: C:\NovaTools\Logs\FirstSetup.log and NovaLogs\ on the NOVA volume.
$ErrorActionPreference = 'Stop'
$log = Join-Path $env:SystemDrive 'NovaTools\Logs\FirstSetup.log'
. (Join-Path $PSScriptRoot 'Nova-Common.ps1')

$failed = New-Object System.Collections.Generic.List[string]
function Step([string]$name, [scriptblock]$body) {
    Say "== $name"
    try {
        & $body 2>&1 | ForEach-Object { if ("$_".Trim()) { Say "   $_" } }
    } catch {
        Say "   FAILED: $($_.Exception.Message)"
        $failed.Add($name)
    }
}

Say 'First setup starts.'
Step 'Only administrators change C:\NovaTools' {
    # Folders in C:\ let every signed-in user write; tasks run scripts from this one with full rights.
    & icacls.exe (Join-Path $env:SystemDrive 'NovaTools') /inheritance:r /grant:r '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' '*S-1-5-32-545:(OI)(CI)RX' /q
    if ($LASTEXITCODE) { throw "icacls returned $LASTEXITCODE" }
}

# Registered before the long steps, so that a first setup that is cut off still gets its drivers at the sign-in.
$signIn = 'Desktop drivers at the first sign-in'
$signInTask = {
    $arg = '-NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File "{0}"' -f (Join-Path $setup 'Nova-FirstLogon.ps1')
    $action = New-ScheduledTaskAction -Execute (Join-Path $PSHOME 'powershell.exe') -Argument $arg
    $principal = New-ScheduledTaskPrincipal -UserId 'S-1-5-18' -LogonType ServiceAccount -RunLevel Highest
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Hours 2)
    Register-ScheduledTask -TaskName 'NovaFirstLogon' -TaskPath '\' -Action $action -Trigger (New-ScheduledTaskTrigger -AtLogOn) -Principal $principal -Settings $settings `
        -Description 'Indiedroid Nova: installs the desktop drivers at the first sign-in, the GPU driver last, then removes itself.' -Force | Out-Null
    'task NovaFirstLogon registered'
}
Step $signIn $signInTask

Step 'Clock' { & (Join-Path $setup 'Set-NovaClock.ps1'); "UTC now $([datetime]::UtcNow.ToString('s'))" }

# Without a battery the clock chip starts at the firmware's date after every power cut. Windows alone
# corrects at most 15 hours, and only once a week.
Step 'Internet time' {
    $time = 'HKLM\SYSTEM\CurrentControlSet\Services\W32Time'
    & reg.exe add "$time\Config" /v MaxPosPhaseCorrection /t REG_DWORD /d 4294967295 /f | Out-Null
    if ($LASTEXITCODE) { throw "reg returned $LASTEXITCODE" }
    # The first try can come before the name lookup works: again after 1 minute, not 15.
    & reg.exe add "$time\TimeProviders\NtpClient" /v ResolvePeerBackoffMinutes /t REG_DWORD /d 1 /f | Out-Null
    & sc.exe triggerinfo w32time start/networkon | Out-Null
    if ($LASTEXITCODE) { throw "sc returned $LASTEXITCODE" }
    'fetched whenever a network comes up'
}

Step 'Grow C: to the end of the disk' {
    # The same for a microSD card and an eMMC module.
    $part = Get-Partition -DriveLetter $env:SystemDrive.TrimEnd(':')
    $max = ($part | Get-PartitionSupportedSize).SizeMax
    if ($max -gt $part.Size + 64MB) {
        $part | Resize-Partition -Size $max
        'C: grown from {0:n1} GB to {1:n1} GB' -f ($part.Size / 1GB), ($max / 1GB)
    } else { 'C: already reaches the end ({0:n1} GB)' -f ($part.Size / 1GB) }
}

Step 'Storage drivers of both disks start with the kernel' { & (Join-Path $tools 'NovaBootDrivers.ps1') }

Step 'No drive letters for another system on the eMMC' {
    $file = Join-Path $setup 'Nova-EmmcLetters.ps1'
    $action = New-ScheduledTaskAction -Execute (Join-Path $PSHOME 'powershell.exe') -Argument "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$file`""
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Minutes 5)
    Register-ScheduledTask -TaskName 'NovaEmmcLetters' -User 'SYSTEM' -RunLevel Highest -Settings $settings -Action $action -Force `
        -Trigger (New-ScheduledTaskTrigger -AtStartup) | Out-Null
    & $file
}

Step 'Boot menu' {
    # Windows setup drops the safe mode entry of deploy-nova.cmd (a second one
    # for the same Windows) and puts the menu's wait back to 30 seconds.
    if ((& bcdedit.exe /enum osloader) -match '^safeboot\s') { 'safe mode entry: still there' } else {
        $id = [regex]::Match("$(& bcdedit.exe /copy '{current}' /d 'Windows 11 safe mode - if the screen stays black')", '\{[0-9a-fA-F-]{36}\}').Value
        if (-not $id) { throw 'bcdedit did not copy the Windows entry' }
        & bcdedit.exe /set $id safeboot minimal | Out-Null
        if ($LASTEXITCODE) { & bcdedit.exe /delete $id | Out-Null; throw 'safe mode not set on the new entry' }
        & bcdedit.exe /displayorder $id /addlast | Out-Null
        "safe mode entry: $id"
    }
    & bcdedit.exe /timeout 5
}

Step 'Visual C++ runtimes' {
    foreach ($exe in @(Get-ChildItem (Join-Path $tools 'Runtime') -Filter 'vc_redist*.exe' -ErrorAction SilentlyContinue)) {
        $sig = Get-AuthenticodeSignature -LiteralPath $exe.FullName
        if ($sig.Status -ne 'Valid' -or $sig.SignerCertificate.Subject -notmatch 'O=Microsoft Corporation') { "$($exe.Name): signature $($sig.Status); not run"; continue }
        $code = Invoke-Timed $exe.FullName '/install /quiet /norestart' 10
        "$($exe.Name): exit $code (0 or 3010 is good, 1638 newer already there, empty: not finished in 10 minutes)"
    }
}

Step 'Built-in apps that are not needed' {
    $gone = Get-Content (Join-Path $setup 'RemoveApps.txt') | ForEach-Object { $_.Trim() } | Where-Object { $_ -and -not $_.StartsWith('#') }
    $n = 0
    foreach ($p in Get-AppxProvisionedPackage -Online | Where-Object { $gone -contains $_.DisplayName }) {
        try { Remove-AppxProvisionedPackage -Online -PackageName $p.PackageName -ErrorAction Stop | Out-Null; $n++ }
        catch { "could not remove $($p.DisplayName): $($_.Exception.Message)" }
    }
    "removed $n"
    # These come from Windows\InboxApps at an account's first sign-in instead; this key keeps them out.
    # The last two are the news feed in Start and Widgets.
    foreach ($family in 'Microsoft.Copilot_8wekyb3d8bbwe', 'Microsoft.BingSearch_8wekyb3d8bbwe', 'Microsoft.StartExperiencesApp_8wekyb3d8bbwe', 'Microsoft.WidgetsPlatformRuntime_8wekyb3d8bbwe') {
        New-Item -Path "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Appx\AppxAllUserStore\Deprovisioned\$family" -Force | Out-Null
    }
}

Step 'Start menu pins' {
    # Windows' own apps only (from the RG Vita Pro's script). Without this Start uses a list it downloads at the first
    # sign-in, with install-on-tap tiles for other companies' apps. Windows 11 Home reads this policy value.
    $pins = @(@{ desktopAppLink = '%ALLUSERSPROFILE%\Microsoft\Windows\Start Menu\Programs\Microsoft Edge.lnk' }
        @{ desktopAppId = 'Microsoft.Windows.Explorer' }
        @{ packagedAppId = 'windows.immersivecontrolpanel_cw5n1h2txyewy!microsoft.windows.immersivecontrolpanel' }
        @{ packagedAppId = 'Microsoft.WindowsStore_8wekyb3d8bbwe!App' }
        @{ packagedAppId = 'Microsoft.WindowsNotepad_8wekyb3d8bbwe!App' }
        @{ packagedAppId = 'Microsoft.WindowsTerminal_8wekyb3d8bbwe!App' })
    $policy = 'HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\PolicyManager\current\device\Start'
    [Microsoft.Win32.Registry]::SetValue($policy, 'ConfigureStartPins', (@{ pinnedList = $pins } | ConvertTo-Json -Depth 4 -Compress), 'String')
    [Microsoft.Win32.Registry]::SetValue($policy, 'ConfigureStartPins_ProviderSet', 1, 'DWord')
    "$($pins.Count) pins"
}

if ($failed.Remove($signIn)) { Step $signIn $signInTask }      # the early try failed: once more
if ($failed.Count) { Say "First setup finished; failed: $($failed -join '; ')." } else { Say 'First setup finished; every step done.' }
try { & (Join-Path $tools 'Copy-Logs.ps1') -Quiet } catch { Say "Logs not copied: $($_.Exception.Message)" }
exit 0
