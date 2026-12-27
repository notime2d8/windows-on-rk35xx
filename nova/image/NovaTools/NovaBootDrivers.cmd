@echo off
rem SPDX-License-Identifier: BSD-2-Clause-Patent
rem Copyright (c) 2026, Notime2d8
rem Right-click, Run as administrator, before you copy this Windows from the
rem microSD card to an eMMC module or back (see NovaBootDrivers.ps1).
net session >nul 2>&1 || (echo Run this as administrator. & pause & exit /b 1)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0NovaBootDrivers.ps1"
pause
