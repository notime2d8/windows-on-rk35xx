@echo off
rem Restores every value VitaTune.ps1 changed, from tune-backup.json in this folder.
net session >nul 2>&1 || (powershell -NoProfile -Command "Start-Process -Verb RunAs -FilePath '%~f0'" & exit /b)
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0VitaTune.ps1" -Mode undo
type "%~dp0tune-log.txt" | more
echo Restart once for everything to take effect.
pause
