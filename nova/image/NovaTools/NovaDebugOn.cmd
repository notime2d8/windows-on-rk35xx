@echo off
rem SPDX-License-Identifier: BSD-2-Clause-Patent
rem Copyright (c) 2026, Notime2d8
rem Kernel debugger on the Nova's debug UART (UART2, 1500000 baud). Right-click,
rem Run as administrator, then restart. Keep the PC's tool running while the
rem Nova starts (kd-bugcheck.py or WinDbg at 1500000 baud): with nobody
rem listening the start can crawl.
rem 115200 is right here: Windows never sets this UART's speed, and the line
rem stays at the firmware's 1500000 (see the uart-kd kit's README).
net session >nul 2>&1 || (echo Run this as administrator. & pause & exit /b 1)
bcdedit /dbgsettings serial debugport:1 baudrate:115200
bcdedit /debug {default} on
rem Right Ctrl + Scroll Lock twice on a USB keyboard forces a stop (0xE2).
reg add HKLM\SYSTEM\CurrentControlSet\Services\kbdhid\Parameters /v CrashOnCtrlScroll /t REG_DWORD /d 1 /f
echo.
echo Restart Windows to use it. NovaDebugOff.cmd turns it off.
pause
