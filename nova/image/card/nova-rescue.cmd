@echo off
setlocal enabledelayedexpansion
rem SPDX-License-Identifier: BSD-2-Clause-Patent
rem Copyright (c) 2026, Notime2d8
rem   nova-rescue.cmd D:   (the NOVA volume)
rem The WinPE of a disk that is deployed already: copies Windows' logs to
rem NovaLogs\rescue on this volume, then a small menu.
set "MEDIA=%~1"
set "RUN=%~dp0"
set "OUT=%MEDIA%\NovaLogs\rescue"
if not exist "%OUT%\" mkdir "%OUT%"
set "LOG=%OUT%\rescue.log"
echo Rescue, %DATE% %TIME% > "%LOG%"
echo.
echo Indiedroid Nova rescue
echo.
call "%RUN%nova-letters.cmd" %MEDIA% "%LOG%"
if errorlevel 1 (
    echo The Windows partition was not found. See %LOG%.
    exit /b 1
)
call :logs
if exist X:\Nova\UsbKeyboard.cmd call X:\Nova\UsbKeyboard.cmd
:menu
echo.
echo   1  Turn the GPU driver off (black screen in Windows)
echo   2  Turn the GPU driver on again
echo   3  Copy the logs again
echo   4  Restart into Windows
echo   5  Shut down
echo   6  Command prompt (Windows is W:, this volume is %MEDIA%)
set "PICK="
set /p PICK=Number, then Enter: 
if "%PICK%"=="1" call W:\NovaTools\NovaGpuOff.cmd W:
if "%PICK%"=="2" call W:\NovaTools\NovaGpuOn.cmd W:
if "%PICK%"=="3" call :logs
if "%PICK%"=="4" (
    wpeutil reboot
    ping -n 60 127.0.0.1 >nul
    exit /b 0
)
if "%PICK%"=="5" (
    wpeutil shutdown
    ping -n 60 127.0.0.1 >nul
    exit /b 0
)
if "%PICK%"=="6" exit /b 0
goto :menu

:logs
echo Copying the logs to NovaLogs\rescue on the NOVA volume.
xcopy /e /i /y /q W:\NovaTools\Logs "%OUT%\NovaTools" >> "%LOG%" 2>&1
for %%f in (Panther\setupact.log Panther\setuperr.log Panther\UnattendGC\setupact.log Panther\UnattendGC\setuperr.log INF\setupapi.dev.log INF\setupapi.setup.log INF\setupapi.offline.log ntbtlog.txt) do (
    set "N=%%f"
    set "N=!N:\=-!"
    if exist "W:\Windows\%%f" copy /y "W:\Windows\%%f" "%OUT%\!N!" >> "%LOG%" 2>&1
)
for %%f in (System Application Setup) do if exist "W:\Windows\System32\winevt\Logs\%%f.evtx" copy /y "W:\Windows\System32\winevt\Logs\%%f.evtx" "%OUT%\" >> "%LOG%" 2>&1
if exist W:\Windows\Minidump\ xcopy /e /i /y /q W:\Windows\Minidump "%OUT%\Minidump" >> "%LOG%" 2>&1
if exist W:\Windows\MEMORY.DMP echo W:\Windows\MEMORY.DMP is there too, too large for this volume. >> "%LOG%"
reg load HKLM\NOVARES W:\Windows\System32\config\SYSTEM >> "%LOG%" 2>&1
if errorlevel 1 exit /b 0
set "CS=1"
for /f "tokens=3" %%v in ('reg query HKLM\NOVARES\Select /v Current ^| find "Current"') do set /a CS=%%v
set "CS=00%CS%"
reg query "HKLM\NOVARES\ControlSet%CS:~-3%\Enum\ACPI" /s > "%OUT%\enum-acpi.txt" 2>&1
reg query "HKLM\NOVARES\ControlSet%CS:~-3%\Services\maliwddm" /s > "%OUT%\maliwddm-service.txt" 2>&1
reg unload HKLM\NOVARES >> "%LOG%" 2>&1
echo Logs copied.
exit /b 0
