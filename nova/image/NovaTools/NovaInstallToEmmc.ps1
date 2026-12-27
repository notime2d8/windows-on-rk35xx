# SPDX-License-Identifier: BSD-2-Clause-Patent
# Copyright (c) 2026, Notime2d8
# NovaInstallToEmmc.ps1 - writes a Nova image (firmware, WinPE, a fresh
# Windows) to the eMMC module, from a Windows that runs from the microSD card.
# It only accepts the disk behind ACPI\RKCP0D40 (the eMMC controller), never
# the disk Windows runs from, and asks for a typed confirmation.
param([string]$Image)
$ErrorActionPreference = 'Stop'

$admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $admin) { throw 'Run this as administrator.' }

# The image.
if (-not $Image) {
    $found = @(Get-Volume | Where-Object { $_.DriveLetter } | ForEach-Object { Get-ChildItem -Path "$($_.DriveLetter):\" -Filter 'Nova-Windows*.img' -File -ErrorAction SilentlyContinue })
    if ($found.Count -ne 1) {
        Write-Host "Found $($found.Count) files named Nova-Windows*.img at the root of the drives. Put one there (a USB stick formatted as exFAT or NTFS) or give its path."
        return
    }
    $Image = $found[0].FullName
}
$file = Get-Item -LiteralPath $Image
if ($file.Length -lt 8GB -or $file.Length % 1MB) { throw "$Image is not a Nova image." }

# The target: the one disk whose parent device is the eMMC controller.
$own = (Get-Partition -DriveLetter $env:SystemDrive.TrimEnd(':')).DiskNumber
$emmc = @()
foreach ($d in Get-CimInstance Win32_DiskDrive) {
    $id = $d.PNPDeviceID
    for ($i = 0; $i -lt 3 -and $id; $i++) {
        $id = (Get-PnpDeviceProperty -InstanceId $id -KeyName DEVPKEY_Device_Parent -ErrorAction SilentlyContinue).Data
        if ($id -like 'ACPI\RKCP0D40\*') { $emmc += $d; break }
    }
}
if ($emmc.Count -ne 1) { throw "Expected one eMMC module (ACPI\RKCP0D40), found $($emmc.Count). Nothing was changed." }
$number = [int]$emmc[0].Index
if ($number -eq $own) { throw 'Windows runs from the eMMC itself. Start from the microSD card. Nothing was changed.' }
$disk = Get-Disk -Number $number
if ($disk.IsBoot -or $disk.IsSystem) { throw "Disk $number holds the running Windows or its boot files. Nothing was changed." }
if ($disk.Size -lt $file.Length) { throw ('The eMMC has {0:n0} bytes, the image needs {1:n0}. Build one with a smaller --size.' -f $disk.Size, $file.Length) }

$sum = "$($file.FullName).sha256"
if (Test-Path -LiteralPath $sum) {
    Write-Host 'Checking the image file (a few minutes).'
    $want = ((Get-Content -LiteralPath $sum -TotalCount 1) -split '\s+')[0]
    if ((Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash -ne $want) { throw 'The image file does not match its .sha256. Nothing was changed.' }
} else { Write-Host 'No .sha256 file next to the image; it is not checked.' }

Write-Host ''
Write-Host "Image:  $($file.FullName)"
Write-Host ('Target: disk {0}, {1}, {2:n1} GB, on the eMMC controller (ACPI\RKCP0D40)' -f $number, $disk.FriendlyName, ($disk.Size / 1e9))
$old = @(Get-Partition -DiskNumber $number -ErrorAction SilentlyContinue)
Write-Host "        it has $($old.Count) partitions now"
foreach ($p in $old) { Write-Host ('          {0}: {1:n0} MB {2}' -f $p.PartitionNumber, ($p.Size / 1MB), $p.Type) }
Write-Host ''
Write-Host 'EVERYTHING ON THIS DISK WILL BE ERASED, its firmware too.' -ForegroundColor Red
$typed = Read-Host 'Type ERASE EMMC to go on, anything else to stop'
if ($typed -cne 'ERASE EMMC') { Write-Host 'Stopped. Nothing was changed.'; return }

if (-not ('Nova.Raw' -as [type])) {
    Add-Type -Namespace Nova -Name Raw -MemberDefinition @'
[DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
public static extern Microsoft.Win32.SafeHandles.SafeFileHandle CreateFileW(string name, uint access, uint share, IntPtr sa, uint mode, uint flags, IntPtr template);
'@
}
Set-Disk -Number $number -IsReadOnly $false
Set-Disk -Number $number -IsOffline $true      # takes its volumes away, so nothing else writes there
$src = $null
$out = $null
$chunk = 4MB
$ok = $false
try {
    $src = [IO.File]::OpenRead($file.FullName)
    $h = [Nova.Raw]::CreateFileW("\\.\PhysicalDrive$number", 3221225472, 3, [IntPtr]::Zero, 3, 2147483648, [IntPtr]::Zero)
    if ($h.IsInvalid) { throw "Cannot open disk $number (error $([Runtime.InteropServices.Marshal]::GetLastWin32Error()))." }
    $out = New-Object IO.FileStream($h, [IO.FileAccess]::ReadWrite, $chunk)
    # The first 4 MB (partition table and boot loader) go last: an
    # interrupted copy leaves an eMMC that nothing tries to start from.
    $buffer = New-Object byte[] $chunk
    $out.Write($buffer, 0, $chunk)
    $first = New-Object byte[] $chunk
    if ($src.Read($first, 0, $chunk) -ne $chunk) { throw 'Short read from the image.' }
    $clock = [Diagnostics.Stopwatch]::StartNew()
    $done = [long]$chunk
    while ($done -lt $file.Length) {
        $n = 0
        while ($n -lt $chunk) {
            $got = $src.Read($buffer, $n, $chunk - $n)
            if ($got -le 0) { break }
            $n += $got
        }
        if ($n -le 0) { throw 'Short read from the image.' }
        $out.Write($buffer, 0, $n)
        $done += $n
        if ($done % 256MB -eq 0) {
            Write-Progress -Activity "Writing disk $number (eMMC)" -Status ('{0:n1} of {1:n1} GB' -f ($done / 1GB), ($file.Length / 1GB)) -PercentComplete (100 * $done / $file.Length)
        }
    }
    $null = $out.Seek(0, [IO.SeekOrigin]::Begin)
    $out.Write($first, 0, $chunk)
    $out.Flush($true)
    # Read the loader and firmware area back.
    $null = $out.Seek(0, [IO.SeekOrigin]::Begin)
    $back = New-Object byte[] $chunk
    $n = 0
    while ($n -lt $chunk) { $got = $out.Read($back, $n, $chunk - $n); if ($got -le 0) { break }; $n += $got }
    if ([Convert]::ToBase64String($back) -ne [Convert]::ToBase64String($first)) { throw 'The first 4 MB read back differently. Do not start from this eMMC; run this again.' }
    $ok = $true
    Write-Host ('Written in {0:n0} minutes.' -f $clock.Elapsed.TotalMinutes)
} finally {
    if ($out) { $out.Dispose() }
    if ($src) { $src.Dispose() }
}
if ($ok) {
    Write-Host ''
    Write-Host 'Done. The eMMC now holds a fresh, not yet deployed image.'
    Write-Host 'Shut down, take the microSD card OUT, and switch on: Windows PE deploys to'
    Write-Host 'the eMMC by itself. See README.md for using both afterwards.'
}
