# Data East (Karnov hardware)

A port to the Tang Nano 20K with this repository's menu and system software.

## Where it comes from

| Origin | Commit |
|---|---|
| [danboid/nanodeco](https://github.com/danboid/nanodeco) | `7610d3471939` |
| [jotego/jtcores and sound cores](https://github.com/jotego/jtcores) | `3d9e0db6ea7d` |

All credit for the machine belongs to those projects and the work they build on.
The changes here fit it to a different menu and system software, so this copy is
maintained separately; report faults in it here, not upstream.

## Starting point and changes

Everything here is also in [`upstream-changes/`](upstream-changes/): `origin.txt` gives the full commit hash(es), the origin's licence and how we know the commit; the patches take the origin at that commit to this core (`nanodeco-jtcores-since-3d9e0db6ea7d.patch`, `nanodeco-since-7610d3471939.patch`).

They are offered to the project's owner to take, in whole or part, under the same licence as this core.

Facts from the development README.md, project notes, LICENCES.md (dated 2026-11-29) and the diff. **Built with Gowin 1.9.11.03 only (907,418 bytes, 0 setup / 0 hold violations); nothing has run on the board.** The set of games on hand lacks the i8751 microcontroller program, so no real game has run even in simulation; simulation used test images with that program filled with 0xFF ("NO-MCU TEST"), and our own 34-word 68000 test program.

### Bug fixes
- patches/fx68kAlu.sv.patch: two values assigned on every path so Gowin infers no latches (values nothing uses).
- patches/jtframe_dual_ram.v.patch (jtcores): a write no longer updates the same port's output; Gowin refuses read-before-write block RAM here (PA2122 failed place and route on the unchanged design). Argued from the sources that no user of these memories reads a port while writing it; exercised by simulation only.
- patches/nd_rom9.v.patch and jt8051_dict.vh.patch: i8051 index ROMs read as 9-bit binary (Gowin warned about the 12-bit hex entries).

### Performance and timing
- patches/jt8051_alu.v.patch, jt8051.v.patch (jtcores): the microcontroller's DIV AB was one 29 ns combinational path (34.5 MHz of 48 MHz, 346 failing paths under Gowin); now two registered halves, result ready two clocks after the operands change and taken no earlier than six clocks after. All 65,536 operand pairs equal the original in simulation (sim/alu.sh). No timing exception added.
- tools/pack_ucode.py: the 65C02's microcode stored as 18 bits a word instead of 42, expanded by one LUT per column: 5 block RAMs instead of 11; all 4096 words proved equal in simulation (sim/ucode.sh).
- Block RAM use 44 of 46 (game 37, was 41). Game/SDRAM clock 48 MHz reaches 49.8 MHz, worst slack 0.77 ns, little margin (README).

### Menu and Companion support
- ROMs are no longer in configuration flash: one `.deco` game file per game on the SD card (same 16-byte header), loaded through drive slot 0 by rtl/nd_loader.v and vendor/porting/companion_rom_loader.v; no flash at all.
- System menu (F11) and core settings overlay (F12; rtl/nd_osd.v, config/nanodeco.xml, config name NanoDeco): Game, Game settings (lives, difficulty), Volume (Mute/25/50/100 %), Save settings, Reset. SPI link to the MiSTle FPGA Companion (rtl/companion_nd.v, sysctrl_nd.v).
- Game can be switched from the menu without leaving the core (project notes, step 13; not tested on board).

### Sound
- HDMI audio only; the board's speaker amplifier pins are used by this system's SPI link instead. Volume setting as above.

### Video
- 640x480 picture kept, plus the menu overlay and plain status colours (dark blue when no game runs) (rtl/nd_video.v).

### Input
- Keyboard and pads arrive from the Companion over SPI (rtl/hid_nd.v): A shoot, B jump, X/Y twist, Start, Select as coin, second pad = player 2; replaces SNES pads on pins 25-30.

### Storage and flash ROMs
- tools/make_games.py builds the game files from the user's MAME sets and checks the assembled image MD5; notes that the sets on hand lack the microcontroller ROM (dn-5.k14, ee-e.k14, ea.k14).

### Build and tooling
- build.sh + tools/assemble.sh: Gowin (GW2AR-LV18) build from a file list (tools/files.txt) and defines, with checks (EX3638 etc.), JTAG pins left alone, timing checked by tools/check_timing.py, pin check tools/iocheck.py.
- SDRAM clock: the 48 MHz clock inverted by the pin's output DDR cell (the same 180 degrees) instead of a PLL output with phase held by a stub (rtl/nd_pll.v / nd_tn20k_top.v; README table). Unproven on the board.

### Known limits
- Untested on hardware; real-game behaviour unknown (see top).
- Upstream's own caveats remain: runs 4.4 % faster than the arcade (60 Hz vs 57.44); Wonder Planet is displayed sideways (confirmed on the owner's board, 2 December 2026; it was untested upstream) and has no rotation setting; Dragon Ninja and Robocop do not fit.

## Licence

GPL-3.0.
See `LICENSE` in this folder. File headers take precedence.

## Getting it

Source only: no ready-made file is offered. Tried on the board by the repository owner (2 December 2026) with Karnov, Chelnov and Wonder Planet: all three work. Chelnov needs the World set (`chelnov.zip`, with its microcontroller file `ee-e.k14`).

Build (see [building](../../docs/building.md)):

    python3 shared/fetch.py nanodeco
    cd cores/nanodeco && ./build.sh
    mkdir -p "../../sdcard/Data East"
    cp out/nanodeco.bin "../../sdcard/Data East/boot.core"
    python3 tools/make_games.py YOUR_MAME_ROMS --out "../../sdcard/Data East/disk"

## Your files

Your own arcade sets.

Folder rules: [your files](../../docs/your-files.md).

## State

Never run on the board.
