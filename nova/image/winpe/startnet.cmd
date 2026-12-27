@echo off
rem SPDX-License-Identifier: BSD-2-Clause-Patent
rem Copyright (c) 2026, Notime2d8
rem Runs in WinPE on the Indiedroid Nova. Finds the NOVA volume of the disk
rem this WinPE came from (nova-find.cmd), copies its scripts to X: and runs
rem deploy-nova.cmd, or the rescue menu when that disk is deployed already.
echo Starting Windows PE on the Indiedroid Nova.
wpeinit
set "TRIES=0"
set "LOADED="
rem Both the card and the eMMC get time to show up before one is picked.
ping -n 6 127.0.0.1 >nul
:find
set "MEDIA="
call X:\Nova\nova-find.cmd
if errorlevel 2 goto :prompt
if defined MEDIA goto :run
set /a TRIES+=1
if %TRIES% LSS 5 (
    ping -n 4 127.0.0.1 >nul
    goto :find
)
rem No disk: the storage drivers in this WinPE's driver store did not take the
rem card slot or the eMMC. Load the same drivers by hand, once.
if not defined LOADED (
    set "LOADED=1"
    set "TRIES=0"
    echo No Nova disk was found. Loading the microSD and eMMC drivers by hand.
    rem GPIO first: the card slot's card-detect line hangs on it, and Windows
    rem does not start the slot without it. The eMMC does not need it.
    drvload X:\Nova\rk3xgpio\rk3xgpio.inf
    drvload X:\Nova\dwcmshc\dwcmshc.inf
    drvload X:\Nova\dwcsdhc\dwcsdhc.inf
    goto :find
)
echo.
echo The NOVA volume was not found. Nothing was changed.
echo Photograph the lines above and the list below.
pnputil /enum-devices /class SDHost
pnputil /enum-devices /problem
echo list disk> "%TEMP%\d.txt"
diskpart /s "%TEMP%\d.txt"
goto :prompt
:run
if not exist X:\Nova\run\ mkdir X:\Nova\run
copy /y %MEDIA%\*.cmd X:\Nova\run\ >nul
call X:\Nova\run\deploy-nova.cmd %MEDIA%
:prompt
rem A command prompt stays open here. WinPE alone drives only the USB 3.0
rem port; this adds keyboards on the USB 2.0 ports.
call X:\Nova\UsbKeyboard.cmd
