# Amstrad CPC

A port to the Tang Nano 20K with this repository's menu and system software.

## Where it comes from

| Origin | Commit |
|---|---|
| [jb6128/TangCPCnano (a fork of Jefffr/CPCTang)](https://github.com/jb6128/TangCPCnano) | `6743f2c9a784` |

All credit for the machine belongs to those projects and the work they build on.
The changes here fit it to a different menu and system software, so this copy is
maintained separately; report faults in it here, not upstream.

![Amstrad CPC](../../docs/images/cpc.png)

The Amstrad CPC6128 start-up banner and a short BASIC program of ours, from the whole core in simulation (drawn at the monitor's aspect ratio). The simulation used the CPC ROM file; none is in this repository.

## Starting point and changes

Everything here is also in [`upstream-changes/`](upstream-changes/): `origin.txt` gives the full commit hash(es), the origin's licence and how we know the commit; the patch take the origin at that commit to this core (`cpc-since-6743f2c9a784.patch`).

The origin has no licence that lets us republish its text, so the patch holds only our own lines in the `delta` format (read by `apply_delta.py`; run it on a fresh checkout of the origin), not a diff that plain `git apply` reads.

They are offered to the project's owner to take, in whole or part, under the same licence as this core.

Sources: the patch, cores/cpc/README.md and the project notes README.md, project notes (2026-11-26..28).
The notes say: on a board, the 26 Nov `boot.core` wrote the ROMs, reached BASIC `Ready` and the keyboard was used; joystick, disks and
sound were not reported; the 28 Nov candidate (Screen, Scanlines) had not run on a board. The this README states the author tested the core.

### Bug fixes
- SD card writes: upstream's driver gave up on a write after 80 ms and then never answered again (the loader had the same fault);
  `sd_rw.v` and `sdcmd_ctrl.v` taken from NanoMig, and `sd_card.v` now reports "write failed" and "busy" (TangCPC/src/mcu/sd_card.v; build.tcl).
- SPI receive: `mcu_spi.v` from NanoMig needs 35 ns between the last SPI clock and chip select rising (upstream's 65 ns at 32 MHz);
  simulated; the real gap of the Pico was not measured.
- On-board BL616 pins no longer used (13, 69, 70, 75, 76, 86): upstream listened to them until the header's chip select first fell and its
  switch-over discarded the first message of an external Pico (TangCPC/src/mcu/sysctrl.v, top.sv).
- Missing/misread ROMs: all six LEDs blink, instead of a black screen (top.sv).
- The AMSDOS "Auto" setting also enables the disk ROM on a CPC 464 when a disk is in drive A or B at reset, so a disk game started from the
  menu finds the disk commands; without a disk it stays off (new TangCPC/src/core/cpc_amsdos.v). A disk inserted into a running 464 needs a Reset.

### Performance and timing (optimisations, clock, SDRAM, utilisation)
- HDMI audio: 48 kHz made as a clock enable instead of a second clock (audio_clock_regeneration_packet.sv, packet_picker.sv). Notes:
  upstream's build missed timing with 353 setup and 12 hold endpoints, mostly on this crossing.
- One more flip-flop (`csD2`/`csD3`) on the flash reader's request input (src/flash/cpc_flash.v); timing constraints rewritten
  (TangCPC/constraint/TangCPC.sdc = our cpc.sdc): all clock-domain crossings described, one argued exception on the HDMI serialisers' reset.
- Result in the notes (26 Nov build): 0 setup / 0 hold violations; clk32 37.5 MHz reached (32 needed), flash clock 173 MHz (96), SPI 144 MHz (20).
  28 Nov candidate: clk32 36.0 MHz, 84% logic (+74 LUTs), 19 of 46 block RAM.
- build.sh fails on any new EX3638 beyond the six in the origin's Amstrad_motherboard.v, which were checked connected in the placed netlist
  (project notes, finding 8).

### Menu and Companion support (MiSTle FPGA Companion over SPI, F12 overlay, image mounting, settings, saves)
- Interrupt output on pin 51 (`m0s_4`) for our external Pico Companion in addition to upstream's pin 69 (TangCPC.cst, top.sv).
- Board buttons S1/S2 reported to the Companion (S1 opens the overlay, S2 held 2 s restarts the Pico) unless the debug snapshot is on;
  pin 48 driven only while the debug snapshot is on; the keyboard UART on pin 31 removed (top.sv, sysctrl.v).
- Menu (cpc.xml and the generated cpc_xml.hex) gains `Screen` and `Scanlines` and keeps upstream's other entries; sysctrl.v takes the ids `s`, `l`.
  tools/check_menu_hex.py checks the menu ROM text and that it is in the bitstream (the firmware's own XML parser accepted it in simulation).

### Video
- F12 Video Settings: `Scanlines: Off/25%/50%/75%` darkens every second HDMI row before the overlay is drawn; `Screen: Full / 800x480`
  places an 800-wide picture 42 rows higher for a screen that shows only the top left 800x480 (the signal remains 576 rows; whether any
  such display accepts it is unknown per the notes). Whole-core Verilator: Full picture byte-identical to the old build; scanline rows exactly
  the dimmed value. The notes record the HDMI signal as 576p50, 768x576 active, 1024x624 total at 32 MHz, so no 1024x600 mode was added.

### Storage and flash ROMs
- ROMs read from flash 0x2C0000-0x2DFFFF instead of 0x200000 (`ROM_FLASH_ADDR` in top.sv/cpc_flash.v) because 0x200000-0x21FFFF holds the
  1541 ROMs of other cores in our flash map; the build names the staged file after the address. Core only issues the flash read command.
- Build keeps the JTAG pins as JTAG (the origin's script turns them into ordinary pins, which stops loading another core until a power cycle).

### Build and tooling
- port/build.sh / build.tcl (our paths; NanoMig modules; cpc_amsdos.v; our sdc; unused keyboard UART left out); the build fails on errors, timing
  violations, unaccepted constraints, missing menu ROM, new EX3638; checks the JTAG pins; tools/check_bitstream.py verifies the menu
  ROM bytes inside the bitstream; tools/check_timing.py; tools/cpc_start.py reads a .dsk directory and says what to type to start it.
- Simulation (Icarus and Verilator, whole core to BASIC Ready at 50 frames/s) exists in our working tree but is not part of the patch.

### Known limits
- Tape files are mounted but nothing types `run"` (needs the Pico-side change in integration/, not applied); tape unit never simulated.
- Joystick, disks and sound on a board are not reported in the notes; 464 + disk not run on a 464 for real; the flash range 0x2C0000 was
  not read back from the chip.

## Licence

The upstream repository has no licence file, and several of its files state no terms. This port's own files: GPL-3.0.
See `LICENSE` in this folder. File headers take precedence.

## Getting it

Source only: no ready-made file here, because upstream states no licence. Build it yourself.

Build (see [building](../../docs/building.md)):

    python3 shared/fetch.py cpc
    cd cores/cpc && ./build.sh
    mkdir -p "../../sdcard/Amstrad CPC"
    cp -R "deploy/Amstrad CPC/." "../../sdcard/Amstrad CPC/"

## Your files

`.dsk` discs and `.cdt`/`.tzx` tapes in `Amstrad CPC/disk/`. The build places upstream's ROM file for `flash_layout/`.

Folder rules: [your files](../../docs/your-files.md).

## State

Tested on the board by the author: works.
