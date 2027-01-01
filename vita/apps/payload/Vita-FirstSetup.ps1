# Vita-FirstSetup.ps1 - RG Vita Pro first-start setup (deployment image r7).
#
# Runs once as SYSTEM from C:\Windows\Setup\Scripts\SetupComplete.cmd, at the
# end of Windows setup and before the first sign-in screen. It can also be run
# again by hand from an administrator prompt (Run-FirstSetup.cmd); every step
# checks what is already there.
#
# Steps (each one is logged; a failed step does not stop the others):
#   1. Grow C: to the whole card (the image is made for a 32 GB card).
#      Then take the drive letter off the WINPE partition (the deployment
#      volume, otherwise D: in Explorer); the partition itself is unchanged.
#   2. Delete C:\install.wim (6.6 GB; only the deployment needed it).
#   3. Microsoft Visual C++ runtimes (ARM64, x64, x86).
#   4. Vulkan loader (vulkan-1.dll) for ARM64, x64 and x86 programs.
#   5. Graphics settings store: the Vulkan driver's opt-in switch for all programs.
#   6. Emulators: PPSSPP, Dolphin, DuckStation, ARMSX2, DSperate, Azahar; Moonlight
#      (game streaming).
#   7. OpenSSH Server: installed, but turned off (service disabled, no keys,
#      no firewall opening). See C:\VitaTools\RemoteAccess\README-SSH.txt.
#   8. Vita defaults: power button, display timeout, touch keyboard, panel,
#      OneDrive off (not uninstalled), and the VitaControl panel with its
#      sign-in task.
# Before them: only administrators may change C:\VitaTools, and a one-time
# sign-in task that installs the Mali graphics driver (Mali stays out of
# Windows setup itself).
#
# Log: C:\VitaTools\Setup\FirstSetup.log
$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
$log = Join-Path $root 'FirstSetup.log'

function Say([string]$text) {
    $line = '[{0}] {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $text
    Add-Content -Path $log -Value $line -Encoding ASCII
    Write-Host $line
}
$failed = New-Object System.Collections.Generic.List[string]
function Step([string]$name, [scriptblock]$body) {
    Say "== $name"
    try {
        & $body 2>&1 | ForEach-Object { if ("$_".Trim()) { Say "   $_" } }
        Say '   done'
    } catch {
        Say "   FAILED: $($_.Exception.Message)"
        $failed.Add($name)
    }
}
# An app whose file is in Apps. An image built with --no-apps has none of them: the step is then
# left out, not failed, so that setup still ends with FirstSetup.done. With some apps there and
# this one missing, the step fails as before.
function AppStep([string]$name, [string]$filter, [scriptblock]$install) {
    $apps = Join-Path $root 'Apps'
    $file = Get-ChildItem $apps -Filter $filter -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $file -and -not @(Get-ChildItem $apps -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -ne '.ps1' }).Count) {
        Say "== $name"; Say '   not in this image (built without apps); left out'
        return
    }
    # Step runs this block from inside this function, so it sees $file and $install.
    Step $name { if (-not $file) { throw "no file like $filter in Apps" }; & $install $file }
}
function Run-Exe([string]$file, [string]$arguments, [int[]]$ok = @(0)) {
    $p = Start-Process -FilePath $file -ArgumentList $arguments -Wait -PassThru -WindowStyle Hidden
    if ($ok -notcontains $p.ExitCode) { throw "$file $arguments returned $($p.ExitCode)" }
    "$(Split-Path $file -Leaf) returned $($p.ExitCode)"
}

Say "First-start setup, running as $([Security.Principal.WindowsIdentity]::GetCurrent().Name)."
$done = Join-Path $root 'FirstSetup.done'
if ((Test-Path -LiteralPath $done) -and -not (Test-Path -LiteralPath (Join-Path $root 'Runtime'))) {
    Say 'Every step was done already; nothing to repeat.'
    exit 0
}

Step 'Only administrators change C:\VitaTools' {
    # Folders in C:\ let every signed-in user write; tasks run scripts from this one with full rights.
    & icacls.exe (Join-Path $env:SystemDrive 'VitaTools') /inheritance:r /grant:r '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' '*S-1-5-32-545:(OI)(CI)RX' /q
    if ($LASTEXITCODE) { throw "icacls returned $LASTEXITCODE" }
}

# Registered before the long steps, so that a first setup that is cut off still gets its drivers at the sign-in.
$signIn = 'Mali graphics driver at first sign-in'
$signInTask = {
    $name = 'VitaFirstLogon'
    $ps = Join-Path $PSHOME 'powershell.exe'
    $arg = '-NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File "{0}"' -f (Join-Path $root 'Vita-FirstLogon.ps1')
    $action = New-ScheduledTaskAction -Execute $ps -Argument $arg
    $trigger = New-ScheduledTaskTrigger -AtLogOn
    $principal = New-ScheduledTaskPrincipal -UserId 'S-1-5-18' -LogonType ServiceAccount -RunLevel Highest
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Minutes 30)
    Register-ScheduledTask -TaskName $name -TaskPath '\' -Action $action -Trigger $trigger -Principal $principal -Settings $settings -Description 'RG Vita Pro: installs the Mali graphics driver once at the first sign-in, then removes itself.' -Force | Out-Null
    "task $name registered"
}
Step $signIn $signInTask

# After an empty battery the clock starts at the firmware's date. Windows alone corrects at most 15 hours,
# and only once a week.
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

Step 'Grow C: to the whole card' {
    $part = Get-Partition -DriveLetter C
    $max = (Get-PartitionSupportedSize -DriveLetter C).SizeMax
    if ($max -gt $part.Size + 512MB) {
        Resize-Partition -DriveLetter C -Size $max
        "C: grown from {0:n1} GB to {1:n1} GB" -f ($part.Size / 1GB), ($max / 1GB)
    } else {
        "C: already fills the card ({0:n1} GB)" -f ($part.Size / 1GB)
    }
}

Step 'Hide the WINPE partition (no drive letter)' {
    # Only the drive letter in this Windows goes; Windows' mount manager
    # remembers the volume without one, so it stays hidden after restarts.
    # Not by GPT attributes: WinPE's startnet.cmd finds the deployment by
    # drive letter (VITAPE.TAG + deploy-vita-sd.cmd), so a "no drive letter"
    # or "hidden" attribute would also stop the setup repair, and a PC would
    # no longer show WINPE for deploy.log or VitaResetSetup.tag. The firmware
    # and WinPE never read this Windows' drive letters.
    $disk = (Get-Partition -DriveLetter $env:SystemDrive.TrimEnd(':')).DiskNumber
    $found = $false
    foreach ($part in @(Get-Partition -DiskNumber $disk | Where-Object { $_.GptType -eq '{ebd0a0a2-b9e5-4433-87c0-68b6b72699c7}' })) {
        $vol = $part | Get-Volume -ErrorAction SilentlyContinue
        if (-not $vol -or "$($vol.FileSystemLabel)".Trim() -ne 'WINPE') { continue }
        $found = $true
        if (-not $part.DriveLetter -or $part.DriveLetter -eq [char]0) { "WINPE (partition $($part.PartitionNumber)) has no drive letter"; continue }
        $path = '{0}:\' -f $part.DriveLetter
        if (-not (Test-Path -LiteralPath (Join-Path $path 'VITAPE.TAG'))) { "$path is labelled WINPE but has no VITAPE.TAG; left alone"; continue }
        Remove-PartitionAccessPath -DiskNumber $disk -PartitionNumber $part.PartitionNumber -AccessPath $path
        "WINPE drive letter $path removed (partition $($part.PartitionNumber))"
    }
    if (-not $found) { 'no WINPE partition on the Windows card' }
}

Step 'Second card on D:' {
    # At the first start WINPE still held D:, so a second microSD card that
    # was already in its slot became E: and Windows remembers that. Games and
    # emulator paths (D:\Roms) expect D:. A card put in later gets D: by itself.
    $disk = (Get-Partition -DriveLetter $env:SystemDrive.TrimEnd(':')).DiskNumber
    $parts = @(Get-Disk | Where-Object { $_.Number -ne $disk -and $_.BusType -eq 'SD' } |
        ForEach-Object { Get-Partition -DiskNumber $_.Number -ErrorAction SilentlyContinue } |
        Where-Object { $_.DriveLetter -and $_.DriveLetter -ne [char]0 })
    if ($parts.Count -eq 0) { 'no second card with a drive letter' }
    elseif ($parts.Count -gt 1) { "the second card has $($parts.Count) lettered partitions; left alone" }
    elseif ($parts[0].DriveLetter -eq 'D') { 'the second card is D: already' }
    elseif (Test-Path -LiteralPath 'D:\') { "D: is in use; the second card stays $($parts[0].DriveLetter):" }
    else {
        # A letter Windows kept for something that is gone would refuse the move.
        Remove-ItemProperty -Path 'HKLM:\SYSTEM\MountedDevices' -Name '\DosDevices\D:' -ErrorAction SilentlyContinue
        Set-Partition -DiskNumber $parts[0].DiskNumber -PartitionNumber $parts[0].PartitionNumber -NewDriveLetter D
        "second card moved from $($parts[0].DriveLetter): to D:"
    }
}

Step 'Delete C:\install.wim' {
    $wim = Join-Path $env:SystemDrive 'install.wim'
    if (Test-Path -LiteralPath $wim) { Remove-Item -LiteralPath $wim -Force; 'deleted' } else { 'not present' }
}

Step 'Visual C++ and DirectX files for games' {
    & (Join-Path $root 'Runtime\Install-VCRedist.ps1') -Dir (Join-Path $root 'Runtime')
}

Step 'Vulkan loader' {
    # System32 gets the ARM64X build: ARM64 and x64 (emulated) programs both
    # load it. A plain ARM64 loader fails to load in x64 programs (error 193),
    # which then find no Vulkan device (FurMark 2, December 9). ARM64X and
    # ARM64 builds of one loader share its version, so a different file of
    # the same version is replaced too.
    foreach ($pair in @(@('arm64x', "$env:SystemRoot\System32"), @('x86', "$env:SystemRoot\SysWOW64"))) {
        $src = Join-Path $root "Runtime\Vulkan\$($pair[0])\vulkan-1.dll"
        $dst = Join-Path $pair[1] 'vulkan-1.dll'
        $have = if (Test-Path -LiteralPath $dst) { [version](Get-Item -LiteralPath $dst).VersionInfo.FileVersion } else { $null }
        $new = [version](Get-Item -LiteralPath $src).VersionInfo.FileVersion
        $same = $have -and $have -eq $new -and (Get-FileHash -LiteralPath $dst).Hash -eq (Get-FileHash -LiteralPath $src).Hash
        if ($have -and ($have -gt $new -or $same)) { "$dst is already $have" } else { Copy-Item -LiteralPath $src -Destination $dst -Force; "$dst $new ($($pair[0]))" }
    }
}

Step 'Graphics settings store' {
    # The Vulkan driver refuses this GPU unless PAN_I_WANT_A_BROKEN_VULKAN_DRIVER
    # is set; the drivers read it from here for every program.
    # Every Direct3D device reserves its whole tiler heap (32 MB) up front,
    # and these desktop programs only draw flat panels: 8 MB each saves about
    # 170 MB of RAM (December 16, 2026). dwm keeps 32: at 8 it saved almost
    # nothing and its memory is mostly screen-sized surfaces.
    $small = 'explorer.exe', 'startmenuexperiencehost.exe', 'searchhost.exe',
             'textinputhost.exe', 'shellexperiencehost.exe', 'tabtip.exe'
    $lm = [Microsoft.Win32.RegistryKey]::OpenBaseKey('LocalMachine', 'Registry64')
    try {
        $k = $lm.CreateSubKey('SOFTWARE\VitaMali\Graphics\Global')
        try { $k.SetValue('PAN_I_WANT_A_BROKEN_VULKAN_DRIVER', '1', 'String') } finally { $k.Dispose() }
        foreach ($exe in $small) {
            $k = $lm.CreateSubKey("SOFTWARE\VitaMali\Graphics\Apps\$exe")
            try { $k.SetValue('MALIKM_TILER_HEAP_MB', '8', 'String') } finally { $k.Dispose() }
        }
    } finally { $lm.Dispose() }
    'Global PAN_I_WANT_A_BROKEN_VULKAN_DRIVER = 1'
    "MALIKM_TILER_HEAP_MB = 8 for $($small -join ', ')"
}

Step 'SDL semaphores' {
    # SDL's own ones sleep with WaitOnAddress, which can miss a wake-up on this processor: kernel ones instead
    # (Dolphin, DuckStation, ARMSX2, DSperate, Azahar, Moonlight and any other SDL 2 or 3 program).
    [Environment]::SetEnvironmentVariable('SDL_WINDOWS_FORCE_SEMAPHORE_KERNEL', '1', 'Machine')
    'SDL_WINDOWS_FORCE_SEMAPHORE_KERNEL = 1 for every program'
}

AppStep 'PPSSPP' 'PPSSPP*.zip' { param($file)
    & (Join-Path $root 'Apps\Install-PPSSPP.ps1') -Zip $file.FullName
}
AppStep 'Dolphin' 'dolphin*.7z' { param($file)
    & (Join-Path $root 'Apps\Install-Dolphin.ps1') -Archive $file.FullName
}
AppStep 'DuckStation' 'duckstation*.zip' { param($file)
    & (Join-Path $root 'Apps\Install-DuckStation.ps1') -Zip $file.FullName
}
AppStep 'ARMSX2' 'ARMSX2*.zip' { param($file)
    & (Join-Path $root 'Apps\Install-ARMSX2.ps1') -Zip $file.FullName
}
AppStep 'DSperate' 'dsperate*.zip' { param($file)
    & (Join-Path $root 'Apps\Install-DSperate.ps1') -Zip $file.FullName
}
AppStep 'Azahar' 'azahar*.zip' { param($file)
    & (Join-Path $root 'Apps\Install-Azahar.ps1') -Zip $file.FullName
}
AppStep 'Moonlight' 'Moonlight*.zip' { param($file)
    & (Join-Path $root 'Apps\Install-Moonlight.ps1') -Zip $file.FullName
}
Step 'Trust the CPU idle timer HAL extension (for setup CPU Idle States = Core power-down)' {
    $cer = 'C:\VitaTools\Drivers\HalExtRk3576Timer\RGVitaProHalExtTest.cer'
    & certutil.exe -addstore Root $cer | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "certutil failed ($LASTEXITCODE)" }
}

Step 'OpenSSH Server (installed, turned off)' {
    $ssh = Join-Path $env:SystemDrive 'VitaTools\RemoteAccess'
    if (-not (Get-Service sshd -ErrorAction SilentlyContinue)) {
        $msi = Get-ChildItem $ssh -Filter 'OpenSSH-ARM64*.msi' -ErrorAction SilentlyContinue | Select-Object -First 1
        # build.sh adds the installer only with --ssh-key: without it there is
        # no SSH server at all, which is not an error.
        if (-not $msi) { 'not in this image (built without --ssh-key); no SSH server'; return }
        Run-Exe 'msiexec.exe' ('/i "{0}" /qn /norestart /l*v "{1}"' -f $msi.FullName, (Join-Path $root 'OpenSSH-msi.log')) @(0, 3010)
    } else { 'already installed' }
    # A sleeping Vita does not answer SSH. VIDEOCONLOCK is the lock screen's own timer, which powercfg /q hides.
    foreach ($timer in 'standby', 'hibernate', 'monitor') {
        & powercfg.exe /change "$timer-timeout-ac" 0; & powercfg.exe /change "$timer-timeout-dc" 0
    }
    & powercfg.exe /setacvalueindex SCHEME_CURRENT SUB_VIDEO VIDEOCONLOCK 0
    & powercfg.exe /setdcvalueindex SCHEME_CURRENT SUB_VIDEO VIDEOCONLOCK 0
    & powercfg.exe /setactive SCHEME_CURRENT
    'sleep and screen timers off'
    Stop-Service sshd -Force -ErrorAction SilentlyContinue
    Set-Service sshd -StartupType Disabled
    Get-NetFirewallRule -ErrorAction SilentlyContinue | Where-Object {
        $_.DisplayName -match 'ssh' -or $_.Name -match 'ssh'
    } | ForEach-Object { Disable-NetFirewallRule -Name $_.Name; "firewall rule off: $($_.DisplayName)" }
    "sshd: $((Get-Service sshd).Status), start type $((Get-Service sshd).StartType)"
}

Step 'Vita defaults and VitaControl' {
    & (Join-Path $root 'Set-VitaDefaults.ps1') -VitaControlSource (Join-Path $root 'VitaControl\VitaControl.exe')
}

Step 'Remove preinstalled ads and trials' {
    # The user's pick (2026-12-04): ads and trials go; Store, Edge, Terminal, Notepad, Paint, Photos,
    # Calculator, Snipping Tool, Windows Security, media and Xbox apps stay. Removed before the first
    # sign-in, so the new account never gets them.
    $gone = 'Clipchamp.Clipchamp', 'Microsoft.549981C3F5F10', 'Microsoft.BingNews', 'Microsoft.BingWeather',
        'Microsoft.GetHelp', 'Microsoft.Getstarted', 'Microsoft.MicrosoftOfficeHub', 'Microsoft.MicrosoftSolitaireCollection',
        'Microsoft.OutlookForWindows', 'microsoft.windowscommunicationsapps', 'Microsoft.People', 'Microsoft.Todos',
        'MicrosoftTeams', 'MicrosoftCorporationII.MicrosoftFamily', 'Microsoft.WindowsFeedbackHub', 'Microsoft.WindowsMaps',
        'Microsoft.Windows.DevHome', 'MicrosoftCorporationII.QuickAssist'
    # WinPE does not remove VitaHardware\RemoveApps.txt's list from the offline image (one slow
    # DISM call per app); deploy-vita-sd.cmd copies the list here and it is removed with the apps above.
    $list = Join-Path $root 'RemoveApps.txt'
    if (Test-Path $list) {
        $gone += Get-Content $list | ForEach-Object { $_.Trim() } | Where-Object { $_ -and -not $_.StartsWith('#') }
        $gone = $gone | Sort-Object -Unique
    }
    $n = 0
    foreach ($p in Get-AppxProvisionedPackage -Online | Where-Object { $gone -contains $_.DisplayName }) {
        try { Remove-AppxProvisionedPackage -Online -PackageName $p.PackageName -ErrorAction Stop | Out-Null; $n++ }
        catch { "could not remove $($p.DisplayName): $($_.Exception.Message)" }
    }
    "removed $n provisioned apps"
    # Copilot is not a provisioned app: Windows keeps it in Windows\InboxApps
    # and installs it for each new account at its first sign-in (December 11,
    # 2026). The Deprovisioned key is what Remove-AppxProvisionedPackage leaves
    # for the apps above; it keeps Windows from installing Copilot for new
    # accounts and after updates. Vita-FirstLogon.ps1 removes any copy that
    # still arrives.
    foreach ($family in 'Microsoft.Copilot_8wekyb3d8bbwe') {
        New-Item -Path "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Appx\AppxAllUserStore\Deprovisioned\$family" -Force | Out-Null
        "deprovisioned $family"
    }
}

Step 'Start menu: VitaControl shortcut and pins' {
    $programs = Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs'
    $vc = Join-Path $env:ProgramFiles 'VitaControl\VitaControl.exe'
    if (Test-Path $vc) {
        $s = (New-Object -ComObject WScript.Shell).CreateShortcut((Join-Path $programs 'VitaControl.lnk'))
        $s.TargetPath = $vc; $s.WorkingDirectory = Split-Path $vc; $s.Description = 'RG Vita Pro control panel'; $s.Save()
    }
    # Our apps first, then a few of Windows'. Windows 11 Home ignored LayoutModification.json on r7e
    # (2026-12-07): Start used a pin list it downloads at the first sign-in, with install-on-tap tiles for
    # Outlook, Solitaire, WhatsApp, Adobe Express and LinkedIn. The Start pins policy value below is what
    # Start did read on that card, and DisableCloudOptimizedContent keeps the downloaded list away.
    $pins = @()
    foreach ($l in 'PPSSPP', 'Dolphin', 'DuckStation', 'ARMSX2', 'DSperate', 'Azahar', 'Moonlight', 'VitaControl') {
        if (Test-Path (Join-Path $programs "$l.lnk")) { $pins += @{ desktopAppLink = "%ALLUSERSPROFILE%\Microsoft\Windows\Start Menu\Programs\$l.lnk" } }
    }
    $pins += @{ desktopAppLink = '%ALLUSERSPROFILE%\Microsoft\Windows\Start Menu\Programs\Microsoft Edge.lnk' }
    $pins += @{ desktopAppId = 'Microsoft.Windows.Explorer' }
    $pins += @{ packagedAppId = 'windows.immersivecontrolpanel_cw5n1h2txyewy!microsoft.windows.immersivecontrolpanel' }
    $pins += @{ packagedAppId = 'Microsoft.WindowsStore_8wekyb3d8bbwe!App' }
    $pins += @{ packagedAppId = 'Microsoft.WindowsNotepad_8wekyb3d8bbwe!App' }
    $pins += @{ packagedAppId = 'Microsoft.WindowsTerminal_8wekyb3d8bbwe!App' }
    $shell = 'C:\Users\Default\AppData\Local\Microsoft\Windows\Shell'
    New-Item -ItemType Directory $shell -Force | Out-Null
    $json = @{ pinnedList = $pins } | ConvertTo-Json -Depth 4
    [IO.File]::WriteAllText((Join-Path $shell 'LayoutModification.json'), $json, (New-Object Text.UTF8Encoding($false)))
    # Registry.SetValue, not New-Item -Force: that empties a key that is already there.
    $policy = 'HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\PolicyManager\current\device\Start'
    [Microsoft.Win32.Registry]::SetValue($policy, 'ConfigureStartPins', (@{ pinnedList = $pins } | ConvertTo-Json -Depth 4 -Compress), 'String')
    [Microsoft.Win32.Registry]::SetValue($policy, 'ConfigureStartPins_ProviderSet', 1, 'DWord')
    [Microsoft.Win32.Registry]::SetValue('HKEY_LOCAL_MACHINE\SOFTWARE\Policies\Microsoft\Windows\CloudContent', 'DisableCloudOptimizedContent', 1, 'DWord')
    "$($pins.Count) pins"
}

if ($failed.Remove($signIn)) { Step $signIn $signInTask }      # the early try failed: once more
if ($failed.Count) {
    Say "First-start setup finished with failed steps: $($failed -join '; '). Run C:\VitaTools\Setup\Run-FirstSetup.cmd as administrator to try them again."
} else {
    Say 'First-start setup finished; every step done.'
    Set-Content -Path $done -Value (Get-Date -Format s) -Encoding ASCII
    # The installers have done their work: 400 MB back on the card.
    Get-ChildItem (Join-Path $root 'Apps') -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -ne '.ps1' } | Remove-Item -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath (Join-Path $root 'Runtime') -Recurse -Force -ErrorAction SilentlyContinue
}
exit 0
