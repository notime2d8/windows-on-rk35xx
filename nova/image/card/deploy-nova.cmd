@echo off
setlocal enabledelayedexpansion
rem SPDX-License-Identifier: BSD-2-Clause-Patent
rem Copyright (c) 2026, Notime2d8
rem Runs in WinPE:  deploy-nova.cmd D:   (the NOVA volume of the disk WinPE was
rem started from; nova-find.cmd in boot.wim picks it). The disk is a microSD
rem card or an eMMC module. Windows was unpacked onto it on the PC already, or
rem (build.sh --compact) W:\install.wim holds it and is unpacked here first;
rem this adds the drivers and settings, makes the disk start Windows and
rem restarts. Every step is timed, on screen and in NovaLogs\deploy.log on the
rem NOVA volume. On a deployed disk it opens the rescue menu instead.
rem Based on the RG Vita Pro's deploy-vita-sd.cmd.
set "MEDIA=%~1"
if not defined MEDIA set "MEDIA=%~d0"
set "RUN=%~dp0"
set "LOGS=%MEDIA%\NovaLogs"
set "LOG=%LOGS%\deploy.log"
if not exist "%MEDIA%\NOVAPE.TAG" (
    echo %MEDIA% is not a NOVA volume.
    exit /b 1
)
if not exist "%LOGS%\" mkdir "%LOGS%"
if exist "%MEDIA%\NovaDeployed.tag" (
    call "%RUN%nova-rescue.cmd" %MEDIA%
    exit /b 0
)
if exist "%LOG%" (
    copy /y "%LOG%" "%LOGS%\deploy-previous.log" >nul
    if exist "%MEDIA%\NovaGuid.tag" if not exist "%LOGS%\deploy-first.log" copy /y "%LOG%" "%LOGS%\deploy-first.log" >nul
)
echo Indiedroid Nova deployment, %DATE% %TIME% > "%LOG%"
ver >> "%LOG%"
set "NOVAID=%RANDOM%%RANDOM%%RANDOM%"
if exist "%MEDIA%\Nova-Build.txt" type "%MEDIA%\Nova-Build.txt" >> "%LOG%"
echo.
echo Indiedroid Nova: Windows deployment (test image)
echo Each line shows when that step started. Nothing needs typing.
echo.
call :say "Finding the EFI and Windows partitions of the disk that holds %MEDIA%."
call "%RUN%nova-letters.cmd" %MEDIA% "%LOG%"
if errorlevel 1 (
    call :say "They were not found. Nothing was changed."
    goto :fail
)
set "DISK="
if exist "%TEMP%\nova-disk.txt" set /p DISK=<"%TEMP%\nova-disk.txt"
rem Which controller: RKCPFE2C is the microSD slot, RKCP0D40 the eMMC.
pnputil /enum-devices /class DiskDrive /connected /relations >> "%LOG%" 2>&1
pnputil /enum-devices /class SDHost >> "%LOG%" 2>&1

rem An image written to two disks gives both the same GUIDs, and Windows then
rem takes one disk offline. This disk gets its own, then a restart, so that
rem nothing (the boot files least of all) keeps an old one.
if not exist "%MEDIA%\NovaGuid.tag" (
    call :say "Giving disk %DISK% its own ID."
    set "IMGID="
    set /p IMGID=<"%MEDIA%\NOVAPE.TAG"
    X:\Nova\novagpt.exe %DISK% !IMGID! >> "%LOG%" 2>&1
    set "RC=!errorlevel!"
    > "%MEDIA%\NovaGuid.tag" echo novagpt returned !RC! %DATE% %TIME%
    if "!RC!"=="0" (
        call :say "Done. Restarting Windows PE once, then the deployment goes on."
        ping -n 6 127.0.0.1 >nul
        wpeutil reboot
        ping -n 60 127.0.0.1 >nul
        exit /b 0
    )
    if "!RC!"=="10" (
        call :say "It has its own already."
    ) else call :say "Not done (result !RC!). Going on with the image's own IDs."
)
set "TOOLS=W:\NovaTools"
set "SCRATCH=W:\NovaScratch"
if not exist "%SCRATCH%\" mkdir "%SCRATCH%" >> "%LOG%" 2>&1
rem NovaApplied.tag: unpacked completely. Without it, a stopped unpacking starts over.
if exist W:\install.wim (
    if not exist "%MEDIA%\NovaApplied.tag" call :unpack || goto :fail
    del W:\install.wim >> "%LOG%" 2>&1
)
if not exist W:\Windows\System32\config\SYSTEM (
    call :say "There is no Windows on W:."
    goto :fail
)
rem Steps 1-4 done before (a stop at the boot files): go on with step 5.
if exist "%MEDIA%\NovaStaged.tag" (
    call :say "Files, drivers and settings are in place already."
    goto :bootfiles
)

call :say "Step 1 of 5: copying the Nova files to C:\NovaTools (about 1 minute)."
if exist W:\NovaPayload.wim (
    if not exist "%TOOLS%\" mkdir "%TOOLS%" >> "%LOG%" 2>&1
    dism /English /ScratchDir:%SCRATCH% /LogPath:"%LOGS%\dism-payload.log" /Apply-Image /ImageFile:W:\NovaPayload.wim /Index:1 /ApplyDir:%TOOLS% >> "%LOG%" 2>&1 || goto :fail
)
if not exist "%TOOLS%\Setup\Nova-FirstSetup.ps1" (
    call :say "The Nova files are missing on the Windows partition."
    goto :fail
)
if not exist "%TOOLS%\Logs\" mkdir "%TOOLS%\Logs" >> "%LOG%" 2>&1

call :drivers || goto :fail

call :say "Step 3 of 5: Windows settings and driver certificates."
rem Windows' recovery system (0.8 GB) has no driver for the disk here, and recovery is off.
if exist W:\Windows\System32\Recovery\winre.wim del /f /a W:\Windows\System32\Recovery\winre.wim >> "%LOG%" 2>&1
call :system || goto :fail
call :software || goto :fail
call :defaultuser

call :say "Step 4 of 5: answer file and first-start scripts."
if not exist W:\Windows\Panther\ mkdir W:\Windows\Panther >> "%LOG%" 2>&1
copy /y "%TOOLS%\Setup\unattend.xml" W:\Windows\Panther\unattend.xml >> "%LOG%" 2>&1 || goto :fail
if not exist W:\Windows\Setup\Scripts\ mkdir W:\Windows\Setup\Scripts >> "%LOG%" 2>&1
copy /y "%TOOLS%\Setup\SetupComplete.cmd" W:\Windows\Setup\Scripts\SetupComplete.cmd >> "%LOG%" 2>&1 || goto :fail
> "%MEDIA%\NovaStaged.tag" echo Steps 1-4 done %DATE% %TIME%

:bootfiles
call :say "Step 5 of 5: Windows boot files. Do not switch off now (a few seconds)."
rem WinPE starts from the same EFI partition. Its BCD steps aside, so bcdboot
rem writes a new one; if anything fails it goes back (:fail).
set "BCD=S:\EFI\Microsoft\Boot\BCD"
if exist %BCD% if not exist %BCD%.winpe (
    attrib -h -s -r %BCD% >nul 2>&1
    ren %BCD% BCD.winpe >> "%LOG%" 2>&1 || goto :fail
)
for %%f in (LOG LOG1 LOG2) do if exist %BCD%.%%f del /f /a %BCD%.%%f >> "%LOG%" 2>&1
rem bcdboot takes the boot files from W:\Windows, the new Windows.
bcdboot W:\Windows /s S: /f UEFI /v >> "%LOG%" 2>&1
if errorlevel 1 (
    call :say "  WinPE's bcdboot refused; trying the new Windows' own bcdboot."
    W:\Windows\System32\bcdboot.exe W:\Windows /s S: /f UEFI /v >> "%LOG%" 2>&1
    if errorlevel 1 (
        call :say "  bcdboot refused again; setting up the boot files by hand."
        call :manualboot || goto :fail
    )
)
if not exist "%BCD%" goto :fail
bcdedit /store %BCD% /set {default} testsigning on >> "%LOG%" 2>&1 || goto :fail
rem Recovery off: Windows' own WinRE has no driver for the SD slot or the eMMC, so
rem Automatic Repair could not see Windows. The rescue entry below can.
bcdedit /store %BCD% /set {default} recoveryenabled No >> "%LOG%" 2>&1
bcdedit /store %BCD% /set {default} bootstatuspolicy IgnoreAllFailures >> "%LOG%" 2>&1
bcdedit /store %BCD% /set {default} bootmenupolicy Legacy >> "%LOG%" 2>&1
if exist "%MEDIA%\NovaKd.tag" (
    call :say "  Kernel debugger on the debug UART: on."
    bcdedit /store %BCD% /dbgsettings serial debugport:1 baudrate:115200 >> "%LOG%" 2>&1
    bcdedit /store %BCD% /set {default} debug on >> "%LOG%" 2>&1
)
call :bootmenu
if not exist S:\EFI\Boot\bootaa64.efi (
    if not exist S:\EFI\Boot\ mkdir S:\EFI\Boot >> "%LOG%" 2>&1
    copy /y S:\EFI\Microsoft\Boot\bootmgfw.efi S:\EFI\Boot\bootaa64.efi >> "%LOG%" 2>&1 || goto :fail
)
bcdedit /store %BCD% /enum all >> "%LOG%" 2>&1

rem The firmware lists this disk's Windows by \EFI\Microsoft\Boot\bootmgfw.efi
rem on the EFI partition, or starts \EFI\Boot\bootaa64.efi there; both are the
rem new Windows' now. The first line is this disk's ID (nova-find.cmd).
> "%MEDIA%\NovaDeployed.tag" echo %NOVAID%
>> "%MEDIA%\NovaDeployed.tag" echo Deployed %DATE% %TIME%
if not exist "%MEDIA%\NovaDeployed.tag" goto :fail
if exist "%MEDIA%\NovaStaged.tag" del "%MEDIA%\NovaStaged.tag" >> "%LOG%" 2>&1
if exist "%MEDIA%\NovaApplied.tag" del "%MEDIA%\NovaApplied.tag" >> "%LOG%" 2>&1
if exist W:\NovaPayload.wim del W:\NovaPayload.wim >> "%LOG%" 2>&1
rmdir /s /q "%SCRATCH%" >> "%LOG%" 2>&1
echo.
call :say "Done. The Nova restarts in 5 seconds and Windows setup starts."
copy /y "%LOG%" "%TOOLS%\Logs\deploy.log" >nul 2>&1
echo Do not switch it off now: the last writes are still going to the disk.
ping -n 6 127.0.0.1 >nul
rem wpeutil closes WinPE properly, which writes the FAT volumes out.
wpeutil reboot
ping -n 60 127.0.0.1 >nul
exit /b 0

rem ----------------------------------------------------------- compact Windows --
rem As on the RG Vita Pro: the system files stay compressed on the disk. Only
rem Windows' own tools can unpack them that way, so not on the PC.
:unpack
call :say "Unpacking Windows in compact form (10 to 45 minutes; the percentage shows it is working)."
dism /English /ScratchDir:%SCRATCH% /LogPath:"%LOGS%\dism-apply.log" /Apply-Image /ImageFile:W:\install.wim /Index:1 /ApplyDir:W:\ /Compact
rem DISM's errors can be negative, so not "if errorlevel 1".
if not "%errorlevel%"=="0" (
    call :say "Windows was not unpacked (result !errorlevel!). See NovaLogs\dism-apply.log."
    exit /b 1
)
rem The root folder of a Windows drive is hidden and system (nova_image.py, root_attributes).
attrib +h +s W:\ >> "%LOG%" 2>&1
compact /q W:\Windows\System32\shell32.dll >> "%LOG%" 2>&1
> "%MEDIA%\NovaApplied.tag" echo Unpacked %DATE% %TIME%
call :say "Windows is unpacked."
exit /b 0

rem ----------------------------------------------------------------- drivers --
:drivers
set "SET=%TOOLS%\Drivers\Offline"
set /a TOTAL=0
for /f %%c in ('dir /b /ad "%SET%" ^| find /c /v ""') do set /a TOTAL=%%c
if %TOTAL% EQU 0 (
    call :say "No offline drivers in %SET%."
    exit /b 1
)
call :say "Step 2 of 5: %TOTAL% drivers in one pass (2 to 4 minutes, no output meanwhile)."
set "DISMLOG=%LOGS%\dism-drivers.log"
dism /English /ScratchDir:%SCRATCH% /LogPath:"%DISMLOG%" /Image:W:\ /Add-Driver /Driver:"%SET%" /Recurse /ForceUnsigned > "%SCRATCH%\drivers.txt" 2>&1
set "RC=!errorlevel!"
type "%SCRATCH%\drivers.txt" >> "%LOG%"
set "OK=0"
for /f %%c in ('type "%SCRATCH%\drivers.txt" ^| find /c "successfully installed"') do set "OK=%%c"
call :say "  %OK% of %TOTAL% drivers installed (result %RC%)."
if "%RC%"=="0" if %OK% GEQ %TOTAL% exit /b 0
rem WinPE is 22621 and the new Windows is 26300. If this DISM refuses it, the
rem new Windows brings its own; each driver gets a try on its own with both.
call :say "  The pass was not clean; adding each driver on its own."
if exist "%TOOLS%\Setup\DriversMissing.txt" del "%TOOLS%\Setup\DriversMissing.txt"
for /f "delims=" %%p in ('dir /b /ad "%SET%"') do call :onedriver "%%p"
exit /b 0

:onedriver
dism /English /ScratchDir:%SCRATCH% /LogPath:"%DISMLOG%" /Image:W:\ /Add-Driver /Driver:"%SET%\%~1" /Recurse /ForceUnsigned >> "%LOG%" 2>&1
rem Driver errors are negative, so not "if errorlevel 1".
if "%errorlevel%"=="0" (
    call :say "    %~1: added"
    exit /b 0
)
W:\Windows\System32\Dism.exe /English /ScratchDir:%SCRATCH% /LogPath:"%DISMLOG%" /Image:W:\ /Add-Driver /Driver:"%SET%\%~1" /Recurse /ForceUnsigned >> "%LOG%" 2>&1
if "%errorlevel%"=="0" (
    call :say "    %~1: added with the new Windows' DISM"
    exit /b 0
)
call :say "    %~1: FAILED; Windows setup tries it again"
>> "%TOOLS%\Setup\DriversMissing.txt" echo %~1
exit /b 0

rem ------------------------------------------------------------- SYSTEM hive --
:system
reg load HKLM\NOVASYS W:\Windows\System32\config\SYSTEM >> "%LOG%" 2>&1 || exit /b 1
set "CS="
for /f "tokens=3" %%v in ('reg query HKLM\NOVASYS\Select /v Current ^| find "Current"') do set /a CS=%%v
if not defined CS goto :systemfail
set "CS=00%CS%"
set "SYS=HKLM\NOVASYS\ControlSet%CS:~-3%"
rem The microSD driver (dwcmshc) with the GPIO driver its card-detect line needs
rem (rk3xgpio), the eMMC driver (dwcsdhc) and the disk driver on both (sdstor)
rem start with the kernel, whichever disk this is: without its driver Windows
rem stops with 0x7B, and a card image may be moved to eMMC.
rem StartOverride lets Windows lower a driver it did not start from; it goes.
for %%s in (dwcmshc dwcsdhc Rk3xGPIO sdstor) do (
    reg query "%SYS%\Services\%%s" /v ImagePath >> "%LOG%" 2>&1
    if errorlevel 1 (
        call :say "  The boot driver %%s is not in the new Windows. It could not start from a microSD card or eMMC."
        goto :systemfail
    )
    reg add "%SYS%\Services\%%s" /v Start /t REG_DWORD /d 0 /f >> "%LOG%" 2>&1 || goto :systemfail
    reg query "%SYS%\Services\%%s\StartOverride" >nul 2>&1
    if not errorlevel 1 reg delete "%SYS%\Services\%%s\StartOverride" /f >> "%LOG%" 2>&1 || goto :systemfail
)
rem sdport refuses every command without these two tables (the INFs have them).
for %%s in (dwcmshc dwcsdhc) do (
    reg query "%SYS%\Services\%%s\Parameters" /v SdCmdFlags >nul 2>&1 || reg add "%SYS%\Services\%%s\Parameters" /v SdCmdFlags /t REG_BINARY /d 05010601081109190a190d111001110112011701180519051a011b011c012005210526052a0134023502370138012201230524012501 /f >> "%LOG%" 2>&1 || goto :systemfail
    reg query "%SYS%\Services\%%s\Parameters" /v SdAppCmdFlags >nul 2>&1 || reg add "%SYS%\Services\%%s\Parameters" /v SdAppCmdFlags /t REG_BINARY /d 06010d01160117013301120119011a0126012b012c012d012e012f0130013101 /f >> "%LOG%" 2>&1 || goto :systemfail
    reg query "%SYS%\Services\%%s" /s >> "%LOG%" 2>&1
)
rem Crash dumps to the eMMC: off in its driver by default. The microSD
rem driver's are always on.
reg add "%SYS%\Services\dwcsdhc\Parameters" /v CrashDump /t REG_DWORD /d 1 /f >> "%LOG%" 2>&1 || goto :systemfail
call :say "  Boot drivers for microSD and eMMC: present, starting with the kernel."
rem The clock chip holds UTC.
reg add "%SYS%\Control\TimeZoneInformation" /v RealTimeIsUniversal /t REG_DWORD /d 1 /f >> "%LOG%" 2>&1 || goto :systemfail
rem No hibernation or fast startup; the third value is worproject's fix for a
rem WHEA stop at shutdown on RK3588.
reg add "%SYS%\Control\Power" /v HibernateEnabled /t REG_DWORD /d 0 /f >> "%LOG%" 2>&1 || goto :systemfail
reg add "%SYS%\Control\Power" /v HibernateEnabledDefault /t REG_DWORD /d 0 /f >> "%LOG%" 2>&1
reg add "%SYS%\Control\Session Manager\Power" /v HiberbootEnabled /t REG_DWORD /d 0 /f >> "%LOG%" 2>&1 || goto :systemfail
reg add "%SYS%\Control\Session Manager" /v PowerSimulateHiberBugcheck /t REG_DWORD /d 0x40 /f >> "%LOG%" 2>&1
rem A stop screen shows its four numbers, writes a dump and restarts (without that
rem the board needs its power pulled).
reg add "%SYS%\Control\CrashControl" /v AutoReboot /t REG_DWORD /d 1 /f >> "%LOG%" 2>&1 || goto :systemfail
reg add "%SYS%\Control\CrashControl" /v CrashDumpEnabled /t REG_DWORD /d 7 /f >> "%LOG%" 2>&1
reg add "%SYS%\Control\CrashControl" /v AlwaysKeepMemoryDump /t REG_DWORD /d 1 /f >> "%LOG%" 2>&1
reg add "%SYS%\Control\CrashControl" /v DisplayParameters /t REG_DWORD /d 1 /f >> "%LOG%" 2>&1
rem No full reports of a running Windows: one writes 1.2 GB to the card and holds everything up for a minute.
reg add "%SYS%\Control\CrashControl\FullLiveKernelReports" /v FullLiveReportsMax /t REG_DWORD /d 0 /f >> "%LOG%" 2>&1
rem Drivers stay in memory (85 MB, most of it is there anyway): a restart with full memory hung when Windows needed a
rem piece of one after the card was off.
reg add "%SYS%\Control\Session Manager\Memory Management" /v DisablePagingExecutive /t REG_DWORD /d 1 /f >> "%LOG%" 2>&1
rem No automatic device encryption.
reg add "%SYS%\Control\BitLocker" /v PreventDeviceEncryption /t REG_DWORD /d 1 /f >> "%LOG%" 2>&1 || goto :systemfail
rem Smart App Control off. A new Windows starts it in evaluation mode (2), from
rem which it can switch itself on and block DXVK and other programs Microsoft does
rem not know. Defender is not touched. Nova-FirstLogon.ps1 sets it again.
reg add "%SYS%\Control\CI\Policy" /v VerifiedAndReputablePolicyState /t REG_DWORD /d 0 /f >> "%LOG%" 2>&1
rem Fewer small writes to the card or eMMC. Tuning only: a failure does not stop.
reg add "%SYS%\Control\FileSystem" /v NtfsDisableLastAccessUpdate /t REG_DWORD /d 0x80000001 /f >> "%LOG%" 2>&1
reg add "%SYS%\Control\FileSystem" /v NtfsDisable8dot3NameCreation /t REG_DWORD /d 1 /f >> "%LOG%" 2>&1
for %%s in (WSearch DiagTrack) do (
    reg query "%SYS%\Services\%%s" /v Start >nul 2>&1
    if not errorlevel 1 reg add "%SYS%\Services\%%s" /v Start /t REG_DWORD /d 4 /f >> "%LOG%" 2>&1
)
reg unload HKLM\NOVASYS >> "%LOG%" 2>&1 || exit /b 1
exit /b 0
:systemfail
reg unload HKLM\NOVASYS >> "%LOG%" 2>&1
exit /b 1

rem ----------------------------------------------------------- SOFTWARE hive --
:software
reg load HKLM\NOVASOFT W:\Windows\System32\config\SOFTWARE >> "%LOG%" 2>&1 || exit /b 1
set "SW=HKLM\NOVASOFT"
set "SWRC=0"
rem Trusted before Windows first starts: Root and Trusted Publishers.
if exist "%TOOLS%\Setup\Certs.reg" (
    reg import "%TOOLS%\Setup\Certs.reg" >> "%LOG%" 2>&1 || call :say "  The certificates were not imported; Windows setup does it."
)
reg add %SW%\Microsoft\Windows\CurrentVersion\OOBE /v BypassNRO /t REG_DWORD /d 1 /f >> "%LOG%" 2>&1
rem Reserved storage off (about 5 GB more free); only works before the first start.
reg add %SW%\Microsoft\Windows\CurrentVersion\ReserveManager /v ShippedWithReserves /t REG_DWORD /d 0 /f >> "%LOG%" 2>&1
rem Windows' start plan (ReadyBoot, part 0x20 of SysMain) reads 900 MB ahead and keeps the card busy; and SysMain would
rem move the start-up files together on the card, 5 GB of writes for nothing. Its memory compression stays.
reg add "%SW%\Microsoft\Windows NT\CurrentVersion\Superfetch" /v AdminDisable /t REG_DWORD /d 0x20 /f >> "%LOG%" 2>&1
reg add %SW%\Microsoft\Windows\CurrentVersion\OptimalLayout /v EnableAutoLayout /t REG_DWORD /d 0 /f >> "%LOG%" 2>&1
reg add %SW%\Policies\Microsoft\Windows\OneDrive /v DisableFileSyncNGSC /t REG_DWORD /d 1 /f >> "%LOG%" 2>&1
reg add %SW%\Policies\Microsoft\Windows\CloudContent /v DisableCloudOptimizedContent /t REG_DWORD /d 1 /f >> "%LOG%" 2>&1
rem Not downloaded again after setup: Outlook, Dev Home and Teams (TFLUpdate).
for %%u in (OutlookUpdate DevHomeUpdate TFLUpdate) do reg delete %SW%\Microsoft\WindowsUpdate\Orchestrator\UScheduler_Oobe\%%u /f >> "%LOG%" 2>&1
rem Windows Update does not replace the test drivers.
reg add %SW%\Policies\Microsoft\Windows\WindowsUpdate /v ExcludeWUDriversInQualityUpdate /t REG_DWORD /d 1 /f >> "%LOG%" 2>&1 || set "SWRC=1"
reg add %SW%\Microsoft\Windows\CurrentVersion\DriverSearching /v SearchOrderConfig /t REG_DWORD /d 0 /f >> "%LOG%" 2>&1 || set "SWRC=1"
rem Windows only updates when the user asks for it (Settings, Check for updates).
reg add %SW%\Policies\Microsoft\Windows\WindowsUpdate\AU /v NoAutoUpdate /t REG_DWORD /d 1 /f >> "%LOG%" 2>&1 || set "SWRC=1"
rem Screen off and sleep: never (a test board must not look dead; sleep is untested).
for %%g in (3c0bc021-c8a8-4e07-a973-6b14cbcb2b7e 29f6c1db-86da-48c5-9fdb-f2b67b1f44da) do (
    for %%v in (ACSettingIndex DCSettingIndex) do reg add "%SW%\Policies\Microsoft\Power\PowerSettings\%%g" /v %%v /t REG_DWORD /d 0 /f >> "%LOG%" 2>&1
)
reg unload HKLM\NOVASOFT >> "%LOG%" 2>&1 || exit /b 1
exit /b %SWRC%

rem ------------------------------------------------------------ new accounts --
:defaultuser
reg load HKLM\NOVADEF W:\Users\Default\NTUSER.DAT >> "%LOG%" 2>&1
if errorlevel 1 exit /b 0
for %%v in (OneDriveSetup OneDrive) do reg delete "HKLM\NOVADEF\Software\Microsoft\Windows\CurrentVersion\Run" /v %%v /f >nul 2>&1
reg unload HKLM\NOVADEF >> "%LOG%" 2>&1
exit /b 0

rem --------------------------------------------------------------- boot menu --
rem Windows starts after 5 seconds (at once when setup has passed, see
rem Nova-FirstLogon.ps1); safe mode (no GPU driver) and this WinPE
rem (rescue) can be picked with a keyboard. A failure here does not stop.
:bootmenu
bcdedit /store %BCD% /set {bootmgr} displaybootmenu yes >> "%LOG%" 2>&1
set "SAFE="
for /f "tokens=2 delims={}" %%g in ('bcdedit /store %BCD% /copy {default} /d "Windows 11 safe mode - if the screen stays black"') do set "SAFE={%%g}"
if defined SAFE bcdedit /store %BCD% /set %SAFE% safeboot minimal >> "%LOG%" 2>&1
set "RAM="
for /f "tokens=2 delims={}" %%g in ('bcdedit /store %BCD% /create /d "Nova rescue disk" /device') do set "RAM={%%g}"
set "PE="
if defined RAM for /f "tokens=2 delims={}" %%g in ('bcdedit /store %BCD% /create /d "Nova rescue - logs, GPU driver off" /application osloader') do set "PE={%%g}"
if defined PE (
    bcdedit /store %BCD% /set %RAM% ramdisksdidevice partition=S: >> "%LOG%" 2>&1
    bcdedit /store %BCD% /set %RAM% ramdisksdipath \Boot\boot.sdi >> "%LOG%" 2>&1
    bcdedit /store %BCD% /set !PE! device "ramdisk=[S:]\nova-pe\boot.wim,%RAM%" >> "%LOG%" 2>&1
    bcdedit /store %BCD% /set !PE! osdevice "ramdisk=[S:]\nova-pe\boot.wim,%RAM%" >> "%LOG%" 2>&1
    bcdedit /store %BCD% /set !PE! path \windows\system32\boot\winload.efi >> "%LOG%" 2>&1
    bcdedit /store %BCD% /set !PE! systemroot \windows >> "%LOG%" 2>&1
    bcdedit /store %BCD% /set !PE! winpe yes >> "%LOG%" 2>&1
    bcdedit /store %BCD% /set !PE! detecthal yes >> "%LOG%" 2>&1
    bcdedit /store %BCD% /set !PE! testsigning on >> "%LOG%" 2>&1
    bcdedit /store %BCD% /set !PE! nointegritychecks on >> "%LOG%" 2>&1
    bcdedit /store %BCD% /set !PE! loadoptions NOVAID-%NOVAID% >> "%LOG%" 2>&1
    bcdedit /store %BCD% /displayorder !PE! /addlast >> "%LOG%" 2>&1
)
if defined SAFE bcdedit /store %BCD% /displayorder %SAFE% /addlast >> "%LOG%" 2>&1
bcdedit /store %BCD% /timeout 5 >> "%LOG%" 2>&1
echo Boot menu: safe mode %SAFE%, rescue %PE%. >> "%LOG%"
exit /b 0

rem What bcdboot does, one step at a time (from the Vita Pro's script).
:manualboot
set "MB=S:\EFI\Microsoft\Boot"
if not exist "%MB%\" mkdir "%MB%" >> "%LOG%" 2>&1 || exit /b 1
xcopy /e /i /y /h W:\Windows\Boot\EFI "%MB%" >> "%LOG%" 2>&1 || exit /b 1
xcopy /e /i /y /h W:\Windows\Boot\Fonts "%MB%\Fonts" >> "%LOG%" 2>&1 || exit /b 1
xcopy /e /i /y /h W:\Windows\Boot\Resources "%MB%\Resources" >> "%LOG%" 2>&1
if not exist "%MB%\bootmgfw.efi" exit /b 1
if exist "%BCD%" del /f /a "%BCD%" >> "%LOG%" 2>&1
bcdedit /createstore %BCD% >> "%LOG%" 2>&1 || exit /b 1
bcdedit /store %BCD% /create {bootmgr} /d "Windows Boot Manager" >> "%LOG%" 2>&1 || exit /b 1
bcdedit /store %BCD% /set {bootmgr} device partition=S: >> "%LOG%" 2>&1 || exit /b 1
bcdedit /store %BCD% /set {bootmgr} path \EFI\Microsoft\Boot\bootmgfw.efi >> "%LOG%" 2>&1 || exit /b 1
set "OS="
for /f "tokens=2 delims={}" %%g in ('bcdedit /store %BCD% /create /d "Windows 11" /application osloader') do set "OS={%%g}"
if not defined OS exit /b 1
bcdedit /store %BCD% /set %OS% device partition=W: >> "%LOG%" 2>&1 || exit /b 1
bcdedit /store %BCD% /set %OS% osdevice partition=W: >> "%LOG%" 2>&1 || exit /b 1
bcdedit /store %BCD% /set %OS% path \Windows\system32\winload.efi >> "%LOG%" 2>&1 || exit /b 1
bcdedit /store %BCD% /set %OS% systemroot \Windows >> "%LOG%" 2>&1 || exit /b 1
bcdedit /store %BCD% /set %OS% locale en-US >> "%LOG%" 2>&1
bcdedit /store %BCD% /set %OS% nx OptIn >> "%LOG%" 2>&1
bcdedit /store %BCD% /displayorder %OS% >> "%LOG%" 2>&1 || exit /b 1
bcdedit /store %BCD% /default %OS% >> "%LOG%" 2>&1 || exit /b 1
exit /b 0

:fail
echo.
if exist S:\EFI\Microsoft\Boot\BCD.winpe (
    if exist S:\EFI\Microsoft\Boot\BCD del /f /a S:\EFI\Microsoft\Boot\BCD
    ren S:\EFI\Microsoft\Boot\BCD.winpe BCD
)
call :say "Deployment stopped. The log is NovaLogs\deploy.log on the NOVA volume."
if exist W:\Windows\INF\setupapi.offline.log copy /y W:\Windows\INF\setupapi.offline.log "%LOGS%\" >nul 2>&1
echo Before you switch off, type:  wpeutil shutdown
echo (without it the log may not reach the disk). Without a keyboard, wait a minute.
exit /b 1

rem One line with the time, on screen and in the log.
:say
echo [%TIME:~0,8%] %~1
echo [%TIME:~0,8%] %~1 >> "%LOG%"
exit /b 0
