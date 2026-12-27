# Windows 11 on the Anbernic RG Vita Pro

![VitaControl, the settings panel](docs/vitacontrol.png)

## What you need

- A microSD card of 32 GB or more. Windows runs from it, so take a fast one
  (A1 or A2).
- A Windows 11 **23H2** ARM64 `.iso` or `.esd`
  ([where to get it](iso/README.md)). Later versions do not start.
- A Debian or Ubuntu PC, [set up like this](../README.md#build).

## Build

```bash
cp ~/Downloads/<your 23H2 ARM64 file> vita/iso/
./build.sh vita
```

About 10 minutes and 800 MB of downloads. Using the image accepts Microsoft's
licence terms for the Visual C++ and DirectX runtimes.

| Option | |
| --- | --- |
| `--edition "Windows 11 Pro"` | another edition (default Home) |
| `--size 58G` | a bigger C: for a 64 GB card (default 28G) |
| `--no-apps` | no emulators or Moonlight |
| `--from-source` | build the firmware too |
| `--ssh-key FILE` | SSH server on, for this key |
| `--wifi-profile FILE` | join your Wi-Fi. The image then holds the password: do not share it |

`./build.sh vita --help` lists them all.

## Install

1. Find the card with `lsblk -d -o NAME,SIZE,MODEL,TRAN` and write the image to
   it (`sdX`, no number), or use balenaEtcher:
   ```bash
   sudo dd if=out/vita/VitaPro-<...>.img of=/dev/sdX bs=4M conv=fsync status=progress
   ```
2. Put the card in the **first** slot, leave the second empty, switch on.
3. Wait about 4 minutes for Windows PE and 20 for Windows setup. Answer its
   questions on the touchscreen.
4. A few minutes after the first sign-in the graphics driver installs. The
   screen goes black for a moment.

HOME opens VitaControl. Bluetooth is off until you switch it on.

Windows Defender does not scan the game folders (`D:\Roms`, `D:\SteamLibrary`)
and the emulators, because that slows games down. You can change that in
Windows Security.

## Apps

PPSSPP, Dolphin, DuckStation, ARMSX2 (PS2), DSperate (DS), Azahar (3DS) and
Moonlight, set up for the Vita. No games or BIOS files. Most are unofficial
builds: do not ask their projects for help with them.

Source: [ppsspp](https://github.com/notime2d8/ppsspp),
[dolphin](https://github.com/notime2d8/dolphin),
[azahar](https://github.com/notime2d8/azahar),
[ARMSX2](https://github.com/notime2d8/ARMSX2),
[DSperate](https://github.com/notime2d8/DSperate),
[moonlight-qt](https://github.com/notime2d8/moonlight-qt). DuckStation is its
own download, unchanged.

AV1 videos need Microsoft's free AV1 Video Extension from the Store.
