# The menu

The core the Tang starts with. It lists the systems and games your server and card
hold, starts them, and holds the settings: screen size, Wi-Fi, server, Bluetooth.
A small RISC-V processor (PicoRV32) draws it and plays optional music; the system
software on the Pico fetches the files and loads the cores.

![Systems](../../docs/images/menu-systems.png)
![A system's folder](../../docs/images/menu-folder.png)

Left alone it shows one of its visualisations:

![Visualisations](../../docs/images/menu-visuals.png)

These pictures are drawn on a computer from the menu's own program, with a server
folder holding only free software.

## Origin

Written for this project. It speaks the MiSTle FPGA Companion's link
([MiSTle-Dev](https://github.com/MiSTle-Dev)) and uses:

| Part | From |
|---|---|
| processor | [YosysHQ/picorv32](https://github.com/YosysHQ/picorv32) (ISC), `deps/picorv32` |
| HDMI | [hdl-util/hdmi](https://github.com/hdl-util/hdmi) (MIT or Apache-2.0), `hdmi/` |
| SPI, SD card and overlay modules | [MiSTle-Dev/NanoMig](https://github.com/MiSTle-Dev/NanoMig) and [MiSTeryNano](https://github.com/MiSTle-Dev/MiSTeryNano), as submodules |

## Build

    git submodule update --init --depth 1
    python3 shared/fetch.py
    cd cores/loader && ./build.sh        # -> out/loader.bin and out/loader.sum
    mkdir -p ../../sdcard
    cp out/loader.bin out/loader.sum ../../sdcard/

Needs Gowin, Python 3, and clang and lld for RISC-V ([building](../../docs/building.md)).

## Starting point and changes

Everything here is also in [`upstream-changes/`](upstream-changes/): `origin.txt` gives the full commit hash(es), the origin's licence and how we know the commit; the patches take the origin at that commit to this core (`loader-misterynano-since-6c641e48691e.delta`, `loader-nanomig-since-55628ba7a0ad.delta`).

The origin has no licence that lets us republish its text, so the patch holds only our own lines in the `delta` format (read by `apply_delta.py`; run it on a fresh checkout of the origin), not a diff that plain `git apply` reads.

They are offered to the project's owner to take, in whole or part, under the same licence as this core.

There is no single origin to compare with: the menu core is written for this project around MiSTle's SPI and SD-card modules and Yosys's PicoRV32. Modified origin modules have deltas (see origin.txt); everything else below is new.
Sources: development README.md (2026-11-25..28), DESIGN.md (2026-11-30..12-01), the shipped rtl/ and fw/ headers. Board status as the notes record it: the menu is "in daily use on the board" (this README); items below say where the notes say otherwise.

### Bug fixes (in the modified MiSTle modules)
- rtl/sd_rw.v: sectors written one after another go out as one multiple-block write (CMD25, left open, stopped with CMD12 on any other request or after STREAM_IDLE clocks) instead of single blocks (CMD24), which cards store much faster; a block refused in an open write stops it first (header of rtl/sd_rw.v; delta loader-nanomig-*). NanoMig's own WBUSY_TMO / REINIT_ON_WERR parameters are upstream's, not ours.
- build.tcl comment: MiSTeryNano's older card driver gives up on a write after 80 ms and then never answers again, which stalled game downloads; the menu uses NanoMig's sd_card/sd_rw instead.
- Gowin 1.9.11.03 merged a multiplier and its sum into one MULTADDALU18X18 block and built it wrongly (music played noise, and 12 % of kaleidoscope pixels were wrong) while source simulation passed; fixed with `syn_preserve` on the product register and checked by building the part alone and simulating that netlist (sim/netlist.sh, netlist_visuals.sh) (DESIGN.md section 10).

### Performance and timing
- rtl/sdram_slow.v: 8 MB SDRAM accessed one word per 16 clocks at 37.125 MHz (half the pixel clock) from registers, no PLL phase, for timing margin; GPL-2.0-or-later after zx81/rtl/sdram32.v. Marked "still unproven on the board" in DESIGN.md section 5.
- build.tcl placement/route options set for timing; pixel clock reaches 75.7-96.8 MHz in the recorded builds (74.25 needed), logic 36-73 %, block RAM 44-46 of 46 depending on the build (DESIGN.md sections 8 and 12). The menu program is built for size (61,440 byte limit).
- Menu text memory is written only where a cell changed (fw/menu.c show()), so no flicker; "tested on the Mac and in simulation, not yet seen on the board" (README.md).

### Menu and Companion support
- 720p text menu: 80x36 cells, 16x16 doubled font, selection bar sliding between rows (rtl/text_video.v, rtl/video.v); PicoRV32 SoC with 64 KB program memory (rtl/cpu_system.v, soc.v, fw/*.c, about 3,700 lines of C in fw/).
- Companion link over SPI: target 0 system control cut down for the loader (rtl/sysctrl_loader.v), target 1 joystick and keyboard input (rtl/hid_loader.v), F12 overlay passed through (rtl/video.v), target 4 music table.
- Menu data comes from a 32 KB file the Companion makes (`/_loader.dat`, mounted as drive A) via rtl/sd_client.v and rtl/sector_ring.v; each folder is one scrolling list, games marked ON CARD or NETWORK, two-disk games listed once, `!` pinned entries, "remember my place" and settings in sector 61 of that file (README.md).
- Settings screens: screen size (Auto from EDID, 1280x720, 1024x768, 1024x600, 800x480; the one 1024x600 display tried did not answer EDID, README.md), board/network, Bluetooth, core-load log, firmware update. Several pages are drawn by the Companion firmware as text lines and actions, so they change without a new menu bitstream. Those pages, Wi-Fi password entry and Bluetooth pairing are firmware (outside this core); Wi-Fi password typing was "on the board as menu 13, not yet reported" (DESIGN.md).
- Status feedback: COMPANION NOT ANSWERING detected by counting frames since the SPI bus was last used (README.md, replaced later by the scrollers).
- Flash writing for cores that expect ROMs at fixed flash addresses (rtl/flash.v; fw): asks first, needs fire or Enter held two seconds, erases 64 KB blocks, programs and reads back; never touches below 0x100000 where the start-up core lives. The notes record one successful 64 KB write and launch on the board (README.md, 2026-11-25).
- Self-update support: release as loader.bin plus loader.sum; written only if the build number is higher (tools/release.py, README.md).
- Self-test hooks: AUTOTEST build flags make the menu start a named game by itself; tools/board.py (not shipped) loads over the network.

### Sound (including optional enhanced audio)
- Menu music played by the core itself (rtl/music_player.v, rtl/qoa_decoder.v): `.qoa` files read directly from the SD card by absolute sector numbers (table of up to 19 extents per track given once by the Companion over SPI target 4), 4 MB ring in SDRAM, 48 kHz stereo to the HDMI encoder (rtl/av_out.sv); shuffle, previous/next, pause, off; failure messages. Music is optional.
- QOA decoder: 44 made-up edge files bit-exact and all 20 real tracks (125,319,840 stereo frames) bit-exact in Verilator against the specification (DESIGN.md section 10). Measured against 16-bit renders: median SNR 40.7 dB (worst 25.0) versus 34.3 for IMA ADPCM at 81 % of its size. First board run: plays "with a slight distortion at times, cause not found" (DESIGN.md section 12).
- rtl/spectrum.v: eight-band loudness for the visualisations.

### Video
- Eight visualisations drawn without a frame buffer, in the middle of the screen when idle (rtl/visuals.v, vis_*.v): copper bars, stars with equaliser, plasma, oscilloscope, kaleidoscope, ridges, twister, plane of balls (equaliser/scope/ridges follow the sound); ball positions are worked out by the menu program (fw/balls.c) with a small multiplier (rtl/core_mul.v). Two scrollers in large letters, top and bottom (rtl/scroller.v). Checked line by line against a C model (sim/scroller.sh); the notes say the user saw the visuals on the board and found them good; trigger buttons and the ball loop not yet reported.
- HDMI: hdl-util encoder at 720p60 with audio (rtl/av_out.sv, tmds_*.v); plain DVI when audio off.

### Input
- Keyboard and joystick navigation with held-key repeat speeding up after 1.5 s; pad shoulders/keys for music; V and pad triggers to change visualisation (triggers seen only in simulation) (README.md, DESIGN.md section 6).

### Storage and flash ROMs
- See flash writing above. Own card access (rtl/sd_client.v) and sd_card_audio.v arbitration: a drive request goes first, then the Companion's own, then the player's, the player only while the card is idle.

### Build and tooling
- build.sh: simulate, build with Gowin, check bitstream (tools/check_bitstream.py, check_timing.py), BUILD_NUMBER; tools: bin2hex.py, make_font.py, make_config.py, sim_copy.py, release.py. Simulation benches (Icarus, Verilator: menu 855-904 checks, whole-core co-simulation with the real menu program) are in the working tree, not in the export.

### Known limits
- SDRAM timing at 37.125 MHz and the SDRAM test image: "skipped" on the board in the first run (DESIGN.md section 12).
- Music distortion cause not found; Wi-Fi password entry, Bluetooth LE pads, some pages unreported or untried at the time of the notes.
- Without a server the menu shows only what is on the card; cores still come from the server.
- Program memory nearly full (61,440 bytes).

## Licence

The files written for this project are under the Zero-Clause BSD licence
(`LICENSE`) unless a header says otherwise. The built menu includes SD card code
that is GPL-3.0 in origin, so pass the **built** menu on under GPL-3.0 with this
source. The MiSTle modules it is built with carry no licence file in their
repositories; they are not copied here. The menu's changes to two of them are
kept as the new lines only (`*.delta`) and applied by `shared/fetch.py`.

## State

In daily use on the board.
