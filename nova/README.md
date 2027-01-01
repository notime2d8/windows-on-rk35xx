# Windows 11 on the Indiedroid Nova

![RK3588 Control](docs/rk3588-control.png)

**Set a password after the first start** (Ctrl+Alt+Del, *Change a password*,
leave the old one empty): the account `Nova` is an administrator without one.

## What you need

- A microSD card of 32 GB or more. **Take the eMMC module out**: the board tries
  it first ([both together](docs/details.md#microsd-and-emmc-together)).
- An HDMI monitor, a USB keyboard and a mouse.
- A Windows 11 **26H2** ARM64 file: the ISO from
  [Microsoft](https://www.microsoft.com/software-download/windows11arm64), or
  the tested `.esd` of **26300.9457** from the
  [Windows on Arm Downloader](https://arkt-7.github.io/woawin/).
- A Debian or Ubuntu PC, [set up like this](../README.md#build).

## Build

```bash
cp ~/Downloads/<your 26H2 ARM64 file> nova/iso/
./build.sh nova
```

About 5 minutes and 700 MB of downloads.

| Option | |
| --- | --- |
| `--edition NAME` | another edition (default Home) |
| `--timezone NAME` | Windows time zone name |
| `--from-source` | build the firmware too |
| `--ssh-key FILE` | SSH server on, for this key |
| `--wifi-profile FILE` | join your Wi-Fi. The image then holds the password: do not share it |

`./build.sh nova --help` lists them all.

`--from-source` also needs:

```bash
sudo apt install build-essential gcc-aarch64-linux-gnu acpica-tools python3-pyelftools uuid-dev python-is-python3 device-tree-compiler
```

## Write the card

Find it with `lsblk -d -o NAME,SIZE,MODEL,TRAN`. `sdX` is the whole card:

```bash
sudo dd if=out/nova/Nova-<...>.img of=/dev/sdX bs=4M conv=fsync status=progress
sudo sgdisk -e -G /dev/sdX
```

## First start

It installs by itself, about 30 minutes with a few restarts. The screen can
blink when the graphics driver installs. If a sign-in screen appears, press
Enter.

## Good to know

- **RK3588 Control** (desktop): speeds, temperatures, graphics options, and
  backup, restore and [Windows on the eMMC](docs/details.md#install-to-an-emmc-module).
- **Pin Control** (desktop): the 40-pin header. Some pins are 1.8 V, others
  3.3 V: check the colour first.

  ![Pin Control](docs/pin-control.png)

- Sleep is off. A press of the power button shuts down. After power off the red
  light stays on; the power or Recovery button starts the board again.
- The boot menu goes away after you first restart or shut down from Start.
  `bcdedit /timeout 5` as administrator brings it back.

## If something goes wrong

| Problem | Try |
| --- | --- |
| Black screen after the graphics driver | Wait 2 minutes, switch off and on. In the boot menu pick **Windows 11 safe mode**, run `C:\NovaTools\NovaGpuOff.cmd` as administrator, restart |
| Windows does not start | Pick **Nova rescue** in the boot menu. It saves the logs |
| A driver makes trouble at the first start | On a PC, before the first sign-in, put `nova-skip.txt` on the NOVA drive with one driver name per line (`gpu`, `vdpu383`, `rknpumcdm`, `rtkh5bt`) |
| Windows PE stops with a message | Take a photo, switch off and on: it goes on from there. Try the USB 3 port for the keyboard |
| Another system starts | Take the eMMC module out |

For a bug report, run `C:\NovaTools\Get-NovaStatus.cmd` as administrator. Read
the files before you post them.

More: [docs/details.md](docs/details.md). Where each driver comes from:
[packages/PACKAGES.md](packages/PACKAGES.md).
