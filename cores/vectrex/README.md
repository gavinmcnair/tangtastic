# Vectrex

A port to the Tang Nano 20K with this repository's menu and system software.

## Where it comes from

| Origin | Commit |
|---|---|
| [MiSTer-devel/Vectrex_MiSTer (read as the reference, not copied)](https://github.com/MiSTer-devel/Vectrex_MiSTer) | `master` |
| [cavnex/mc6809 (the processor, BSD)](https://github.com/cavnex/mc6809) | |
| [jotego/jt49 (sound, GPL-3.0)](https://github.com/jotego/jt49) | |

All credit for the machine belongs to those projects and the work they build on.
The changes here fit it to a different menu and system software, so this copy is
maintained separately; report faults in it here, not upstream.

## Starting point and changes

Everything here is also in [`upstream-changes/`](upstream-changes/): `origin.txt` gives the full commit hash(es), the origin's licence and how we know the commit; the patch take the origin at that commit to this core (`vectrex-mc6809-since-24b7a53cbff1.patch`).

They are offered to the project's owner to take, in whole or part, under the same licence as this core.

Source: development README.md, project notes, LICENCES.md (dated 2026-11-28). **Tried on the board by the repository owner (2 December 2026): it works.** Checks: whole-core Verilator run with a stand-in system ROM (39 of 39 checks), machine-only runs with the user's system ROM compared against MAME 0.289 screens (Mine Storm, Telengard, Neon Hawk, Vectorblade; the notes say on matching screens), and a Gowin build (907,418 bytes, 0 setup / 0 hold violations; 43 % logic, 11 of 46 block RAM).

Compared with MiSTer's Vectrex core this is a smaller design for a 20K-LUT chip with one 8 MB SDRAM; items MiSTer has and this lacks are listed under Known limits.

### Performance and timing
- Machine on the shared 24.3 MHz clock; 6809 bus cycle 16 clocks = 1.52 MHz (1.25 % fast). When a cartridge byte arrives late from SDRAM the whole machine, beam included, stalls so VIA-timed lengths stay exact (README).
- mc6809i_ce.v: E and Q become clock enables (no derived clock), power-up values fixed (core sampled registers at 0 in Verilator and took an NMI at power-up) (tools/make_mc6809_ce.py).
- All 115 SDRAM pin registers placed in I/O cells, checked by tools/iocheck.py. SDRAM clock phase (135 degrees) is argued from reported delays, **not measured**.

### Menu and Companion support
- Cartridge as drive 0 (`.bin/.vec/.rom`, 4 KB to 256 KB, no header); no cartridge runs the built-in Mine Storm. F12 menu (config/vectrex.xml, name Vectrex, /vectrex.ini): Cartridge; Screen 1280x720 or 1024x600; Monitor upright / upside down / on its side; Brightness; Line width; Persistence; Colour white/green; Volume; Save settings; Reset. Only Screen, "on its side" and Reset were exercised in simulation; Brightness, Persistence, Colour, Volume, Save were not.
- Reset keeps RAM, as the console's button does; RAM filled with noise at power-up (the system ROM seeds random numbers from it).

### Sound
- jt49 (AY-3-8912) unchanged; volume setting. Only the title tune's pitch was compared with MAME; level and quality unchecked.

### Video
- Beam simulation (rtl/vec_beam.sv): sample-and-hold, integrators with ZERO/RAMP/BLANK, integrator control delayed 94 steps (about 7.7 us) against BLANK; scale 525 beam units per pixel (630 small screen) measured against MAME's picture.
- Picture memory in SDRAM, one byte per pixel at screen resolution (540x720, or 450x600 drawn in the top-left of 720p), phosphor persistence by a sweeper (rtl/vfb_mem.sv, vfb_video.sv); grey/green output through the shared HDMI path.
- 6522 VIA written new (rtl/vec_via.v), including a successive-approximation analog stick read through the console's comparator.

### Input
- Analog stick from the first pad that reports one, else d-pad as full deflection; A/B/X/Y = buttons 1-4; keyboard cursor keys, Z X C V, Space, Enter (rtl/hid_vectrex.v).

### Storage and flash ROMs
- System ROM is not in the bitstream: read at start from the board's flash at 0x680000 (rtl/vec_flash_loader.v, adapted from our BBC core), made from the user's own ROM by tools/make_bios_flash.py. Red screen if none.
- Cartridge mappers: standard up to 32 KB (smaller mirror), 64 KB (PB6 picks half), 256 KB four-bank flash cart, from reading MiSTer's rules; cartridge writes ignored.

### Build and tooling
- build.sh with checks (EX3638, config ROM in bitstream, JTAG pins left alone, timing, tools/check_declared.py); tools/vec_testrom.py (test ROM generator); Verilator benches private (sim/).
- Faults found and fixed in simulation 2026-11-28 (project notes): reset left the CPU running with a new cartridge; cartridge words lost on the way to SDRAM; beam pixels lost when line fetch had priority; VIA shift register double speed; "on its side" mirrored. Gowin router crash traced to `set_input_delay 0` on SDRAM data pins; replaced with real min/max delays in vectrex.sdc.

### Known limits
- Run on the board (2 December 2026): it works.
- Not implemented (MiSTer has them): bloom/halo, intra-frame decay, beam threshold, velocity-dependent brightness, dwell footprints, 480i/1080p, artwork overlays, SP0256 speech, flash-cart writes/.sav (Telengard and Vectorblade cannot save), serial EEPROM carts.
- Picture look (brightness, line weight, persistence), stick feel not judged against a real console.

## Licence

GPL-3.0; processor BSD 3-clause; HDMI MIT or Apache-2.0.
See `LICENSE` in this folder. File headers take precedence.

## Getting it

Source only: no ready-made file is offered.

Build (see [building](../../docs/building.md)):

    python3 shared/fetch.py            # the shared SD card files
    cd cores/vectrex && ./build.sh      # -> out/vectrex.bin
    mkdir -p "../../sdcard/Vectrex/disk"
    cp out/vectrex.bin "../../sdcard/Vectrex/boot.core"

## Your files

Cartridge files, and your system ROM.

Folder rules: [your files](../../docs/your-files.md).

## State

Never run on the board.
