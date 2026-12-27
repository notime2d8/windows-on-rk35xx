@echo off
rem SPDX-License-Identifier: BSD-2-Clause-Patent
rem Copyright (c) 2026, Notime2d8
rem Sets MEDIA to the NOVA volume (for example D:) of the disk this WinPE was
rem started from. The Nova can have a microSD card and an eMMC module, both
rem written with this image, so a tag file alone does not tell them apart:
rem   - The rescue entry that the deployment makes passes that disk's own ID
rem     as a load option (NOVAID-number); the volume with the same ID in
rem     NovaDeployed.tag is the one.
rem   - Without an ID this is a fresh image's WinPE: exactly one volume may
rem     be waiting for its deployment. An offline disk means two disks hold the
rem     same image (same GUIDs).
rem Exit code 0: MEDIA is set, or no volume yet. 2: ambiguous, stop.
set "MEDIA="
set "ID="
set "OPTS="
for /f "tokens=2,*" %%a in ('reg query HKLM\SYSTEM\CurrentControlSet\Control /v SystemStartOptions ^| find "SystemStartOptions"') do set "OPTS=%%b"
rem They name the boot file as MULTI(0)DISK(0)...: brackets end a "for" list early.
if not defined OPTS goto :scan
set "OPTS=%OPTS:(= %"
set "OPTS=%OPTS:)= %"
for %%t in (%OPTS%) do call :option "%%t"
:scan
set "NFRESH=0"
set "NDONE=0"
set "FRESH="
set "DONE="
for %%d in (C D E F G H I J K L M N O P Q R T U V Y Z) do if exist "%%d:\NOVAPE.TAG" if exist "%%d:\deploy-nova.cmd" call :volume %%d:
if defined ID (
    if not defined MEDIA echo Looking for the disk with ID %ID%.
    exit /b 0
)
if %NFRESH% EQU 0 if %NDONE% EQU 0 exit /b 0
echo list disk> "%TEMP%\nova-disks.txt"
diskpart /s "%TEMP%\nova-disks.txt" | find "Offline" >nul
if not errorlevel 1 (
    echo.
    echo STOPPED: Windows PE took one disk offline. The microSD card and the eMMC
    echo hold the same image. Take one of them out ^(or erase it^) and start again;
    echo after the first deployment both can stay in.
    echo Nothing was changed.
    diskpart /s "%TEMP%\nova-disks.txt"
    exit /b 2
)
if %NFRESH% EQU 1 (
    set "MEDIA=%FRESH%"
    exit /b 0
)
if %NFRESH% GTR 1 (
    echo.
    echo STOPPED: two disks wait for their first start ^(%FRESH% and others^).
    echo Take one of them out and start again. Nothing was changed.
    exit /b 2
)
if %NDONE% EQU 1 (
    set "MEDIA=%DONE%"
    exit /b 0
)
echo.
echo STOPPED: two deployed disks, and this start did not say which one it is.
echo Take one of them out and start again. Nothing was changed.
exit /b 2

:option
set "T=%~1"
if /i "%T:~0,7%"=="NOVAID-" set "ID=%T:~7%"
exit /b 0

:volume
if not exist %1\NovaDeployed.tag (
    set /a NFRESH+=1
    set "FRESH=%1"
    exit /b 0
)
set /a NDONE+=1
set "DONE=%1"
set "HAS="
for /f "usebackq delims=" %%h in ("%1\NovaDeployed.tag") do if not defined HAS set "HAS=%%h"
if defined ID if "%HAS%"=="%ID%" set "MEDIA=%1"
exit /b 0
