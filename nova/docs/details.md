# Indiedroid Nova: more

## Logs

Any PC can read the drive **NOVA** on the card. `NovaLogs` holds the setup logs
and crash dumps. In Windows, `C:\NovaTools\Get-NovaStatus.cmd` (as
administrator) adds a new report.

## More fixes

**Video decoder or NPU trouble.** Press Esc at the logo, then *Device Manager*,
*Rockchip Platform Configuration*, *ACPI / Device Tree*, and turn the **Video
decoder** or **NPU** off.

**10-bit (HDR) video is wrong or slow.** As administrator, then restart:

```
reg add "HKLM\SYSTEM\CurrentControlSet\Enum\ACPI\RKCP7410\0\Device Parameters" /v UmdVideo10Bit /t REG_DWORD /d 0 /f
```

**Graphics problems other PCs do not have.** Turn off separate GPU memory for
each program (`/d 1` turns it on again), then restart:

```
reg add HKLM\SYSTEM\CurrentControlSet\Services\maliwddm\Parameters /v Wddm2Shape /t REG_DWORD /d 0 /f
```

**Windows PE stops with a message.** Take a photo, wait a minute, switch off and
on. It goes on from there.

## microSD and eMMC together

The board starts from eMMC first. A loader from Linux or Android there ignores
the card: take the module out or erase it. With this image on both, the card's
firmware runs and asks which Windows to start; *Boot Settings*, *Default System*
changes the default.

Install one at a time, with the other one out.

## Install to an eMMC module

Untested. Either write the image to the module in a USB adapter, or from Windows
on the card: put the `.img` and `.sha256` on a USB stick and run
`C:\NovaTools\NovaInstallToEmmc.cmd` as administrator. It erases the module only
after you type `ERASE EMMC`. Then shut down and take the card out.

## Change only the firmware

Keeps Windows and the settings:

```bash
sudo dd if=RK3588_NOR_FLASH.img of=/dev/sdX bs=512 skip=64 seek=64 conv=notrunc,fsync
```

## What the image changes in Windows

- Removes ad and trial apps ([list](../image/setup/RemoveApps.txt)) and
  OneDrive; plain Start menu.
- Turns off suggestions, Widgets, Copilot, telemetry, indexing, printing.
  `Tune\NovaTune-Undo.cmd` undoes it. Defender stays on.
- No driver updates from Windows Update, no BitLocker, no sleep.
- Installs Visual C++ and DirectX June 2010 from Microsoft, for games.
