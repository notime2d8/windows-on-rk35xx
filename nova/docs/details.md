# Indiedroid Nova: more

## Logs

Any PC can read the drive **NOVA** on the card. `NovaLogs` holds the setup logs
and crash dumps. In Windows, `C:\NovaTools\Get-NovaStatus.cmd` (as
administrator) adds a new report.

## More fixes

**Video decoder, video encoder or NPU trouble.** Press Esc at the logo, then *Device Manager*,
*Rockchip Platform Configuration*, *ACPI / Device Tree*, and turn the **Video
decoder**, **Video encoder** or **NPU** off.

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

The board runs the loader on the eMMC first, which then looks at the card.
Rockchip's loaders 1.13 and 1.14, in many Android images, cannot read the card's
firmware and start the eMMC: take the module out or erase it. This image's own
loader (its sectors 64 to 671, at the same place on the module) starts the card.
With this image on both, the card's firmware runs and asks which Windows to
start; *Boot Settings*, *Default System* changes the default.

Install one at a time, with the other one out.

## Install to an eMMC module

From Windows on the card: copy the `.img` or `.img.gz` (and its `.sha256`) to the
card or a USB drive, open RK3588 Control, *eMMC backup*, and choose *Install*.
**This erases the module.** Make a backup there first if you want its system back:
*Remove* restores it. Then shut down, take the card out and switch on.

Or write the image to the module in a USB adapter.

## Direct3D 12

Programs, Store apps and Windows use our own driver. If one makes trouble, switch
it off in RK3588 Control, *Direct3D 12 for all programs*. For a single game there is
also *Direct3D 12 games*, which puts vkd3d-proton beside it.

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
- Windows only updates when you ask: Settings > Windows Update > Check for
  updates. Do that now and then, for the security fixes. Drivers never come
  from there.
- No BitLocker, no sleep.
- Installs Visual C++ and DirectX June 2010 from Microsoft, for games.
