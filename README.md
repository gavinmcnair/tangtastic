# Tangtastic

**Thirty-two classic computers, consoles and arcade machines on one small box, chosen from a menu on your TV.**

Plug in a **Sipeed Tang Nano 20K** (an FPGA board) and a **Raspberry Pi Pico 2 W**, set Wi-Fi once, and the
menu lists every system and game on a web server you run. Pick one: the box downloads the game and
that machine's hardware design, loads it into the FPGA and starts it. Games are kept on the SD card
after the first download, so the second start is quick.

The wiring is small: five signal wires between the two boards, using the pins of
[MiSTle's diagram](https://github.com/MiSTle-Dev/FPGA-Companion/blob/main/src/rp2040/pico_tn20k.png)
but **without its +5V wire**, and the Tang's USB-C plugged into the Pico's USB host, which powers the
Tang and loads each machine into it. That USB host is made from two of the Pico's GPIO pins
(GP2 and GP3, to a USB-A socket or breakout, as at the top right of MiSTle's diagram), **not** the
Pico's own micro-USB port. **No JTAG wires are needed**, and a separate ground wire is probably
unnecessary because the USB cable shares ground. Anything else you plug in (joysticks, keyboards, memory
cards) needs a USB hub between the Pico and the Tang.

![The menu, listing the systems](docs/images/menu-systems.png)

Left alone, the menu shows one of its demos:

![The kaleidoscope demo](docs/images/menu-demo.png)

These two pictures are drawn on a computer from the menu's own program, with a server folder holding
one placeholder file per system and no games.

## One protocol for every machine

**Every system here speaks the MiSTle FPGA Companion protocol**, so every one works with the menu in the
same way. The Pico is the companion: over one SPI link it gives each machine its keyboard and gamepads,
mounts the disk, tape and cartridge images from the card, draws the F12 settings overlay on top of the
picture, and takes the machine's settings back. The machines you download from other projects
(Amiga, Atari ST, C64 and the rest) are MiSTle's own Companion cores; the others were ported or written to
the same protocol. That is why one menu, one set of controls and one folder layout cover all 32.

I have tested every one of the 32 on real hardware, and they all work (all three Data East games; Space Invaders with Part II).

It also means a new machine only has to speak the same protocol to join: see
[adding your own core](docs/building.md#adding-your-own-core).

## What it does

- **Everything comes from your server**: the menu, the machines and the games are plain files in a folder.
  Add a file and it appears in the menu. Home network without a password, or HTTPS with one.
- **Set up on screen**: Wi-Fi, server address and login, with an on-screen keyboard or a real one.
- **Controllers**: USB and Bluetooth gamepads and keyboards. Pairing is done in the menu. I have tested wireless controllers over Bluetooth: the 8BitDo SF30, the
  Stadia controller and the Xbox 360 controller. Holding
  Select on a gamepad for 5 seconds returns to the menu.
- **Two menus while playing**: F12 is the running machine's own settings (screen, disks, sound options
  vary by machine); F11 is the system menu (back to the menu, restart, troubleshooting).
- **Saves**: battery saves for NES, Game Boy, Master System, Game Gear and Mega Drive are written to the card.
- **Disks and tapes**: disk images, tapes, cartridges and ROMs are chosen from the menu; two-disk
  games insert both disks; folders become categories.
- **System ROMs in flash**: machines that need a ROM (Kickstart, TOS, the Mac ROM and so on) have it
  written to the board's flash once, after the menu asks you.
- **System ROMs flashed for you**: put the ROM files a system needs in its `flash_layout/` folder on your server and the box writes them into the Tang's flash itself, after asking you to confirm. No flashing tool is needed for them.
- **Optional enhanced audio** on the machines that support it: the BBC Micro and ZX Spectrum have a Sound
  setting (Original, Clean, Wide, Hollow, Echo, Bass), and the Master System, Game Gear and Mega Drive can
  switch their FM sound (and, on the Mega Drive, PSG sound) on or off. All are in the machine's F12 menu.
- **Menu extras**: optional music from your own files and idle visualisations.
- **Open**: the system software, the menu and most machines are built from source in this repository,
  with the exact upstream commits pinned.

It builds on the [MiSTle](https://github.com/MiSTle-Dev) projects: their FPGA Companion software, their
SD card modules and several of their cores. The software here is changed to suit this menu, so it is not
interchangeable with theirs.

## Start here

1. [Getting started](docs/getting-started.md): parts, wiring, first start
2. [Flashing the menu into the Tang](docs/flashing-the-tang.md): once, with openFPGALoader
3. [Setting up a server](docs/server.md)
4. [Your own games, software and ROMs](docs/your-files.md) (or the ready-made [server starter](docs/server.md#quick-start-the-server-starter)), including where each system ROM goes in the flash
5. [Settings files](docs/config-files.md): `config.ini`, `server.ini`, per-machine `.ini` and the menu hotkey
6. [Building](docs/building.md)
   and [where each core started, and what it adds over the original](docs/origins.md)
7. [Licences](docs/licences.md)

**Ready-made downloads** are on the [releases page](https://github.com/gavinmcnair/tangtastic/releases): the Pico system software (`.uf2`), the Tang menu (`.fs`) and a server starter folder with empty placeholder ROMs.

**No games and no system ROMs are included.** You bring your own.

**Using an AI agent?** Point it at [AGENTS.md](AGENTS.md) and tell it where your ROMs and games are.

## The 32 systems

All 32 speak the Companion protocol described above. "Ready-made" cores are in `release/`. "Upstream release" cores are downloaded from their own project
and checked by `server/make_folder.py --upstream`. "Build it" cores need Gowin's free EDA and
your own ROMs, because their licence or built-in ROMs do not allow a ready-made file.
**No games and no system ROMs are included.** Files go in each system's `disk/` folder
([your files](docs/your-files.md)). "On the board" is real hardware, not simulation. "Optional enhanced audio" is set in the
machine's F12 menu. The BBC Micro and ZX Spectrum start on Original, so their sound is unchanged until you
choose another; the FM sound of the Sega machines starts on.

| System | Files it takes | A ROM you supply | Core | On the board | Optional enhanced audio |
|---|---|---|---|---|---|
| [Amiga 500](cores/amiga500/README.md) | `.adf` | Kickstart 1.3 | upstream release | works |  |
| [Amstrad CPC](cores/cpc/README.md) | `.dsk` `.cdt` `.tzx` | built from upstream files | build it | works |  |
| Apple 1 | typed-in text files (`.txt` `.bas` `.hex`) |  | not published yet (see below) | works |  |
| [Apple II](cores/apple2/README.md) | `.nib` |  | upstream release | works |  |
| [Arcade (Galaxian, Frogger)](cores/arcade/README.md) | `.arc` made from your MAME sets |  | build it | works |  |
| [Atari 2600](cores/a2600/README.md) | `.bin` `.a26` |  | upstream release | works |  |
| [Atari ST](cores/atarist/README.md) | `.st` | TOS 1.04 | upstream release | works |  |
| [BBC Micro](cores/bbc/README.md) | `.ssd` `.dsd` | built from upstream files | build it | works | Clean, Wide, Hollow, Echo, Bass |
| [Commodore 16](cores/c16/README.md) | `.d64` `.crt` `.bin` `.prg` `.tap` |  | upstream release | works |  |
| [Commodore 64](cores/c64/README.md) | `.d64` `.crt` `.prg` `.tap` | 1541 drive ROM | upstream release | works |  |
| [Data East (Karnov, Chelnov, Wonder Planet)](cores/nanodeco/README.md) | `.deco` made from your MAME sets | game sets with their microcontroller file | build it | works (Wonder Planet is shown sideways) |  |
| [Donkey Kong](cores/arcade/README.md) | `.arc` made from your MAME set |  | build it | works |  |
| Galaga | `.arc` made from your MAME set (and its `54xx` sound chip file) |  | private use only (see below) | works |  |
| [Game Boy / Color](cores/gb/README.md) | `.gb` `.gbc` |  | **ready-made** | works |  |
| [Game Gear](cores/sms/README.md) | `.gg` |  | build it (same core as Master System) | works | FM sound on/off |
| [Mac (Plus)](cores/mac/README.md) | `.vhd`, floppy images | Mac Plus ROM | upstream release | works |  |
| [Master System](cores/sms/README.md) | `.sms` |  | build it | works | FM sound on/off |
| [Mega Drive / Genesis](cores/genesis/README.md) | `.md` `.bin` |  | **ready-made** | works | FM and PSG sound on/off |
| [MSX2+](cores/msx/README.md) | `.rom` `.mx2` `.dsk` | Nextor disk ROM | build it | works |  |
| [NES](cores/nes/README.md) | `.nes` |  | **ready-made** | works |  |
| [Pac-Man](cores/pacman/README.md) | `.arc` made from your MAME set | | build it | works |  |
| [PC 286](cores/pc286/README.md) | `.hdd` `.vhd` `.img` |  | **ready-made** | works |  |
| [PC Engine / TurboGrafx-16](cores/pce/README.md) | `.pce` |  | build it | works |  |
| [Sinclair QL](cores/ql/README.md) | `.ql` `.rom` |  | **ready-made** | works |  |
| [SNES](cores/snes/README.md) | `.sfc` `.smc` |  | upstream release | works |  |
| Space Invaders and Part II | `.arc` made from your MAME sets |  | private use only (see below) | works |  |
| [Uzebox](cores/uzebox/README.md) | `.uze` |  | **ready-made** | works |  |
| [Vectrex](cores/vectrex/README.md) | `.bin` `.vec` `.rom` cartridges | Vectrex system ROM (8 KB) | build it | works |  |
| [VIC-20](cores/vic20/README.md) | `.d64` `.crt` `.prg` `.tap` |  | upstream release | works |  |
| [ZX Spectrum](cores/spectrum/README.md) | `.tap` |  | upstream release, or build it (fast tape loading) | works | Clean, Wide, Hollow, Echo, Bass |
| [ZX81 / ZX80](cores/zx81/README.md) | `.p` |  | build it | works |  |
| Zig Zag | `.arc` made from your MAME set |  | private use only (see below) | works |  |

The four rows without a link are working on my own box but are **not in this repository**:
Galaga, Space Invaders (with Part II) and Zig Zag are ports whose sources carry
educational-use-only or no licence terms, so they are for private use and cannot be passed on;
the Apple 1 core is Apache-2.0 apart from the Woz Monitor and Integer BASIC images, whose licence I have
not been able to settle, so I have not published it yet.

Also in the repository, source only and not yet tried on hardware:
[PDP-11](cores/pdp11/README.md).
The menu itself is [cores/loader](cores/loader/README.md).

## Quick version

For someone who has built a MiSTle machine before:

    git submodule update --init --depth 1
    system/setup-sdk.sh && system/build.sh          # or release/system.uf2
    tar xzf release/tang-cores.tar.gz
    openFPGALoader -b tangnano20k -f tang-cores/loader.fs    # once
    python3 server/make_folder.py --upstream
    python3 server/core_server.py 18090

Then set Wi-Fi and the server's address on the box.

## Screenshots

Drawn in simulation from these cores and the menu, using free software only. The Commodore pictures are
the machines' own boot screens, simulated from each core's source, without the SD card, HDMI or drive.

| | |
|---|---|
| ![Game Boy](docs/images/gameboy.png) | ![Uzebox](docs/images/uzebox.png) |
| µCity (AntonioND, GPL-3.0) and Libbet (Damian Yerrick, zlib) | Bugz and Laser Puzzle (Matt Pandina, GPL-3.0) |
| ![PC 286](docs/images/pc286.png) | ![Sinclair QL](docs/images/ql.png) |
| FreeDOS | Minerva and our SuperBASIC demos |
| ![Mega Drive](docs/images/megadrive.png) | ![NES](docs/images/nes.png) |
| our test cartridge | our test cartridge |
| ![Commodore 64](docs/images/c64.png) | ![Commodore 16](docs/images/c16.png) |
| C64 boot screen (DolphinDOS KERNAL built in) | C16 boot screen (BASIC V3.5) |
| ![VIC-20](docs/images/vic20.png) | ![Atari ST](docs/images/atarist.png) |
| VIC-20 boot screen (BASIC V2) | Atari ST: GEM desktop from EmuTOS |
| ![Amiga 500](docs/images/amiga500.png) | ![BBC Micro](docs/images/bbc.png) |
| Amiga 500: Kickstart 1.3 asks for a disk | BBC Micro: BBC BASIC, MODE 1 |
| ![Amstrad CPC](docs/images/cpc.png) | ![ZX81](docs/images/zx81.png) |
| Amstrad CPC: banner and a BASIC program | ZX81: a BASIC listing |
| ![MSX](docs/images/msx.png) | ![Sinclair QL](docs/images/ql-superbasic.png) |
| MSX: MSX BASIC and Nextor | Sinclair QL: SuperBASIC with Minerva |

## What is where

| Folder | |
|---|---|
| `cores/` | one folder per core; `loader/` is the menu |
| `system/` | the system software for the Pico |
| `server/` | tools for your server |
| `shared/` | build helpers and the source fetcher |
| `release/` | ready-made cores and system software |
| `docs/` | the guides |

## Safety

- The card holds your Wi-Fi and server passwords in readable form.
- Network services (FTP, telnet) are off unless you build them in; they have no
  protection.
- Step 4 of getting started replaces the Tang's flash.

## Licences

Different parts have different licences, and several cores may not be passed on
in built form: [licences](docs/licences.md).
