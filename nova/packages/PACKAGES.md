# Drivers in the Nova image

Hashes and install order: `packages.json`. Our changes to other projects' drivers:
[woa-rockchip/tools/nova-drivers](https://github.com/notime2d8/woa-rockchip/tree/vita-nova/tools/nova-drivers).

| Name | Stage | Device | Version | Origin |
|---|---|---|---|---|
| dwcmshc | Offline, boot | `ACPI\RKCPFE2C` microSD | 1.0.0.9 | our build of woa-rockchip |
| dwcsdhc | Offline, boot | `ACPI\RKCP0D40` eMMC | 23.0.0.7 | our build of woa-rockchip |
| rk3xgpio | Offline, boot | `ACPI\RKCP3002` GPIO | 1.0.0.3 | our build of woa-rockchip |
| rk3xi2c | Offline | `ACPI\RKCP3001` I2C | 1.0.0.22 | our build of woa-rockchip |
| pl330dma | Offline | `ACPI\ARMH0330` DMA | 1.1.0.3 | our build of woa-rockchip |
| rkcp0d20-ehci | Offline | `ACPI\RKCP0D20` USB 2.0 | 1.0.166.0 | woa-rockchip, INF for inbox usbehci |
| rkohci | Offline | `ACPI\RKCP0D21` USB 1.1 | 23.0.0.3 | our build of woa-rockchip |
| if_re | Offline | `PCI\VEN_10EC&DEV_8168` Ethernet | 1.0.0.5 | our build: coolstar if_re-win 2d2a45d + `patches/if_re-0001` to `0005` |
| rk3xi2sbus | Offline | `ACPI\RKCP3003` I2S | 1.0.0.18 | our build of woa-rockchip: I2S and SPDIF, an ID for each output |
| es8323 | Offline | `ACPI\ESSX8388` codec | 1.0.0.3 | our build of worproject + `patches/es8323-0001..0003`: headset microphone |
| csaudiork3x | Offline | `CSAUDIO\RK&CLTR` audio | 1.0.1.12 | our build of woa-rockchip: "HDMI", "USB-C monitor", headset |
| rk3xsaradc | Offline | `ACPI\RKCP0ADC` Recovery key | 1.0.0.15 | our build of woa-rockchip |
| rk3xuart, rk3xspi, rk3xpwm | Offline | `ACPI\RKCP3006`, `3007`, `3008`: the 40-pin header | 0.1.0.3, 1.0.0.17, 0.1.0.1 | our builds; only with the firmware's header options on; SPI not tried with a wire |
| dwmshcsdio | Desktop | `ACPI\RKCPFE2D` SDIO host | 0.1.0.10 | our build of woa-rockchip, from dwcmshc's source |
| rtw88win | Desktop | `SD\VID_024C&PID_C821` Wi-Fi | 0.3.1.16 | our port: Linux mainline rtw88 (19a5241d15ae) on rtw89-win |
| rtkh5bt | Desktop | `ACPI\RKCP8821` Bluetooth | 0.1.0.3 | our driver |
| novanull | Desktop | `ACPI\VEN_PRP&DEV_0001`, `HISI0031`, `AMZN0001`: names only | 1.0.0.0 | INF from woa-rockchip's rk3576-null; not run on the board |
| novausbcpd | Desktop | `ACPI\RKCP302D` USB-C | 1.0.0.8 | our driver; starts at Level 2, everything on |
| rkclock | Desktop | `ACPI\RKCP0C10` GPU and NPU speed | 1.0.0.13 | our driver; comes with the RK3588 Control and Pin Control apps |
| rk806pwrkey | Desktop | `ACPI\RKCP806C` power button | 1.0.0.17 | our build of woa-rockchip |
| maliwddm | Desktop | `ACPI\RKCP7410` GPU, display | 21.55.0.95 | our build of wddm-mali; Direct3D 9 to 12, OpenGL, Vulkan, OpenCL. malid3d12_*.dll: vkd3d-proton, LGPL-2.1 (licenses/), our branch malid3d12 |
| vdpu383 | Desktop | `ACPI\RKCP0381`, `RKCP0981` video | 23.0.0.5 | our build of woa-rockchip |
| rkvenc | Desktop | `ACPI\RKCP0580` video encoder | 0.1.0.1 | our build of woa-rockchip; `VideoEncoder` registers it with Windows |
| rknpumcdm | Desktop | `ACPI\RKCP3588` NPU | 8.11.24.246 | our build of woa-rockchip-npu |

The ODROID-M2 takes these too, without the Ethernet, headset, key, Wi-Fi and
Bluetooth ones, and adds `dwc_eqos` 1.0.0.1 (Ethernet) and `es8316` 1.0.0.1
(headphone pins).

To install by hand: trust the certificate in `Certs`, turn on test
signing, follow the order of `packages.json`, and copy `mali_csffw.bin` to
`C:\Windows\System32\drivers` before maliwddm.
