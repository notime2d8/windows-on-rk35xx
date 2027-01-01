# SPDX-License-Identifier: BSD-2-Clause-Patent
# Copyright (c) 2026, Notime2d8
# Get-NovaStatus.ps1 - one text report about this Nova. Written to the Desktop
# of the signed-in user and to C:\NovaTools\Logs. Changes nothing.
# Run as administrator (Get-NovaStatus.cmd) for the complete report.
param([string]$Tag = '')
$ErrorActionPreference = 'SilentlyContinue'
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$name = if ($Tag) { "NovaStatus-$stamp-$Tag.txt" } else { "NovaStatus-$stamp.txt" }
$logs = Join-Path $env:SystemDrive 'NovaTools\Logs'
New-Item -ItemType Directory -Force -Path $logs | Out-Null
$report = Join-Path $logs $name
$text = New-Object System.Collections.Generic.List[string]

function Section([string]$title, [scriptblock]$body) {
    $text.Add('')
    $text.Add("==== $title")
    try {
        $got = & $body | Out-String -Width 220
        foreach ($line in ($got -split "`r?`n")) { if ($line.Trim()) { $text.Add($line.TrimEnd()) } }
    } catch { $text.Add("(failed: $($_.Exception.Message))") }
    # Saved after every section, so a hang or a crash still leaves the rest.
    [IO.File]::WriteAllLines($report, $text)
}
function Prop([string]$id, [string]$key) { (Get-PnpDeviceProperty -InstanceId $id -KeyName $key).Data }

$text.Add("Indiedroid Nova status, $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') $Tag")

Section 'System' {
    $os = Get-CimInstance Win32_OperatingSystem
    $cs = Get-CimInstance Win32_ComputerSystem
    $bios = Get-CimInstance Win32_BIOS
    $cv = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
    "Model      $($cs.Manufacturer) $($cs.Model)"
    "Windows    $($os.Caption) $($cv.DisplayVersion) build $($cv.CurrentBuild).$($cv.UBR)"
    "Firmware   $($bios.SMBIOSBIOSVersion) $($bios.ReleaseDate)"
    "Started    $($os.LastBootUpTime)"
    'Memory     {0:n0} MB usable, {1:n0} MB free' -f ($cs.TotalPhysicalMemory / 1MB), ($os.FreePhysicalMemory / 1KB)
    $build = Join-Path $env:SystemDrive 'NovaTools\Nova-Build.txt'
    if (Test-Path -LiteralPath $build) { Get-Content -LiteralPath $build }
    'Boot settings:'
    & bcdedit.exe /enum '{current}' | Where-Object { $_ -match '^(testsigning|debug|safeboot|recoveryenabled|bootmenupolicy)\s' } | ForEach-Object { "  $_" }
    $dg = Get-CimInstance -Namespace root\Microsoft\Windows\DeviceGuard -ClassName Win32_DeviceGuard
    if ($dg) { "Virtualization-based security status $($dg.VirtualizationBasedSecurityStatus), services running: $($dg.SecurityServicesRunning -join ',')" }
}

$devices = @(Get-PnpDevice -PresentOnly)
Section 'Devices with a problem' {
    $bad = @($devices | Where-Object { $_.Status -ne 'OK' })
    if (-not $bad.Count) { 'none' }
    foreach ($d in $bad) {
        $st = Prop $d.InstanceId 'DEVPKEY_Device_ProblemStatus'
        $hex = if ($null -ne $st) { "0x{0:X8}" -f ([int64]$st -band 4294967295) } else { "-" }
        'code {0,-3} {1}  [{2}]  status {3}' -f (Prop $d.InstanceId 'DEVPKEY_Device_ProblemCode'), $d.InstanceId, $d.FriendlyName, $hex
    }
}

Section 'Nova devices and their drivers' {
    foreach ($d in ($devices | Where-Object { $_.InstanceId -match '^(ACPI\\(RKCP|ARMH0330|ESSX|PRP|VEN_PRP|HISI|PNP0D)|PCI\\|SD\\|CSAUDIO\\|USB\\ROOT)' } | Sort-Object InstanceId)) {
        '{0,-8} {1,-46} {2,-44} {3} {4} {5}' -f $d.Status, $d.InstanceId, $d.FriendlyName, (Prop $d.InstanceId 'DEVPKEY_Device_DriverInfPath'),
            (Prop $d.InstanceId 'DEVPKEY_Device_DriverVersion'), (Prop $d.InstanceId 'DEVPKEY_Device_DriverProvider')
    }
}

Section 'Added driver packages' { & pnputil.exe /enum-drivers }

Section 'GPU driver' {
    Get-CimInstance Win32_VideoController | ForEach-Object {
        "$($_.Name): driver $($_.DriverVersion), $($_.CurrentHorizontalResolution)x$($_.CurrentVerticalResolution) at $($_.CurrentRefreshRate) Hz, status $($_.Status)"
    }
    $svc = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\maliwddm'
    if ($svc) { "maliwddm service start type: $($svc.Start) (4 = turned off)" } else { 'maliwddm is not installed' }
    "mali_csffw.bin present: $(Test-Path -LiteralPath "$env:SystemRoot\System32\drivers\mali_csffw.bin")"
    foreach ($dev in @(Get-ChildItem 'HKLM:\SYSTEM\CurrentControlSet\Enum\ACPI\RKCP7410')) {
        $trace = Get-Item -LiteralPath "$($dev.PSPath)\Device Parameters\maliwddm"
        if (-not $trace) { "$($dev.PSChildName): no driver trace"; continue }
        $par = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\maliwddm\Parameters'
        "GPU memory for each program: $(if ($trace.GetValue('Wddm2Shape') -eq 1) { 'on' } else { 'off' })$(if ($par.Wddm2ShapeFellBack) { ', turned off by the driver after bad starts' })"
        'Main values (good: Started 1, GpuUp 1, CsfFirmwareOpen 0, CsfStart 0, CsfJobs rising, R88_Off absent, TsadcMapped 1):'
        foreach ($v in 'Started', 'GpuUp', 'CsfFirmwareOpen', 'CsfStart', 'CsfJobs', 'R88_Off', 'TsadcMapped') {
            $x = $trace.GetValue($v)
            '  {0,-16} {1}' -f $v, $(if ($null -eq $x) { '(absent)' } else { $x })
        }
        'All values:'
        foreach ($v in ($trace.GetValueNames() | Sort-Object)) {
            $x = $trace.GetValue($v)
            if ($x -is [byte[]]) { $x = ($x | Select-Object -First 32 | ForEach-Object { $_.ToString('x2') }) -join '' }
            "  $v = $x"
        }
    }
}

Section 'Video and NPU' {
    # No device: the option is off in the firmware setup, or the firmware could not power the block.
    foreach ($x in @(@('Video decoder', 'RKCP0381'), @('AV1 decoder', 'RKCP0981'), @('Video encoder', 'RKCP0580'), @('NPU', 'RKCP3588'))) {
        $d = Get-PnpDevice -InstanceId "ACPI\$($x[1])\*" -PresentOnly -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($d) { '{0,-14} {1}, driver {2}' -f $x[0], $d.Status, (Prop $d.InstanceId 'DEVPKEY_Device_DriverVersion') } else { '{0,-14} no device' -f $x[0] }
    }
    foreach ($dev in @(Get-ChildItem 'HKLM:\SYSTEM\CurrentControlSet\Enum\ACPI\RKCP7410')) {
        $x = (Get-ItemProperty -LiteralPath "$($dev.PSPath)\Device Parameters").UmdVideo10Bit
        "10-bit video   $(if ($x -eq 1) { 'on' } else { 'off' })"
    }
}

Section 'Temperatures' {
    # The performance counter is live; MSAcpi_ThermalZoneTemperature is a stale cache.
    foreach ($s in (Get-Counter '\Thermal Zone Information(*)\Temperature').CounterSamples) {
        $c = $s.CookedValue - 273.15
        '{0,-20} {1,5:n0} F  ({2:n0} C)' -f $s.InstanceName, ($c * 9 / 5 + 32), $c
    }
}

Section 'CPU' {
    Get-CimInstance Win32_Processor | ForEach-Object { "$($_.Name): $($_.NumberOfCores) cores, now $($_.CurrentClockSpeed) MHz, maximum $($_.MaxClockSpeed) MHz" }
    foreach ($s in (Get-Counter '\Processor Information(*)\Processor Frequency', '\Processor Information(*)\% Processor Performance', '\Processor Information(*)\% Processor Time' -SampleInterval 2).CounterSamples | Sort-Object InstanceName, Path) {
        '{0,-8} {1,-28} {2,8:n0}' -f $s.InstanceName, ($s.Path -replace '.*\\', ''), $s.CookedValue
    }
}

Section 'Disks' {
    # RKCPFE2C is the microSD slot, RKCP0D40 the eMMC.
    foreach ($d in Get-CimInstance Win32_DiskDrive) {
        $id = $d.PNPDeviceID; $chain = @()
        for ($i = 0; $i -lt 3 -and $id; $i++) { $id = Prop $id 'DEVPKEY_Device_Parent'; if ($id) { $chain += $id } }
        $kind = if ($chain -match 'RKCPFE2C') { 'microSD' } elseif ($chain -match 'RKCP0D40') { 'eMMC' } else { $d.InterfaceType }
        "disk $($d.Index): $($d.Model), {0:n1} GB, $kind" -f ($d.Size / 1e9)
    }
    Get-Disk | Format-Table Number, FriendlyName, BusType, IsBoot, OperationalStatus, OfflineReason, HealthStatus -AutoSize
    Get-Partition | Format-Table DiskNumber, PartitionNumber, DriveLetter, @{n = 'MB'; e = { [math]::Round($_.Size / 1MB) } }, Type -AutoSize
    Get-Volume | Format-Table DriveLetter, FileSystemLabel, FileSystem, @{n = 'FreeGB'; e = { [math]::Round($_.SizeRemaining / 1GB, 1) } }, HealthStatus -AutoSize
    foreach ($s in 'dwcmshc', 'dwcsdhc', 'Rk3xGPIO', 'sdstor') { "service ${s}: start type $((Get-ItemProperty "HKLM:\SYSTEM\CurrentControlSet\Services\$s").Start) (0 = with the kernel)" }
}

Section 'Network' {
    Get-NetAdapter | Format-Table Name, InterfaceDescription, Status, LinkSpeed, DriverVersion -AutoSize
    Get-NetIPAddress | Where-Object { $_.IPAddress -notmatch '^(127\.|::1|fe80)' } | Format-Table InterfaceAlias, IPAddress, PrefixLength -AutoSize
}

Section 'Sound and Bluetooth' {
    $devices | Where-Object { $_.Class -in 'MEDIA', 'AudioEndpoint', 'Bluetooth' } | Format-Table Status, Class, FriendlyName -AutoSize
}

Section 'Stop errors, hardware errors and disk errors' {
    $filters = @(
        @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-WER-SystemErrorReporting' }
        @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-WHEA-Logger' }
        @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-Kernel-Power'; Id = 41 }
        @{ LogName = 'System'; ProviderName = 'disk' }
        @{ LogName = 'System'; ProviderName = 'sdstor' }
        @{ LogName = 'System'; ProviderName = 'Display' }
    )
    $n = 0
    foreach ($f in $filters) {
        foreach ($e in @(Get-WinEvent -FilterHashtable $f -MaxEvents 8)) {
            $n++
            $m = "$($e.Message)" -replace '\s+', ' '
            '{0:yyyy-MM-dd HH:mm:ss} {1} {2}: {3}' -f $e.TimeCreated, $e.ProviderName, $e.Id, $m.Substring(0, [math]::Min(300, $m.Length))
        }
    }
    if (-not $n) { 'none' }
    foreach ($p in "$env:SystemRoot\Minidump", "$env:SystemRoot\MEMORY.DMP") {
        if (Test-Path -LiteralPath $p) { Get-ChildItem -LiteralPath $p | ForEach-Object { "$($_.FullName) $($_.Length) bytes $($_.LastWriteTime)" } }
    }
}

Section 'Newest errors in the System log' {
    Get-WinEvent -FilterHashtable @{ LogName = 'System'; Level = 1, 2 } -MaxEvents 25 | ForEach-Object {
        $m = "$($_.Message)" -replace '\s+', ' '
        '{0:MM-dd HH:mm:ss} {1} {2}: {3}' -f $_.TimeCreated, $_.ProviderName, $_.Id, $m.Substring(0, [math]::Min(220, $m.Length))
    }
}

# The Desktop of whoever is signed in (this also runs as SYSTEM).
$user = (Get-CimInstance Win32_ComputerSystem).UserName
$desktop = $null
if ($user) {
    $sid = (New-Object Security.Principal.NTAccount($user)).Translate([Security.Principal.SecurityIdentifier]).Value
    $dir = (Get-ItemProperty "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList\$sid").ProfileImagePath
    if ($dir) { $desktop = Join-Path $dir 'Desktop' }
}
if (-not $desktop) { $desktop = [Environment]::GetFolderPath('Desktop') }
if ($desktop -and (Test-Path -LiteralPath $desktop)) { Copy-Item -LiteralPath $report -Destination $desktop -Force; Write-Host "Report: $(Join-Path $desktop $name)" }
Write-Host "Report: $report"
