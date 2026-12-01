# Game Boy and Game Boy Color

A port to the Tang Nano 20K with this repository's menu and system software.

![Game Boy and Game Boy Color](../../docs/images/gameboy.png)

Pictures: µCity by AntonioND (GPL-3.0) and Libbet and the Magic Floor by Damian Yerrick (zlib).

## Where it comes from

| Origin | Commit |
|---|---|
| [LakoMoor/open-pocket-gbc (the MiSTer Game Boy logic adapted to Gowin)](https://github.com/LakoMoor/open-pocket-gbc) | `865574cf0c5d` |

All credit for the machine belongs to those projects and the work they build on.
The changes here fit it to a different menu and system software, so this copy is
maintained separately; report faults in it here, not upstream.

## Starting point and changes

Everything here is also in [`upstream-changes/`](upstream-changes/): `origin.txt` gives the full commit hash(es), the origin's licence and how we know the commit; the patches take the origin at that commit to this core (`gb-since-865574cf0c5d.patch`, `sd_card.v.delta`).

They are offered to the project's owner to take, in whole or part, under the same licence as this core.

Origin: LakoMoor/open-pocket-gbc (GPL-3.0), which drives its own menu processor and is built with Yosys/nextpnr.
Target here: Tang Nano 20K, Gowin toolchain 1.9.11.03, MiSTle FPGA Companion on a Pico.
"diff" = gb-since-865574cf0c5d.patch; our own files sit under port/ in it. Notes are the project's
STATUS, OVERNIGHT_REPORT, SAVESTATE_FEASIBILITY and BOARD_DAY files.

### Bug fixes
- Declarations moved above their first use in 10 origin files (cart.v, gb.v, timer.v, video.v, memsys.sv, mappers.v, mbc1/2/3/5.v).
  Gowin silently turns names used before declaration into separate undriven nets (warning EX3638 only); in cart.v every mapper select
  (mbc1, mbc3, mbc5 ...) was affected, so such a build runs 32 KB cartridges only [diff rtl/gb/cart.v etc.; README "Changes to upstream files"].
- rocket.sv lookup table rewritten as a packed constant, as Icarus rejects the original [diff rtl/gb/mappers/rocket.sv].
- gb_rams.sv: write-through behaviour spelled out (q_a = wrote ? d_hold : q_mem). With the short form Gowin 1.9.11.03 never finishes
  "Running inference" on the whole core; tb_rams compares both on every clock [diff rtl/gb_port/gb_rams.sv]. Boot ROM path made relative to the source folder.
- Sound-unit and CPU netlists: tools/fix_netlist.py renames wires such as n123 that clash with Gowin's own names (error SP00018) [port/tools/fix_netlist.py].
- Not a core fault: a simulation SD-card model that was too small for 4 MB cartridges gave false card faults; fixed in the bench (not shipped) [notes OVERNIGHT_REPORT].

### Performance and timing (optimisations, clock, SDRAM, utilisation)
- TMDS channel encoder replaced by a three-stage pipeline with the same symbols two pixel clocks later; the original reaches about 50 MHz in Gowin,
  720p needs 74.25 [diff rtl/hdmi/tmds_channel.sv; bench tb_tmds compared symbol for symbol, 299,989 clocks, in Icarus].
- "Extra sprites" option (more than ten sprites per line) replaced by a stub, since the core never enables it and its six internal tri-state stores
  held up Gowin synthesis [diff rtl/gb/sprites_extra.v, rtl/gb/sprites_extra_store.v deleted].
- One timing exception in port/gb.sdc and port/gb480.sdc: two periods allowed from the LCD control register (falling edge) to the CPU temporary
  address register (rising edge); argued from the clock enables by reading ce_gen.sv and the CPU netlist, not proven by a tool [notes STATUS, OVERNIGHT_REPORT].
- Machine clock 33.75 MHz (clk_sys / 8 = 4.219 MHz, 0.6 % fast); HDMI 74.25 / 371.25 MHz from 27 MHz via two PLLs [port/rtl/pll.v, gb_soc.sv header].
- SDRAM map (8 MB): ROM at 0x000000 (up to 7.5 MB), cartridge RAM 0x780000, three framebuffers 0x7C0000 [gb_soc.sv header].
- Build result in the notes (2026-11-26): 14140 of 20736 logic, 37 of 46 block RAM, 0 setup/hold violations, clk_sys 37.0 MHz against 33.75 needed [project notes].
- A 720x480 variant (gb480.sdc, "./build.sh --480") as a fallback build [port/build.sh, README].

### Menu and Companion support (MiSTle FPGA Companion over SPI, F12 overlay, image mounting, settings, saves)
- Upstream's menu processor, LCD, controller and flash storage are replaced by the Companion link (MiSTle mcu_spi / sd_card) and a hardware
  cartridge loader [port/rtl/gb_soc.sv, gb_loader.sv, sysctrl_gb.v, osd_overlay.v, port/config.xml].
- F12 menu (also board button S2, or Select+Start held for 1 s with "Pad menu"): Cartridge, Save file, Save game now, Video (Screen, Colours, GBC LCD, Filter),
  System (Model Auto/GB/GBC, Boot logo Full/Fast, Autosave, Menu pauses, A/B, Pad menu, Volume), Save settings, Reset game [port/config.xml].
- Loader: .gb/.gbc mounted by the Pico is copied from the SD card into SDRAM with the machine held in reset, cartridge RAM cleared to FF, and
  the header of every 16 KB bank fed to the cartridge module, which finds mapper, RAM and ROM size [port/rtl/gb_loader.sv header].
- Battery saves as raw .sav (drive 1): loaded on mount; written 2 s after the game stops writing (at most 30 s), on opening the menu, and on request.
  A save belongs to the cartridge present when it was mounted, is used only if the file is at least the RAM size, and a write stops when drive 1 changes
  [gb_loader.sv header; README].
- sd_card.v (MiSTle NanoMig) gets an output core_active so the loader knows when a withdrawn request is really gone [sd_card.v.delta].
- The game pauses while the menu is open (setting) [config.xml, README].

### Sound
- HDMI audio, 48 kHz stereo, with a volume setting (Mute, 25, 50, 75, 100 %) [README, config.xml]. No enhanced-audio option.
- Notes say sound was only counted as register changes in simulation and never listened to [OVERNIGHT_REPORT "Still weak"].

### Video
- 160x144 picture scaled into the 1280x720 frame, with a Screen setting for displays that show only the top left of the signal: 1280x720 (5x),
  1024x768 (5x), 1024x600 (4x), 800x480 (3x) [port/rtl/gb_video.sv header].
- Five grey-game palettes (Grey, Green, Pocket, Light, Amber), GBC LCD colour correction on/off, Sharp / Grid / Lines filters, status messages while no game runs
  [config.xml, gb_video.sv]. Checked pixel for pixel on whole frames in Icarus (tb_video) [project notes].
- Triple buffer; the machine makes 60.07 pictures a second, HDMI shows 60.00: about one picture in 13 s is dropped, no tearing [README].

### Input (controllers, keyboard)
- USB gamepads and keyboard through the Companion HID protocol [port/rtl/hid_gb.v]. Keyboard: cursor keys, X = A, Z = B, Enter = Start,
  right Shift / Backspace / Space = Select. A/B swap setting [README "Controls"].

### Storage and flash ROMs
- Cartridges up to 7.5 MB from the SD card; no boot ROM of the user's is needed: the SameBoy MIT boot ROMs (already in origin) are used, with a "Boot logo Full/Fast" choice [README].
- Mappers in the build: ROM only, MBC1, MBC2, MBC3, MBC5 (rumble variants decode); MBC1M, HuC1, HuC3 built but never simulated; MBC6, MBC7, MMM01, camera,
  TAMA5, Sachen, Rocket etc. compiled out as upstream does [README; OVERNIGHT_REPORT].

### Build and tooling
- port/build.sh and port/build.tcl for Gowin; checks: Gowin errors and missing memory files, signals used before declaration (tools/decl_order.py),
  block RAM contents of config/text/boot ROM (tools/check_bitstream.py), timing paths (tools/check_timing.py), and reproduction of Gowin's own .bin.
- tools/prepare.sh assembles one source folder from the pinned upstream files (vendor/files.txt, MANIFEST.sha256 checksums), the patches and our files;
  tools/fetch_upstream.sh refetches from the pinned commits; tools/make_config.py, make_text.py build the memory files; tools/gowin_slot.sh shares Gowin build slots.

### Known limits
- The notes (STATUS, 2026-11-26) say nothing had run on a board; BOARD_DAY later records Tetris launched from the menu and "plays perfectly" (user) and a Zelda save file
  written and read back after opening the menu. Colour on a real colour game, sound, and in-game saving by a game's own code are not reported tested on the board.
- Simulation (Verilator, whole core, real boot ROM, about 900 pictures each) reached title screens or further with five commercial and two homebrew games (2026-11-26) and twelve more commercial games overnight (2026-11-28);
  judged by eye only (no reference emulator: boot ROM sets not available) [OVERNIGHT_REPORT].
- MBC3 real-time clock is not kept (restarts at zero); no save states (design note only, SAVESTATE_FEASIBILITY), link cable, SGB, printer, tilt.
- PLLs, HDMI timing, serializers and SDRAM electrical timing are not simulated [STATUS "Not established"].
- Machine runs 0.6 % fast. VHDL CPU/sound netlists (GHDL output from origin) were not compared with the VHDL sources.

## Licence

GPL-3.0, with SameBoy boot ROMs under the MIT licence. Texts in `licences/`.
See `LICENSE` in this folder. File headers take precedence.

## Getting it

In `release/tang-cores.tar.gz`; `server/make_folder.py` puts it in your folder.

Build (see [building](../../docs/building.md)):

    cd cores/gb
    ./build.sh                 # fetches vendor/ the first time
    mkdir -p "../../sdcard/Game Boy"
    cp out/gameboy.bin "../../sdcard/Game Boy/boot.core"

## Your files

`.gb` and `.gbc` in `Game Boy/disk/`. No boot ROM of yours is needed. Saves are made on the card.

Folder rules: [your files](../../docs/your-files.md).

## State

Tested on the board by the author: works.
