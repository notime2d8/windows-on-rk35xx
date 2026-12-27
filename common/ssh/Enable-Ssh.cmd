@echo off
rem SPDX-License-Identifier: BSD-2-Clause-Patent
rem Copyright (c) 2026, Notime2d8
rem Right-click, Run as administrator. Sets up key-only SSH for testing;
rem see Enable-@BOARD@Ssh.ps1. "Enable-@BOARD@Ssh.cmd -Disable" turns it off.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Enable-@BOARD@Ssh.ps1" %*
echo.
pause
