# Pac-Man

A port to the Tang Nano 20K with this repository's menu and system software.

## Where it comes from

| Origin | Commit |
|---|---|
| [harbaum/Pacman-TangNano9k](https://github.com/harbaum/Pacman-TangNano9k) | `9498dfd1f8b4` |

All credit for the machine belongs to those projects and the work they build on.
The changes here fit it to a different menu and system software, so this copy is
maintained separately; report faults in it here, not upstream.

## Starting point and changes

Everything here is also in [`upstream-changes/`](upstream-changes/): `origin.txt` gives the full commit hash(es), the origin's licence and how we know the commit; the patch take the origin at that commit to this core (`pacman-since-9498dfd1f8b4.patch`).

They are offered to the project's owner to take, in whole or part, under the same licence as this core.

Source of facts: development README.md, project notes (core notes dated 2026-11-28), and the diff. The core has built only
(Gowin 1.9.11.03; 907,418 bytes, 0 setup / 0 hold violations) and has **never run on a board or with the real game ROMs**: all behaviour
below is from simulation with a synthetic stand-in Z80 program, or from reading MAME's definitions.

### Bug fixes
- IM 2 interrupt vector: T80pa lets M1/IORQ go high before the vector is sampled, so the vector is held on the bus (`ack_hold` in rtl/pacman_core.sv). Found in simulation; without it the CPU left the program (project notes).
- Port decoding: latch 0x5000 and input ports decode their whole ranges (0x5000-0x503F, 0x5040-0x507F, 0x5080-0x50BF); sprite position writes require a write cycle (origin accepted any access to 0x506x).
- Screen flip latch (0x5003) now turns the picture (table cabinet); origin ignored it.
- Sound enable latch (0x5001) now silences the output.
- Colours use the board's resistor levels (0x21 0x47 0x97 red/green, 0x51 0xAE blue; MAME's values) instead of even steps topping out at 88 % (README.md).

### Performance and timing
- Whole machine on one 24.3 MHz clock with enables (Z80 at clk/8 = 3.0375 MHz, 98.9 % of the original 3.072; sound step 341 clocks) instead of the HDMI pixel clock; machine clock reaches 55.8 MHz in the build (README.md timing table). video.v gets a clock enable (`ce`) in patch (tangnano9k/src/video.v).
- Replaced Gowin IP RAM by an inferred true dual-port block RAM, normal write mode (rtl/pm_vram.v); the first build failed with PA2122 on a write mode the chip lacks.

### Menu and Companion support
- MiSTle FPGA Companion link over SPI, SD card access, F12 menu (config/pacman.xml, config name PacMan, settings in /pacman.ini, Save settings, Reset) from the same platform files as our Arcade core (rtl/companion_pacman.v, sysctrl_pacman.v).
- Game chosen from the menu as a `.arc` drive mount; header ARC1, game number 3; ROM loader rtl-side (vendor/porting/companion_rom_loader.v). Wrong-core `.arc` is refused (red screen); blue = waiting, green = loading.
- DIP switches settable from the F12 menu instead of a constant 0xC9: lives, bonus life, difficulty, coins, ghost names, cabinet; values checked against `mame -listxml pacman` 0.289 (tested only as values reaching the Z80 in simulation).

### Sound
- Volume setting (Mute, 25 %, 50 %, 100 %). Voice logic is the origin's (not compared with MAME or heard).

### Video
- Picture steps at half clock and is written into three SDRAM frame buffers (rtl/fb_sdram.sv, line length 256 -> 288, rtl/fb_video.sv), scaled to 1280x720 or 1024x600; Sharp (448x576) or full-height sizes; Normal / upside-down / on-its-side monitor orientation.

### Input
- Any of four pads and the keyboard (rtl/hid_pacman.v): d-pad, coin, Start, Start 2 (origin had no two-player start); taps held 0.1 s. The origin's PSX/button inputs are removed.

### Storage and flash ROMs
- ROMs are not in the bitstream: loaded into block RAM (rtl/pm_rom.v) from a game file made by tools/make_arc.py from the user's own pacman.zip (ten names, sizes and CRCs of MAME 0.289's `pacman`; variant sets accepted with warning).

### Build and tooling
- build.sh: Gowin build with checks (EX3638, config ROM present in bitstream, timing violations, JTAG left as JTAG, bitstream <= 913,408 bytes); tools/check_timing.py, check_config_rom.py, make_config.py, netlist_fast.py, ppm2png.py, prepare.sh (applies video patch, checks vendor hashes).
- Simulation benches (Verilator) and a synthetic test program exist privately (sim/, not part of this patch).

### Known limits
- Never run on the board; never run with the real ROMs; core bench was run before the final RAM change and not re-run (project notes).
- Origin's sprite one-pixel hack for sprites 1 and 2 is kept; in simulation the last column of those sprites repeats (14-30 of 64,512 pixels differ from an independent reference).
- Colour RAM bit 5 still used (MAME masks it); no high-score saving; no pause.

## Licence

GPL-3.0; T80 BSD-style; HDMI MIT or Apache-2.0.
See `LICENSE` in this folder. File headers take precedence.

## Getting it

Source only: no ready-made file is offered. Tried on the board by the repository owner (2 December 2026): it works.

Build (see [building](../../docs/building.md)):

    python3 shared/fetch.py            # the shared SD card files
    cd cores/pacman && ./build.sh       # -> out/pacman.bin
    mkdir -p "../../sdcard/Pac-Man/disk"
    cp out/pacman.bin "../../sdcard/Pac-Man/boot.core"
    python3 tools/make_arc.py pacman.zip "../../sdcard/Pac-Man/disk"   # your own set

## Your files

Your own arcade set, turned into a `.arc` file.

Folder rules: [your files](../../docs/your-files.md).

## State

Never run on the board, nor with the real game.
