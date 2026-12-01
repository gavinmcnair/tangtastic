# PDP-11

A port to the Tang Nano 20K with this repository's menu and system software.

## Where it comes from

| Origin | Commit |
|---|---|
| [MiSTle-Dev/PDP2011Nano (on Sytse van Slooten's pdp2011)](https://github.com/MiSTle-Dev/PDP2011Nano) | `25e71c679bda` |

All credit for the machine belongs to those projects and the work they build on.
The changes here fit it to a different menu and system software, so this copy is
maintained separately; report faults in it here, not upstream.

## Starting point and changes

Everything here is also in [`upstream-changes/`](upstream-changes/): `origin.txt` gives the full commit hash(es), the origin's licence and how we know the commit; the patch take the origin at that commit to this core (`pdp11-since-25e71c679bda.delta`).

The origin has no licence that lets us republish its text, so the patch holds only our own lines in the `delta` format (read by `apply_delta.py`; run it on a fresh checkout of the origin), not a diff that plain `git apply` reads.

They are offered to the project's owner to take, in whole or part, under the same licence as this core.

Source: shipped patches/0001-0003, rtl/disk_guard.v, build.sh, tools/, and the development README.md (2026-11-29). **Nothing has run on a board** (private README: "Nothing here has run on a board"); timing and resource claims are Gowin build results. The development README's timing/simulation/resource sections still contain unfilled placeholders, so I cite no figures for them.

### Bug fixes
- Bounds guard (rtl/disk_guard.v, wired in patches/0001, top.vhd): upstream's sd_card.v adds the image file's first sector to whatever sector a controller asks for and checks nothing, so a short image (e.g. V6 Unix swapping near the end of a truncated RK05 pack, or a wrong RM/RP type) could write over data after the file on the card. Requests at or past the end are answered in the guard: reads give zeros, writes fail. Tested with an Icarus bench of the guard alone (sim/run_guard.sh); not on hardware.
- Caps Lock off at start (src/vt52/keyboard.v) so Unix gets lower case.

### Performance and timing
- patches/0002: two-cycle timing exception from the MMU lookup (block RAM tags, address add) into the SDRAM controller on clk_100, plus place_option 2 / route_option 1 in build.tcl. The justification is argued from reading the source in the sdc comments; "no timing simulation was done".
- patches/0003: registers the MMU-ready signal once more in top.vhd and adds a one-cycle-late "dram_counter = 0" flag in sdram.vhd (compare and state decode did not fit one clk_100 cycle). Used only in power-up states.

### Menu and Companion support
- Companion link on the header pins only: on-board BL616 SPI/UART pins and the serial console removed from top.vhd, pdp11nano.vhd, .cst (patches/0001).
- Menu rewritten (src/misc/pdp2011nano.xml): default model 70; Boot ROM (auto/ODT); Colour; Disks: RK05 (.rk), RL (.rl), RM/RP (.rp, type list), DECtape (.tu), with `dsk` still accepted; Save settings; Cold Reset. Terminal type, cursor, console, PC tape, screen width, scanlines and volume entries of upstream's menu were removed ("menu reduced to settings that do something", private README).

### Video
- HDMI video code 1 (640x480) instead of 2, in src/hdmi/hdmi.sv (patch 0001); terminal background black.

### Storage and flash ROMs
- Disks are ordinary image files on the SD card; the core writes only to the mounted file; the configuration flash is not touched and JTAG pins stay JTAG (build.sh checks device.cfg).
- tools/disks.py prepares disk images from software kits (RK05 pack 4872 sectors, units every 6144 sectors; RL02 20480 sectors).

### Build and tooling
- build.sh: builds from the pinned commit plus patches with Gowin, waits for load, fails on EX3638/missing files/bitstream > 913,408 bytes/JTAG pins not left alone; tools/check_menu.py (menu ROM image is well-formed XML, fits 2048 bytes, defaults are valid entries), tools/check_timing.py, tools/paths.py (violated paths of a Gowin report).

### Known limits
- Not run on a board.
- Upstream's own caveats stand: the branch is not a release; RM/RP loading and DECtape code are described by upstream as unstable/debug.
- The firmware menu launch exists only for RK05; RL, RM/RP and DECtape need a firmware change or the F12 menu (private README).

## Licence

pdp2011 is for personal, non-commercial use only, and includes DEC boot code.
See `LICENSE` in this folder. File headers take precedence.

## Getting it

Source only: no ready-made file here, because of those terms. Build it yourself.

Build (see [building](../../docs/building.md)):

    python3 shared/fetch.py pdp11
    cd cores/pdp11 && ./build.sh      # -> out/pdp11.bin
    mkdir -p "../../sdcard/PDP-11/disk"
    cp out/pdp11.bin "../../sdcard/PDP-11/boot.core"

## Your files

Disk images of the system you want to run.

Folder rules: [your files](../../docs/your-files.md).

## State

Never run on the board.
