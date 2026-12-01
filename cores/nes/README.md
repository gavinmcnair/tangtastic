# NES

A port to the Tang Nano 20K with this repository's menu and system software.

![NES](../../docs/images/nes.png)

Picture: this project's own test cartridge (`testroms/`), in simulation.

## Where it comes from

| Origin | Commit |
|---|---|
| [nand2mario/nestang](https://github.com/nand2mario/nestang) | `5b24a710b176` |

All credit for the machine belongs to those projects and the work they build on.
The changes here fit it to a different menu and system software, so this copy is
maintained separately; report faults in it here, not upstream.

## Starting point and changes

Everything here is also in [`upstream-changes/`](upstream-changes/): `origin.txt` gives the full commit hash(es), the origin's licence and how we know the commit; the patch take the origin at that commit to this core (`nes-since-5b24a710b176.patch`).

They are offered to the project's owner to take, in whole or part, under the same licence as this core.

Origin: nand2mario/nestang (GPL-3.0). Target here: Tang Nano 20K with a Raspberry Pi Pico running the
MiSTle FPGA Companion firmware. Sources for each statement are named in brackets; "diff" means
nes-since-5b24a710b176.patch. Files that are only ours are under port/ in the patch.

### Bug fixes
- MMC5 (mapper 5) was commented out upstream ("somehow this causes routing failures"), so Castlevania III
  never ran (black picture). The instance is enabled again [diff src/cart.sv]; in simulation the game then
  runs (title, password page, stage 1) and agrees with MAME in 35 of 40 compared pictures [project notes].
- MMC5 expansion RAM (1 KB) rewritten with a single write port so Gowin infers block RAM; as written upstream it
  became registers (27,143 logic cells against 20,736, error RP0006) [diff src/mappers/MMC5.sv; project notes].
  Per-frame picture hashes were identical over 900 frames in simulation.
- mmc5_audio / mmc5_data declared before first use, which otherwise would make 1-bit implicit wires in Gowin [diff src/cart.sv].
- Cheat engine is left out upstream but its outputs (genie_ovr, genie_data) were undriven; tied to 0 [diff src/nes.v].
- Mapper state returns to power-on on Reset and on a new cartridge (upstream kept the previous game's mapper registers):
  no mapper is selected during the first 32 of 64 reset clocks, the real mapper number is restored for the last 32
  [port/rtl/nes_system.v; notes README.md "Changes to upstream"]. Intended to let multi-cart ROMs return to their menu on Reset;
  the notes say this is not simulated as such.
- Mappers rewritten without constructs Icarus rejects (assignment patterns '{...}, duplicate declaration, "always begin");
  no change of behaviour intended [diff src/mappers/{MMC1,Sunsoft,VRC,generic,misc}.sv; notes README.md].

### Performance and timing (optimisations, clock, SDRAM, utilisation)
- TMDS encoder pipelined by one clock (stage 1 forms q_m, stage 2 balances) in all three channels [diff src/hdmi2/tmds_channel.sv].
  Reported pixel-clock limit 74.63 -> 109.65 MHz (needs 74.25) in the Gowin timing report; equivalent to upstream's
  encoder over 400,000 cycles in Icarus (output one clock later) [project notes]. Not run on the board per those notes.
- SDRAM controller: the RISC-V menu-processor port (bank 2) is replaced by a lowest-priority "DMA" port in the CPU/PPU slot,
  which reads and writes any address while the game runs, stands aside for refresh and the slot after one [diff src/sdram_nes.v].
- PLL lock brought out of gowin_pll_nes for the reset logic [diff src/pllr/gowin_pll_nes.v].
- port/nes.sdc: clocks for the 20K (27 MHz crystal, 371.25 MHz HDMI serial clock, 20 MHz companion SPI as asynchronous),
  with nestang's multicycle settings between console and SDRAM clocks.
- Notes record utilisation of the build of 2026-11-26: 11,509 logic of 20,736, 32 of 46 block RAM, both PLLs
  [notes: README.md "Result"; that build predates MMC5 and the pipelined encoder].

### Menu and Companion support (MiSTle FPGA Companion over SPI, F12 overlay, image mounting, settings, saves)
- Upstream's RISC-V menu processor, UART/USB host and controller modules are not used; replaced by the MiSTle Companion link
  (port/rtl/companion_nes.v, sysctrl_nes.v, hid_nes.v, osd_u8g2_xy.v, config.v) with the overlay opened by F12, board button S1 or
  Select+Start on pad 1 [port/rtl/nes_system.v, hid_nes.v].
- Overlay menu defined in port/config/nes.xml: Cartridge, Save file, Reset, Write save now, Settings (Screen, Region, A/B, X/Y turbo,
  Sel+Start, Autosave, Volume), Save settings (nes.ini).
- Cartridge (.nes) mounted by the Pico and read from the SD card by the core sector by sector (MiSTle sd_card.v), fed to nestang's
  GameLoader; mounts accepted at any time, including during a load [port/rtl/media.v].
- Battery saves: a .sav file in slot 1 (8 to 64 KB, raw cartridge RAM) is copied into cartridge RAM on start and written back when the
  overlay opens with changed RAM (Autosave), on "Write save now", and before another cartridge replaces one with unwritten saves;
  only sectors wholly inside the file are written; a save belongs to the first battery cartridge started after it was mounted
  [port/rtl/media.v header; notes README.md "Saves"].
- Side border colour shows the state: grey no cartridge, blue loading, black running, red load failed, green writing a save [diff src/nes2hdmi.sv].

### Sound
- Volume setting (Off, 25%, 50%, 100%) via the overlay [port/config/nes.xml, port/rtl/sysctrl_nes.v]. No enhanced audio option.
- Missing, not fixed: Sunsoft 5B expansion sound (mapper 69) is swept out of the Gowin netlist (present in upstream's build too)
  [project notes].

### Video
- Screen size setting for displays that show only the top left of the 1280x720 frame: 1280x720 (picture 960x720), 1024x768 (960x720),
  1024x600 (800x600), 800x480 (640x480) [diff src/nes2hdmi.sv, port/config/nes.xml]. At 1280x720 the output equals untouched nestang
  pixel for pixel; the four sizes were checked pixel by pixel in Icarus, not on a board [project notes].
- Start-up picture shown until a cartridge loads, generated by port/scripts/make_background.py.
- Region NTSC or PAL as a setting [port/config/nes.xml].

### Input (controllers, keyboard)
- Two gamepads and a keyboard come from the Pico through the Companion HID protocol [port/rtl/hid_nes.v]. Keyboard (player 1): cursor keys,
  X / left Ctrl = A, Z / left Alt = B, S / A = turbo A / B, Enter = Start, Space / right Shift = Select.
- A/B swap, X/Y turbo (nestang Autofire at 21.6 MHz), opposite directions ignored, inputs released when the overlay opens so nothing sticks
  [hid_nes.v header; nes_system.v].

### Storage and flash ROMs
- Cartridges and saves live on the SD card via the Companion; nothing in flash. Cartridge files 16 bytes to 4 MB [notes: README.md].

### Build and tooling
- Build driven by port/build.sh + port/build.tcl with Gowin: fails on a Gowin error, a missing memory file, a timing violation, or block RAM
  contents smaller than the configuration/start-up picture.
- port/scripts/check_memories.py (checks that the bitstream really holds the config and background memory, since Gowin only warns),
  check_timing.py, make_config.py (config.hex from nes.xml), make_background.py, fetch.sh/prepare_work.sh/make_patches.sh
  (pinned upstream fetch, patch set regeneration).
- Test cartridges written for the project (public domain CC0): port/testroms (own 6502 assembler, mapper 1/2/3/4/7 bank tests, MMC3 IRQ check).
- Pin and clock constraints for the Tang Nano 20K: port/nes.cst, port/nes.sdc.

### Known limits
- Hardware: the notes record Super Mario Bros. launched from the menu and working on the board (user report, 2026-11-26 build
  [board day notes]). The later build (Screen size, MMC5, pipelined HDMI encoder) is described as not run on the board in the
  overnight report; later board status is not in these notes.
- Everything else described (31+18 games against MAME, save handling, mount races) is from Verilator/Icarus simulation, not hardware.
  Sound was compared by loudness over time with MAME, not listened to.
- No light gun, Power Pad, microphone, Four Score, Famicom keyboard, cheats, save states or scanline/palette options.
- A failed card write while saving is not detected; the game keeps running while a save is written.
- Konami VRC1/2/3/4/6/7 and FDS stay switched off, as upstream. Console clock 21.6 MHz (0.6 % fast NTSC, 1.5 % fast PAL) as upstream.
- Two scanline-level differences against MAME (Double Dragon II/III status bar, Track Meet) are unresolved.

## Licence

GPL-3.0.
See `LICENSE` in this folder. File headers take precedence.

## Getting it

In `release/tang-cores.tar.gz`; `server/make_folder.py` puts it in your folder.

Build (see [building](../../docs/building.md)):

    cd cores/nes
    ./build.sh                 # fetches upstream/ the first time
    mkdir -p "../../sdcard/NES"
    cp out/nes.bin "../../sdcard/NES/boot.core"

## Your files

`.nes` files in `NES/disk/`. Battery saves are made on the card.

Folder rules: [your files](../../docs/your-files.md).

## State

Tested on the board by the author: works.
