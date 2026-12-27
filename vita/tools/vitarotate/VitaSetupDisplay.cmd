@echo off
setlocal
if /i "%~1"=="watch" goto watch

set "TASK=VitaProSetupDisplay"
set "VITA_LOG=%SystemRoot%\Temp\VitaSetupDisplay.log"
schtasks /Create /TN "%TASK%" /SC ONSTART /RU SYSTEM /TR "cmd.exe /d /c %SystemRoot%\System32\VitaSetupDisplay.cmd watch" /F >> "%VITA_LOG%" 2>&1
if not errorlevel 1 schtasks /Run /TN "%TASK%" >> "%VITA_LOG%" 2>&1
exit /b 0

:watch
set "VITA_LOG=%SystemRoot%\Temp\VitaSetupDisplay.log"
reg query HKLM\SYSTEM\Setup /v OOBEInProgress 2>nul | findstr /i /r /c:"0x1$" >nul
if not errorlevel 1 goto rotate
reg query HKLM\SYSTEM\Setup /v SystemSetupInProgress 2>nul | findstr /i /r /c:"0x1$" >nul
if not errorlevel 1 goto rotate
schtasks /Delete /TN VitaProSetupDisplay /F >> "%VITA_LOG%" 2>&1
exit /b 0

:rotate
start "" /wait "%SystemRoot%\System32\VitaRotate.exe" /watch
echo Vita Pro console rotation returned %errorlevel%. >> "%VITA_LOG%"
exit /b 0
