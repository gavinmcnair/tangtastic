# ZX81 and ZX80

A port to the Tang Nano 20K with this repository's menu and system software.

## Where it comes from

| Origin | Commit |
|---|---|
| [MiSTer-devel/ZX81_MiSTer](https://github.com/MiSTer-devel/ZX81_MiSTer) | `9b24af6d924f` |

All credit for the machine belongs to those projects and the work they build on.
The changes here fit it to a different menu and system software, so this copy is
maintained separately; report faults in it here, not upstream.

![ZX81](../../docs/images/zx81.png)

A two-line BASIC listing of ours at the K cursor, from the whole core in simulation. The simulation used the ZX81 ROM; none is in this repository.

## Starting point and changes

Everything here is also in [`upstream-changes/`](upstream-changes/): `origin.txt` gives the full commit hash(es), the origin's licence and how we know the commit; the patch take the origin at that commit to this core (`zx81-since-9b24af6d924f.patch`).

The origin has no licence that lets us republish its text, so the patch holds only our own lines in the `delta` format (read by `apply_delta.py`; run it on a fresh checkout of the origin), not a diff that plain `git apply` reads.

They are offered to the project's owner to take, in whole or part, under the same licence as this core.

Context: the origin is a MiSTer (Cyclone V, Quartus) core. This is a port to the Tang Nano 20K with a MiSTle FPGA Companion, so most files are
new; `tang20k/rtl/zx_machine.sv` is derived from the origin's ZX81.sv. Sources: the patch, cores/zx81/README.md, and the project notes README.md,
project notes (state 2026-11-26): "Nothing in this folder has been run on hardware by its tests"; everything below marked
simulation is Verilator/Icarus/MAME comparison only. (The this README of the core states the author tested the core on a board.)

### Bug fixes (to the origin's behaviour)
- Tape files up to 49,143 bytes are accepted and, with 32K or 48K RAM, written on past the first 16K; upstream wraps there
  (tang20k/rtl/zx_files.v, README.md "Differences from the MiSTer core").
- Registers that the origin leaves to power up as zero are given that value explicitly (tang20k/rtl/zx_machine.sv; without it a
  two-state simulation never starts). Declarations in ym2149.sv moved before first use (Gowin and Icarus).

### Performance and timing (optimisations, clock, SDRAM, utilisation)
- T80 instruction decoder kept out of block RAM (`syn_romstyle "logic"` on T80 and T80_MCode): Gowin otherwise put part of it into a block RAM
  clocked every cycle, whose slow output missed timing; one block RAM freed (tools/prepare.py, rtl/T80/*).
- T80 made acceptable to Gowin's VHDL front end: `entity` keyword in four instantiations and one operand width (`ioq and "000000111"`).
- ym2149.sv: two array literals and the volume table rewritten as a function so Icarus accepts the same file Gowin builds.
- Machine clock 52.07 MHz (origin 52, 0.14 % fast); clock enables made on the rising edge, same relative timing (zx_machine.sv).
- Result recorded in the notes (build 2026-11-26): 7,460 of 20,736 logic (36%), 3,130 registers, 43 of 46 block RAM, 0 setup/0 hold, machine
  clock needs 52.07 MHz, reaches 52.22 MHz (margin very small; limiting paths inside the T80). zx81.sdc is our constraint file.
- Memory is block RAM in zx_memory.v (1K/16K/32K/48K, 8K at 2000h, CHROMA81 colour RAM sharing the top 16K bank), one clock per read like the origin's dpram.

### Menu and Companion support (MiSTle FPGA Companion over SPI, F12 overlay, image mounting, settings, saves)
- Companion interface: sysctrl_zx81.v (menu/settings, config.xml), hid_zx81.v (keys and joysticks), zx_osd.v (overlay, 128x64 u8g2 layout drawn over the picture).
- Menu: Tape, Load tape again, Auto LOAD, Reset; Machine (Model ZX81/ZX80, Main RAM, Low RAM, CHR$128/UDG, QS CHRS, CHROMA81, SLOW speed,
  Colour .col, Chars .chr, replacement ROM); Picture and sound (TV system 50/60 Hz, HDMI rate, Size, Inverse, Black border, Mono); Controls
  (Joystick, Key ghosting); Save settings (`zx81.ini`) (README.md "Menu").
- Files mounted by the Companion: `.p` (ZX81) / `.o` (ZX80) tapes, `.col`, `.chr`, replacement ROM (tang20k/rtl/zx_files.v). The tape stays mounted over a reset.
- Automatic LOAD: after mounting, the machine restarts, waits for BASIC and types `LOAD ""` (ZX80: `LOAD`); the ROM's patched LOAD routine
  streams the file from the card straight into memory, so there is no real tape speed (tang20k/rtl/zx_autoload.v, zx_files.v). Simulated: three
  real games (16K) load and start; over-16K files not run (notes expect the automatic load may fail for them).

### Sound
- AY-3-8910 as a ZON X-81 over HDMI audio, stereo ABC or mono (origin's ym2149 module, reached through the new HDMI path). Simulated: register and
  frequency checks (440/556 Hz left, 660/556 Hz right measured 439.7/555/659.5). No enhanced audio mode.

### Video
- Origin's MiSTer scaler/framework removed; each ZX81 frame (length decided by the program) is stored in three buffers in the on-package SDRAM
  and shown from there, so there is no tearing whatever the program's frame rate (tang20k/rtl/zx_framebuffer.v, sdram32.v, zx_video_out.v).
- 1280x720 HDMI at 60 Hz or 50 Hz, three times or twice size, or 2x placed for a screen showing only the top left 1024x600 (zx_video_out.v;
  720p50 selectable at run time through our change to the hdl-util HDMI library, patches/hdmi-50hz.patch, not part of this patch).
- Notes: picture path simulated at both HDMI rates and all sizes (Icarus); the 2x / 1024x600 sizes, 720p50 and overlay were not run in the whole core.

### Input (controllers, keyboard)
- New USB-HID keyboard module (tang20k/rtl/zx_keyboard.v) written because the origin's keyboard.sv is PS/2 and under a non-commercial licence;
  PC punctuation, Backspace/Delete = RUBOUT, cursor keys, Home = EDIT, Tab = GRAPHICS, Alt = FUNCTION, Esc = BREAK, keypad, F1 = QS characters,
  Alt+F11 reset; key ghosting setting. Simulated: every USB key to the matrix, 272 checks.
- Joysticks: all pads merged; Cursor, Sinclair or ZX81-keys mapping, and the ZXpand port (README.md). Five directions simulated in the three
  mappings; the ZXpand port was not run.

### Storage and flash ROMs
- ZX81/ZX80 ROMs built into the bitstream from the origin's `rtl/zx8x.mif` (tools/prepare.py makes gen/zx8x.hex; tools/check_bitstream.py proves the
  ROM and menu are in the bitstream); the flash is never touched. A replacement ROM (up to 16K) can be mounted from the card.

### Build and tooling
- Gowin build (build.tcl, build.sh): fails on a Gowin error or missing memory file, on any timing violation, and if ROM or menu is not in the
  bitstream; converts .fs to .bin and compares; setup.sh fetches the pinned origin sparsely.
- tools/mkp.py makes `.p` files from BASIC text; software/*.bas are sample programs (CC0); tools/netlist_fast.py + t80_netlist.tcl allow simulating
  the T80 VHDL via Gowin's netlist (the notes say this is Gowin's translation of the same source, not the gates in the bitstream).

### Known limits
- From README.md: games read the keyboard only when ready (fast typing loses keys, as in MAME); `LOAD ""` typed before a tape is picked does not notice
  it; ZX80 punctuation keys press ZX81 combinations; SLOW speed settings, FAST speed, `.chr`/ROM pictures and ZXpand not run; no cassette ADC input, no
  scandoubler/aspect/crop options, no "Recreated ZX" keyboard.

## Licence

The upstream repository has no licence file; its files state GPL-2.0-or-later or BSD-style. The ROMs it builds in are Sinclair's. The port: GPL. The programs in `software/` are CC0.
See `LICENSE` in this folder. File headers take precedence.

## Getting it

Source only: no ready-made file here, because the built core contains the Sinclair ROMs. Build it yourself.

Build (see [building](../../docs/building.md)):

    python3 shared/fetch.py            # the shared SD card files
    cd cores/zx81 && ./build.sh        # fetches upstream/ the first time
    mkdir -p "../../sdcard/ZX81"
    cp out/zx81.bin "../../sdcard/ZX81/boot.core"

## Your files

`.p` programs in `ZX81/disk/`.

Folder rules: [your files](../../docs/your-files.md).

## State

Tested on the board by the author: works.
