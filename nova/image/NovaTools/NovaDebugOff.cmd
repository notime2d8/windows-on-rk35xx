@echo off
rem SPDX-License-Identifier: BSD-2-Clause-Patent
rem Copyright (c) 2026, Notime2d8
rem Turns the kernel debugger off again. Right-click, Run as administrator.
net session >nul 2>&1 || (echo Run this as administrator. & pause & exit /b 1)
bcdedit /debug {default} off
reg delete HKLM\SYSTEM\CurrentControlSet\Services\kbdhid\Parameters /v CrashOnCtrlScroll /f >nul 2>&1
echo.
echo Restart Windows.
pause
