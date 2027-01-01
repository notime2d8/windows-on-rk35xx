@echo off
rem SPDX-License-Identifier: BSD-2-Clause-Patent
rem Copyright (c) 2026, Notime2d8
rem Gives the EFI partition S: and the Windows partition W:, both from the disk
rem that holds the NOVA volume. The disk number goes to %TEMP%\nova-disk.txt.
rem   call nova-letters.cmd <media, e.g. D:> <log file>
rem The other disk (microSD or eMMC) is never touched. The partitions are found
rem by their tag files, not by number.
setlocal enabledelayedexpansion
set "MEDIA=%~1"
set "LOG=%~2"
rem Android on the other disk can take many letters; an unreadable volume gives its up.
for %%l in (S W) do if not exist %%l:\ mountvol %%l: /d >nul 2>&1
for %%l in (S W) do if exist %%l:\ (
    echo Drive letter %%l: is already in use. >> "%LOG%"
    echo Drive letter %%l: is already in use.
    exit /b 1
)
rem WinPE has no findstr; find picks the line.
set "DISK="
set "LINE="
for /f "delims=" %%l in ('wmic path Win32_LogicalDiskToPartition get Antecedent^,Dependent ^| find "%MEDIA%"') do set "LINE=%%l"
if defined LINE set "LINE=!LINE:"=!"
if defined LINE for /f "tokens=2 delims=#," %%n in ("!LINE!") do set "DISK=%%n"
if not defined DISK (
    echo Could not tell which disk holds %MEDIA%. >> "%LOG%"
    echo Could not tell which disk holds %MEDIA%.
    exit /b 1
)
echo The disk is number %DISK%. >> "%LOG%"
> "%TEMP%\nova-disk.txt" echo %DISK%
rem Only a microSD card or eMMC (both show as SD\...) and only one volume NOVA.
set "ISSD="
for /f "tokens=2 delims==" %%i in ('wmic diskdrive where "PNPDeviceID like 'SD\\%%'" get Index /value ^| find "="') do for %%j in (%%i) do if "%%j"=="%DISK%" set "ISSD=1"
if not defined ISSD (
    echo Disk %DISK% is not a microSD card or eMMC module. >> "%LOG%"
    echo Disk %DISK% is not a microSD card or eMMC module.
    exit /b 1
)
set "DP=%TEMP%\nova-diskpart.txt"
rem 3 and 5 are the usual numbers (1 firmware, 2 NOVA, 3 EFI, 4 MSR, 5 Windows).
rem 1 and 2 are never tried: that would take the letter away from NOVA.
call :letter 3 S NOVAESP.TAG
call :letter 5 W NOVAWINDOWS.TAG
for %%n in (4 5 6 7) do if not exist S:\NOVAESP.TAG call :letter %%n S NOVAESP.TAG
for %%n in (3 4 6 7) do if not exist W:\NOVAWINDOWS.TAG call :letter %%n W NOVAWINDOWS.TAG
if not exist S:\NOVAESP.TAG exit /b 1
if not exist W:\NOVAWINDOWS.TAG exit /b 1
exit /b 0

rem Partition %1 gets letter %2 and keeps it only if tag file %3 is on it.
:letter
if exist %2:\%3 exit /b 0
(
    echo select disk %DISK%
    echo select partition %1
    echo assign letter=%2
) > "%DP%"
diskpart /s "%DP%" >> "%LOG%" 2>&1
if exist %2:\%3 exit /b 0
if not exist %2:\ exit /b 1
(
    echo select disk %DISK%
    echo select partition %1
    echo remove letter=%2
) > "%DP%"
diskpart /s "%DP%" >> "%LOG%" 2>&1
exit /b 1
