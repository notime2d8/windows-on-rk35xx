@echo off
rem SPDX-License-Identifier: BSD-2-Clause-Patent
rem Copyright (c) 2026, Notime2d8
rem Right-click, Run as administrator: copies the logs to NovaLogs\windows on
rem the NOVA volume (FAT32), which any PC can read.
net session >nul 2>&1 || (echo Run this as administrator. & pause & exit /b 1)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Copy-Logs.ps1"
pause
