@echo off
rem SPDX-License-Identifier: BSD-2-Clause-Patent
rem Copyright (c) 2026, Notime2d8
rem Right-click, Run as administrator, in a Windows that runs from the microSD
rem card: writes a Nova image file to the eMMC module. Everything on the eMMC
rem is erased; it names the disk and asks before that.
rem   NovaInstallToEmmc.cmd [image.img]    (without a name it looks for
rem   Nova-Windows*.img at the root of every drive)
net session >nul 2>&1 || (echo Run this as administrator. & pause & exit /b 1)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0NovaInstallToEmmc.ps1" %*
pause
