# Windows 11 for the RG Vita Pro, Indiedroid Nova and ODROID-M2

Builds a microSD card image that installs Windows 11 ARM64 by itself, drivers
included. You bring your own Windows file.

| | [Anbernic RG Vita Pro](vita/README.md) | [Indiedroid Nova](nova/README.md) |
| --- | --- | --- |
| Chip | RK3576, Mali-G52 | RK3588S, Mali-G610 |
| Windows 11 ARM64 | **23H2** only | **26H2** |
| You also need | nothing | HDMI monitor, USB keyboard and mouse |
| Extras | emulators, Moonlight, VitaControl | RK3588 Control, Pin Control |

The [Hardkernel ODROID-M2](odroid-m2/README.md) (RK3588S) uses the Nova's image
with its own firmware and drivers. **It has not been started on a board yet.**

![Windows 11 on the RG Vita Pro](vita/docs/vita-desktop.png)
![Task Manager on the Indiedroid Nova](nova/docs/task-manager-gpu.png)

> Test quality. The drivers are test-signed, so Windows runs in test mode with
> Secure Boot off. Writing the image erases the whole card.

## Build

On a PC with Ubuntu 24.04 or Debian 12 (or newer) and 65 GB free:

```bash
sudo apt install git python3 curl xz-utils p7zip-full wimtools mtools fdisk gdisk ntfs-3g dosfstools
git clone https://github.com/notime2d8/windows-on-rk35xx
cd windows-on-rk35xx
```

Put your Windows file in [vita/iso](vita/iso/README.md) or
[nova/iso](nova/iso/README.md) (also for the ODROID-M2), then build for your board:

```bash
./build.sh vita
```

```bash
./build.sh nova
```

```bash
./build.sh odroid-m2
```

Only that board's files are downloaded. The image is in `out/<board>`. Your board's page says how to write the card and start it.

## What works

| | RG Vita Pro | Indiedroid Nova |
| --- | --- | --- |
| Screens | built-in, HDMI, USB-C | HDMI, USB-C |
| Direct3D | 8 to 11 | 8 to 12 (12 not in 32-bit programs; no game tried) |
| OpenGL | 3.3 | 4.6, in 32-bit programs 3.3 |
| Vulkan, OpenCL | 1.4, yes | 1.4, yes |
| Hardware video | H.264, HEVC, VP9, AV1* | the same, and encoding |
| Sound | speakers, headphones | HDMI, USB-C, headset |
| Network | Wi-Fi | Ethernet, Wi-Fi |
| Controls | gamepad, touch, motion | 40-pin header |
| NPU | - | yes |
| Processor | 1.8 GHz | about 2.1 GHz big, 1.7 GHz small cores |
| GPU | 700 MHz, up to 900 | 900 MHz, up to 1000 |
| eMMC in the control panel | backup | backup, restore, Windows install |
| Untested | | WPA3, Bluetooth pairing, sleep |

*AV1 needs Microsoft's free extension.

32-bit and x64 programs run emulated, but our graphics drivers run as native ARM
code inside them.

## Source

The ODROID-M2's is the Nova's.

| | RG Vita Pro | Indiedroid Nova |
| --- | --- | --- |
| Firmware | [edk2-rk3576](https://github.com/notime2d8/edk2-rk3576) | [edk2-rk3588](https://github.com/notime2d8/edk2-rk3588) |
| Drivers, control panels | [woa-rockchip](https://github.com/notime2d8/woa-rockchip) | the same |
| Graphics, Mesa, DXVK | [wddm-mali](https://github.com/notime2d8/wddm-mali) | the same |
| Direct3D 12 | - | [driver](https://github.com/notime2d8/vkd3d-proton/tree/malid3d12), [for single games](https://github.com/notime2d8/vkd3d-proton) |
| Wi-Fi | [rtw89-win `rg-vita-pro`](https://github.com/notime2d8/rtw89-win/tree/rg-vita-pro) | [rtw89-win `indiedroid-nova`](https://github.com/notime2d8/rtw89-win/tree/indiedroid-nova) |
| NPU | [woa-rockchip-npu](https://github.com/gahingwoo/woa-rockchip-npu) `7c5aca4` | the same |

Each release is a tag of the same name in every project. To get one board's
source with Android's `repo` (or `-g nova`):

```bash
repo init -u https://github.com/notime2d8/windows-on-rk35xx -g vita
repo sync -c
```

`./build.sh <board> --from-source` builds the firmware itself.

## Thanks and licences

Built on the work of [gahingwoo](https://github.com/gahingwoo),
[worproject](https://github.com/worproject/Rockchip-Windows-Drivers),
[tobetter](https://github.com/tobetter/edk2-rk3588) (ODROID-M2),
[edk2-porting](https://github.com/edk2-porting/edk2-rk3588), CoolStar,
[Meari-Prototype](https://github.com/Meari-Prototype/rtw89-win), Mesa and Linux.

The scripts are BSD-2-Clause-Patent ([LICENSE](LICENSE)); `common/tune` and
`vita/image/VitaTools/Tune` are adapted from windows-switch and GPL-2.0. Everything downloaded keeps its own
licence ([list](common/licenses/README.md)).
