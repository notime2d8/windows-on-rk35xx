@echo off
setlocal
rem SPDX-License-Identifier: BSD-2-Clause-Patent
rem Copyright (c) 2026, Notime2d8
rem Runs during Windows setup (unattend.xml, specialize): the test certificates
rem again (WinPE wrote them into the registry already), and only those drivers
rem that WinPE could not add. The others are bound and running by now and are
rem left alone: installing the SD or eMMC driver again would pull the disk
rem out from under Windows.
set "TOOLS=%SystemDrive%\NovaTools"
if not exist "%TOOLS%\Logs\" mkdir "%TOOLS%\Logs"
set "LOG=%TOOLS%\Logs\specialize.log"
echo %DATE% %TIME% specialize >> "%LOG%"
powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "%TOOLS%\Setup\Set-NovaClock.ps1" >> "%LOG%" 2>&1
for %%c in ("%TOOLS%\Certs\*.cer") do (
    certutil -f -addstore Root "%%~fc" >> "%LOG%" 2>&1
    certutil -f -addstore TrustedPublisher "%%~fc" >> "%LOG%" 2>&1
)
if exist "%TOOLS%\Setup\DriversMissing.txt" (
    for /f "usebackq delims=" %%p in ("%TOOLS%\Setup\DriversMissing.txt") do (
        echo %TIME% %%p >> "%LOG%"
        pnputil /add-driver "%TOOLS%\Drivers\Offline\%%p\*.inf" /subdirs /install >> "%LOG%" 2>&1
    )
)
echo %DATE% %TIME% done >> "%LOG%"
exit /b 0
