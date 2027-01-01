# SPDX-License-Identifier: BSD-2-Clause-Patent
# Copyright (c) 2026, Notime2d8
# Nova-EmmcLetters.ps1 - at each start, as SYSTEM. With Android or Linux on the
# eMMC and Windows on the card, Windows can give the other system's partitions
# drive letters and offer to format them. This takes those letters away; the
# eMMC itself is not written. Partitions Windows can read keep their letter.
param([string]$Controller = 'ACPI\RKCP0D40\*')
$ErrorActionPreference = 'Stop'
$own = (Get-Partition -DriveLetter $env:SystemDrive.TrimEnd(':')).DiskNumber
foreach ($d in Get-CimInstance Win32_DiskDrive) {
    if ([int]$d.Index -eq $own) { continue }
    $id = $d.PNPDeviceID
    $emmc = $false
    for ($i = 0; $i -lt 3 -and $id; $i++) {
        $id = (Get-PnpDeviceProperty -InstanceId $id -KeyName DEVPKEY_Device_Parent -ErrorAction SilentlyContinue).Data
        if ($id -like $Controller) { $emmc = $true; break }
    }
    if (-not $emmc) { continue }
    foreach ($p in @(Get-Partition -DiskNumber $d.Index -ErrorAction SilentlyContinue)) {
        if (-not $p.DriveLetter -or $p.DriveLetter -eq [char]0) { continue }
        $v = $p | Get-Volume -ErrorAction SilentlyContinue
        if (-not $v -or $v.FileSystem) { continue }
        Remove-PartitionAccessPath -DiskNumber $p.DiskNumber -PartitionNumber $p.PartitionNumber -AccessPath "$($p.DriveLetter):\"
        "$($p.DriveLetter): taken away from disk $($p.DiskNumber) partition $($p.PartitionNumber)"
    }
}
