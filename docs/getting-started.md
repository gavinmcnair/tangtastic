# Getting started

From parts on the desk to a menu of games. Allow an evening.

## What you need

| Part | Notes |
|---|---|
| Sipeed Tang Nano 20K | the FPGA board |
| Raspberry Pi Pico 2 W | runs the system software |
| microSD card | in the Tang's slot; FAT32 or exFAT |
| USB-A socket (or breakout) | wired to the Pico's GPIO pins GP2 and GP3: this is the USB host the Tang plugs into (see below) |
| USB hub | **required** if anything else is connected: joysticks, keyboards, memory cards and so on |
| Five wires (and a ground wire if you like) | the five signals between Pico and Tang, plus the USB wiring to the socket |
| HDMI screen, USB keyboard and/or gamepad | Bluetooth pads and keyboards also pair from the menu. Tested over Bluetooth: 8BitDo SF30, Stadia controller, Xbox 360 controller |
| A computer on the same network | to serve the files; any computer that stays on |

## 1. Wire it

Signals between the Pico and the Tang. The Pico numbers are the GPIO names and,
in brackets, the physical pin; the Tang numbers are the ones printed on its
header.

| Signal | Pico 2 W | Tang Nano 20K |
|---|---|---|
| Data, Tang to Pico | GP16 (21) | 42 |
| Chip select | GP17 (22) | 56 |
| Clock | GP18 (24) | 54 |
| Data, Pico to Tang | GP19 (25) | 41 |
| Interrupt, Tang to Pico | GP22 (29) | 51 |
| Ground (probably not needed, see below) | any GND | any GND |

These pins are the same as in MiSTle's wiring diagram for the Tang Nano 20K,
[pico_tn20k.png](https://github.com/MiSTle-Dev/FPGA-Companion/blob/main/src/rp2040/pico_tn20k.png)
(MISO is the Tang-to-Pico data line, MOSI the Pico-to-Tang one, CSN the chip
select, SCK the clock, IRQ the interrupt). **That diagram also shows a +5V wire
between the two boards. Do not connect it**: the Tang is powered through its USB
cable from the Pico's USB host (below), and a second live feed would join two
supplies. Connect only the five signals, and ground if you want it.

**Ground:** the USB cable from the Pico already joins the two boards' grounds, so
the separate ground wire is probably not needed. It has not been tried without it
here. MiSTle's diagram includes it, it does no harm (the two grounds are already
the same), and it gives the fast SPI signals a short return path, so leave it in
unless you have tested without.

**The USB for the Tang comes off the Pico's GPIO pins, not off its micro-USB port.** The Pico
makes a USB host on pins GP2 (D+) and GP3 (D-), next to a GND pin, so the socket's GND, D+ and D- are
physical pins 3, 4 and 5 and its 5 V is pin 40. Wire a USB-A socket (or breakout) to them, as the small
USB-A breakout at the top right of MiSTle's diagram is (GND, D+, D-, VBUS); the
Tang (or a hub) plugs into that socket:

| USB | Pico 2 W |
|---|---|
| GND | GND (3) |
| D+ | GP2 (4) |
| D- | GP3 (5) |
| 5 V (VBUS) | VBUS (40) |

**The Tang's USB-C port plugs into this USB host on the Pico's GPIO pins, and it
powers the Tang.** The Pico loads each core into the Tang over it, as USB
programming. **No JTAG wires are needed**, and none should be connected. The
Pico has one such USB host, so **a USB hub is required if you connect
anything else** (joysticks, keyboards, memory cards and so on): the Tang and every
peripheral plug into the hub, and the hub plugs into the Pico. Use a hub that can
power everything on it. The Tang must stay on the Pico's side, not on your
computer, or no core can be loaded.

The Pico's own micro-USB port is not used for the Tang: it is for installing the system
software, and it is what powers the Pico. The socket's 5 V comes from the Pico's VBUS pin (pin 40),
which carries the 5 V that arrives on that micro-USB port, so the Tang and everything on the hub
are powered through the Pico: use a supply and a hub that can carry them all. The Pico, the Tang and
the hub share a ground through the USB cables, and two supplies must not be joined on the same 5 V
line (this is why MiSTle's separate +5V wire to the Tang is not fitted).

The pin numbers come from `system/firmware/src/rp2040/mcu_hw.c` and
`cores/loader/loader.cst`. Every core here uses the same Tang pins.

## 2. Get the source

    git clone https://github.com/gavinmcnair/tangtastic
    cd tangtastic
    git submodule update --init --depth 1

## 3. Build and install the system software

You need the Arm GNU toolchain (`arm-none-eabi`), CMake and Python 3.

    system/setup-sdk.sh
    PICO_TOOLCHAIN_PATH=/path/to/arm-gnu-toolchain system/build.sh

Hold the Pico's BOOTSEL button while plugging it into your computer, then copy
`system/out/system.uf2` onto the drive that appears.

A ready-built copy is also in `release/system.uf2`.

No Wi-Fi name, password or server address is built in. See
[building](building.md#options-of-the-system-software) for the options.

## 4. Put the menu into the Tang's flash

The Pico reads the SD card through the core that is running in the Tang, so the
menu must be what the Tang starts with. Do this once, with the Tang plugged into
your **computer**:

    tar xzf release/tang-cores.tar.gz
    openFPGALoader -b tangnano20k -f tang-cores/loader.fs

(Gowin's Programmer does the same job. Step by step, with a try-first option and
problems: [flashing the Tang](flashing-the-tang.md).) This replaces whatever the board held in
its flash. Then plug the Tang back into the Pico's USB host (the socket on GP2/GP3).

## 5. Set up a server

Follow [server](server.md). For a first try on your home network:

    python3 server/make_folder.py          # fills sdcard/ with the cores
    python3 server/core_server.py 18090    # serves it (needs Caddy)

## 6. First start

Put the card in the Tang and power everything. The menu appears. In its
settings:

1. **Wi-Fi**: choose your network and type the password with the on-screen
   keyboard or a real one.
2. **Network**: the server's address, and the user name and password if your
   server asks for them. "Test" says whether it answers.

Both can also be written on the card beforehand, from your computer:

`config.ini`

    [wifi]
    ssid=YourNetwork
    pass=YourWiFiPassword

`server.ini`

    url=https://games.example.com/
    user=yourname
    pass=yourpassword

Without any setting the box asks `http://tang.local:18090/`, so a computer named
`tang` running `server/core_server.py` needs no address typed.

The passwords on the card are readable by anyone who has the card. Every file the
box reads (fixed network address, time server, a pad button for the menu, a
machine's default disks and its menu hotkey) is listed in
[settings files](config-files.md).

## Using it

| Key | Does |
|---|---|
| Arrows, Enter | choose and start (pad: A) |
| F12 | the running core's own menu and settings |
| F11 | the system menu: back to the menu, restart, troubleshooting |
| Shift+F11 | straight to troubleshooting |

A game is downloaded once and kept on the card.

## If something is wrong

| You see | Try |
|---|---|
| No picture at power on | step 4 again; check the HDMI cable |
| Menu, but nothing from the card | the five signal wires (and the ground wire, if you fitted one); the card's format |
| "Server not reachable" | the address on the Network page; that the server is running; that both are on the same network |
| 401 | user name or password |
| HTTPS fails on a home server | `server_ca.pem` on the card ([server](server.md)) |
| A core will not load | that the Tang's USB-C is plugged into the Pico's USB host (the socket on GP2/GP3), not into a computer |
