Indiedroid Nova Windows 11 TEST image: C:\NovaTools
===================================================

Right-click a .cmd file and choose "Run as administrator".

Get-NovaStatus.cmd     one text report (devices, drivers, temperatures, GPU,
                       errors) on the Desktop and in Logs\, then Copy-Logs
Copy-Logs.cmd          copies all logs to NovaLogs\windows on the drive NOVA,
                       which any PC can read
NovaGpuOff.cmd         GPU driver off (black screen); works in safe mode and
                       from the rescue entry too: NovaGpuOff.cmd W:
NovaGpuOn.cmd          GPU driver on again
NovaDebugOn.cmd        kernel debugger on the debug UART (1500000 baud)
NovaDebugOff.cmd       kernel debugger off
NovaBootDrivers.cmd    run it before you copy this Windows from microSD to
                       eMMC or back
NovaSoundOutput.ps1    makes HDMI the default sound output, as the first sign-in does;
                       with -Name Headphones the headphone jack
NovaInstallToEmmc.cmd  writes a Nova image file to the eMMC module, from a
                       Windows that runs from the microSD card. Erases the eMMC
Tune\NovaTune-Undo.cmd  puts back what the first sign-in turned off: suggestions,
                       Widgets, telemetry, search indexing, printing, location
                       and other background services. NovaTune.cmd turns them
                       off again. Windows Defender is not touched

Logs\        what happened: deploy.log, specialize.log, FirstSetup.log,
             FirstLogon.log, NovaStatus-*.txt
Drivers\     the driver packages; packages.json says where each comes from
Licenses\    the drivers' licences

This is a test image: test signing is on, and the account Nova is an
administrator without a password. To set one: Ctrl+Alt+Del, Change a password
(leave the old one empty).

The screen never turns off and the Nova never sleeps. To change that, delete
these two registry keys and restart:
  HKLM\SOFTWARE\Policies\Microsoft\Power\PowerSettings\3c0bc021-c8a8-4e07-a973-6b14cbcb2b7e
  HKLM\SOFTWARE\Policies\Microsoft\Power\PowerSettings\29f6c1db-86da-48c5-9fdb-f2b67b1f44da

Leaving a driver out of the first sign-in: before it, make a text file
nova-skip.txt on the drive NOVA with one package name per line, for example
rtkh5bt; "gpu" is the GPU driver, "all" is everything.
