@echo off
rem SPDX-License-Identifier: BSD-2-Clause-Patent
rem Copyright (c) 2026, Notime2d8
rem Right-click, Run as administrator: writes the report to the Desktop and
rem to C:\NovaTools\Logs, then copies all logs to the NOVA volume.
net session >nul 2>&1 || (echo Run this as administrator. & pause & exit /b 1)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Get-NovaStatus.ps1"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Copy-Logs.ps1"
pause
