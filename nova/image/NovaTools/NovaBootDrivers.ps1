# SPDX-License-Identifier: BSD-2-Clause-Patent
# Copyright (c) 2026, Notime2d8
# NovaBootDrivers.ps1 - keeps the drivers of BOTH disks (microSD and eMMC)
# starting with the kernel, so this Windows can be copied from one to the other.
# Windows writes StartOverride for a boot driver it did not need and then loads
# it too late (stop 0x7B on the other disk); that key is deleted.
$ErrorActionPreference = 'Stop'
foreach ($s in 'dwcmshc', 'dwcsdhc', 'Rk3xGPIO', 'sdstor') {
    $k = "HKLM:\SYSTEM\CurrentControlSet\Services\$s"
    if (-not (Test-Path -LiteralPath $k)) { "${s}: NOT INSTALLED"; continue }
    $was = (Get-ItemProperty -LiteralPath $k).Start
    if ($was -ne 0) { Set-ItemProperty -LiteralPath $k -Name Start -Value 0 -Type DWord }
    $over = Test-Path -LiteralPath "$k\StartOverride"
    if ($over) { Remove-Item -LiteralPath "$k\StartOverride" -Recurse -Force }
    "${s}: start type 0$(if ($was -ne 0) { " (was $was)" })$(if ($over) { ', StartOverride deleted' })"
}
