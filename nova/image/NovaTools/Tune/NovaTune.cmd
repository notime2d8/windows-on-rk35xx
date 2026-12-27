@echo off
rem Turns off the ads, suggestions, services and tasks listed in VitaTune.ps1. NovaTune-Undo.cmd puts them back.
net session >nul 2>&1 || (powershell -NoProfile -Command "Start-Process -Verb RunAs -FilePath '%~f0'" & exit /b)
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0VitaTune.ps1" -Mode apply
type "%~dp0tune-log.txt" | more
echo Restart once for everything to take effect.
pause
