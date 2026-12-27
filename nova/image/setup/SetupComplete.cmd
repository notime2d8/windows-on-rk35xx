@echo off
rem SPDX-License-Identifier: BSD-2-Clause-Patent
rem Copyright (c) 2026, Notime2d8
rem Windows runs this once as SYSTEM at the end of setup, before the first
rem sign-in ("Just a moment" for a few minutes). See Nova-FirstSetup.ps1.
set "S=%SystemDrive%\NovaTools\Setup"
if not exist "%S%\Nova-FirstSetup.ps1" exit /b 0
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "%S%\Nova-FirstSetup.ps1" >> "%SystemDrive%\NovaTools\Logs\SetupComplete.log" 2>&1
exit /b 0
