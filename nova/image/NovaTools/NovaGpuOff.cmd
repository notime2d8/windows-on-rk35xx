@echo off
setlocal
rem SPDX-License-Identifier: BSD-2-Clause-Patent
rem Copyright (c) 2026, Notime2d8
rem Turns the Mali GPU driver (maliwddm) off, so Windows shows the firmware's
rem picture through Basic Display again. The driver's trace of the bad start
rem is saved first (the next start clears it).
rem   In Windows (also safe mode): right-click, Run as administrator.
rem   In WinPE or WinRE: NovaGpuOff.cmd W:   (the drive Windows is on; without
rem   it the drive this file is on is used)
rem After wddm-mali's docs/RK3588-OTHER-BOARDS.md, section 6.
set "START=4"
set "WORD=off"
set "WIN=%~1"
if not defined WIN set "WIN=%~d0"
set "KEY=Enum\ACPI\RKCP7410\0\Device Parameters\maliwddm"
if /i "%WIN%"=="%SystemDrive%" goto :online

if not exist "%WIN%\Windows\System32\config\SYSTEM" (
    echo There is no Windows on %WIN%. Give its drive letter: %~nx0 W:
    exit /b 1
)
reg load HKLM\NOVAGPU "%WIN%\Windows\System32\config\SYSTEM" >nul || (
    echo Could not open that Windows' registry.
    exit /b 1
)
set "CS=1"
for /f "tokens=3" %%v in ('reg query HKLM\NOVAGPU\Select /v Current ^| find "Current"') do set /a CS=%%v
set "CS=00%CS%"
set "ROOT=HKLM\NOVAGPU\ControlSet%CS:~-3%"
call :work
reg unload HKLM\NOVAGPU >nul
exit /b %RC%

:online
net session >nul 2>&1 || (
    echo Run this as administrator ^(right-click^).
    pause
    exit /b 1
)
set "ROOT=HKLM\SYSTEM\CurrentControlSet"
call :work
if "%RC%"=="0" echo Restart Windows now.
pause
exit /b %RC%

:work
set "RC=1"
set "LOGS=%WIN%\NovaTools\Logs"
if not exist "%LOGS%\" mkdir "%LOGS%"
reg query "%ROOT%\%KEY%" >nul 2>&1 && (
    reg export "%ROOT%\%KEY%" "%LOGS%\maliwddm-trace.reg" /y >nul 2>&1
    reg query "%ROOT%\%KEY%" /s > "%LOGS%\maliwddm-trace.txt" 2>&1
    echo Driver trace saved in %LOGS%.
)
reg query "%ROOT%\Services\maliwddm" /v Start >nul 2>&1 || (
    echo The GPU driver is not installed; nothing to turn %WORD%.
    set "RC=0"
    exit /b 0
)
reg add "%ROOT%\Services\maliwddm" /v Start /t REG_DWORD /d %START% /f >nul && set "RC=0"
if "%RC%"=="0" (echo The GPU driver is %WORD% from the next start.) else echo Could not turn the GPU driver %WORD%.
echo %DATE% %TIME% GPU driver %WORD%, result %RC% >> "%LOGS%\gpu-switch.log"
exit /b 0
