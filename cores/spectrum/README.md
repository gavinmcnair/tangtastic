# ZX Spectrum (with fast tape loading)

A port to the Tang Nano 20K with this repository's menu and system software.

## Where it comes from

| Origin | Commit |
|---|---|
| [MiSTle-Dev/zx-spectrum v1.1.1](https://github.com/MiSTle-Dev/zx-spectrum) | `37cc8a05821f` |

All credit for the machine belongs to those projects and the work they build on.
The changes here fit it to a different menu and system software, so this copy is
maintained separately; report faults in it here, not upstream.

## Starting point and changes

Everything here is also in [`upstream-changes/`](upstream-changes/): `origin.txt` gives the full commit hash(es), the origin's licence and how we know the commit; the patch take the origin at that commit to this core (`spectrum-since-37cc8a05821f.patch`).

The origin has no licence that lets us republish its text, so the patch holds only our own lines in the `delta` format (read by `apply_delta.py`; run it on a fresh checkout of the origin), not a diff that plain `git apply` reads.

They are offered to the project's owner to take, in whole or part, under the same licence as this core.

Sources: the patch in this folder, cores/spectrum/README.md, and the project notes README.md, project notes,
BOARD_TEST_2.md (last written 2026-11-29; they record most items below as built and simulated, not yet run on a board).

### Bug fixes
- The core was a 128K machine because `status` is the constant 0 (Memory = Standard 128K) and the Companion menu has no Memory entry.
  Port 7FFD paging was live, so Atic Atac's key scan (`OUT (0xFD),0x7E`, address 0x7EFD) paged an empty bank over 0xC000-0xFFFF.
  Now `status = 32'h0000_0C00` (Standard 48K): no paging, 48K ROM at start, 312-line frames (src/zxspectrum.sv).
  Shown in whole-core simulation (Atic Atac object table updates, Knight Lore stays in its room); matches the symptoms on the
  board; confirmation on the board is not in the notes. 128K software is not supported by this build.
- Signals declared after their first use (Gowin warning EX3638 silently disconnects them): the added and moved declarations are put
  first in src/zxspectrum.sv (`NMI`, `reset`, `sdram_*`, `vram_dout`, `fl_*`); build.sh fails on a new EX3638 for those names.
- Right Shift is SYMBOL SHIFT (it was CAPS SHIFT's twin); left Shift stays CAPS SHIFT (src/keyboard.sv). Symbol Shift is remembered
  while a PC punctuation key is released.

### Performance and timing (optimisations, clock, SDRAM, utilisation)
- `spectrum.sdc`: constrains the link, SPI and 48 kHz audio clocks as unrelated groups. Origin built here reported 72 setup and
  1 hold violation because those clocks were unconstrained; with it 0 setup / 0 hold. One timing exception, documented in the file:
  the HDMI serialisers' reset (origin's own path, about 0.5 ns late; pulses only when video timing first locks or changes).
- No clock, clock enable or SDRAM timing was changed by the fast loader (README.md). Bench frame rate in 48K mode: 50.7 Hz
  (28.35 MHz / 8 core clock) against 50.08 Hz of a real 48K; HDMI behaviour at that rate is stated as not tested.
- Resources (README.md, Gowin): origin as built here 6,421 logic / 18 block RAM; with fast loading 6,736 / 18; with the enhanced
  sound 10,926 logic (53%), 4,790 registers, 34 of 46 block RAM, 2 multipliers; machine clock 28.17 MHz needed, 39.14 reached.
- build.tcl reads the patched copy (gen/src), adds the new sources and uses our spectrum.sdc; build.sh checks that the JTAG pins stay JTAG (the origin's options are unchanged) and that the bitstream is <= 913,408 bytes.

### Menu and Companion support (MiSTle FPGA Companion over SPI, F12 overlay, image mounting, settings, saves)
- New F12 list `Loading: Fast | Slow` (id L, default Fast) and `Sound:` (id S) in zxspectrum.xml / its hex, decoded in
  src/mistle/sysctrl.v and passed through src/mistle/companion.v; both are saved by the Companion's "Save settings".
- Companion tape player reworked so a block can be handed to the loader routine: `tape_armed`, `trap_grab/want/valid/end`,
  drain handling of short or cut-off blocks (src/mistle/companion.v, 150 lines).

### Sound (including optional enhanced audio)
- F12 `Sound`: Original (default; the three bits exactly as origin), Clean, Wide, Hollow, Echo, Bass (rtl/sound.v, rtl/sound_fx.v,
  tables sound_fir.mem, sound_wave.hex, sound_bass.hex made by tools/sound_tables.py). Stereo for Wide to Bass; HDMI audio word now
  carries separate left and right (src/zxspectrum.sv). Everything but Original is about 19 dB louder (BOARD_TEST_2.md).
- Clean: CIC + 240-tap FIR low-pass of the speaker/mic/tape bits to 48 kHz, DC-centred. Voice: a wavetable voice follows the
  speaker bit's pitch after four agreeing periods; Wide/Hollow/Echo/Bass shape it (README.md "Sound").
- Proof: C++ model (tools/sound_model.cpp) held sample for sample against the Verilog in Verilator 5.054 and against MAME captures
  (tools/sound_capture.sh, sound_beeptap.py, sound_synth.py). Subjective result on a board: not recorded in the notes.
- Limits stated in the notes: above ~2.4 kHz is cut in Wide to Bass; two-voice music gets almost no voice or bass; switching while
  sound plays may click.

### Input (controllers, keyboard)
- Arrow keys are Caps Shift + 5/6/7/8, each held separately so diagonals work (src/keyboard.sv; Icarus bench 0 failures; whole-core
  simulation for Left/Right; Up/Down only in the key-matrix bench).
- PC keys with no Spectrum key: Backspace (DELETE), Escape (BREAK), and Shift+2 and punctuation `' ; , . / - =` with Symbol Shift
  combinations (src/keyboard.sv). Proven in simulation, not on a board per the notes.

### Storage and flash ROMs
- Tape "Loading: Fast" (rtl/fast_load.v, rtl/trap_rom.vh built by tools/trap_rom.py): when the program calls the ROM's LD-BYTES
  (0x0556 or 0x0562) and the next tape block has not started playing, a 76-byte Z80 routine overlaid on the ROM reads the block from
  two ports and puts it into memory; interrupts/NMI held off meanwhile. Programs with their own tape routines get the pulses as in
  Slow. Whole-core simulation: Jet Set Willy, Atic Atac, Knight Lore, Manic Miner blocks identical in memory (last block in
  ~4-5 s). A real tape takes about 4.5 minutes. Not on the board per the notes.
- The core reads nothing from the configuration flash.

### Build and tooling
- build.sh builds with Gowin, checks timing (tools/check_timing.py), JTAG pins, EX3638, converts the .fs to .bin (shared fs_to_bin.py)
  and compares it with Gowin's .bin; tools/gowin_build.sh, gowin_slot.sh, build_upstream.sh (unchanged-origin build for comparison),
  netlist_fast.py / netlist.sh / t80_netlist.tcl (netlist simulation of the real build), prepare.sh (assembles gen/src).
- The simulations themselves (Verilator whole-core harness) are not in the public tree.

### Known limits
- Custom tape loaders run at tape speed; a block that has already started playing is missed; a new tape chosen while one plays is ignored
  and Reset does not rewind (README.md "Limits"). 48K only.

## Licence

The upstream repository has no licence file. File headers: GPL-2.0 or 3.0 or later, BSD-style, and one keyboard file for non-commercial use only. The core includes the Sinclair 48K ROM (copyright Amstrad). This port's own files: GPL-3.0-or-later.
See `LICENSE` in this folder. File headers take precedence.

## Getting it

Source only: no ready-made file here, because the built core contains a ROM and non-commercial code. Build it yourself. (`make_folder.py --upstream` fetches the upstream project's own release instead, without fast loading.)

Build (see [building](../../docs/building.md)):

    python3 shared/fetch.py spectrum
    cd cores/spectrum && ./build.sh
    mkdir -p "../../sdcard/ZX Spectrum"
    cp out/spectrum.bin "../../sdcard/ZX Spectrum/boot.core"

## Your files

`.tap` tapes in `ZX Spectrum/disk/`.

Folder rules: [your files](../../docs/your-files.md).

## Optional enhanced audio

The F12 menu has **Sound**: Original (the default), Clean, Wide, Hollow, Echo and Bass. Kept by *Save settings*.

## State

Tested on the board by the author: works.
