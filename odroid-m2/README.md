# Windows 11 on the ODROID-M2

**Never started on a board yet.** It is the Indiedroid Nova's image with this
board's firmware, Ethernet and headphone drivers. [Its page](../nova/README.md)
says what you need, how to write the card and what the first start does.

```bash
cp ~/Downloads/<your 26H2 ARM64 file> nova/iso/
./build.sh odroid-m2
```

- Set the small switch beside the 14-pin header to Micro SD to start from the card.
- The account is `Odroid`, without a password: set one.
- Sound: HDMI, a USB-C monitor, and the headphone and microphone pins of the
  14-pin header, which are always listed: Windows cannot tell whether
  something is connected.
- Pin Control shows and switches the 40-pin header. Its pins are 3.3 V, the
  analog inputs (37, 40) 1.8 V at most.

  ![Pin Control](docs/pin-control.png)

- Fan: starts at 140 F (60 C) and speeds up in steps; RK3588 Control changes that.
- Power button: a press does what Windows' power settings say (shut down, unless
  changed). Holding it for several seconds cuts the power.
- The boot menu goes away after you first restart or shut down from Start.
- The debug serial port runs at 1500000 baud.
- The tools and their folder keep the Nova's names (`C:\NovaTools`).
