# Mega Drive / Genesis

A port to the Tang Nano 20K with this repository's menu and system software.

![Mega Drive / Genesis](../../docs/images/megadrive.png)

Picture: this project's own test cartridge, in simulation.

## Where it comes from

| Origin | Commit |
|---|---|
| [shawnchivers/genthang (Gen Thang v1.9.7)](https://github.com/shawnchivers/genthang) | `4f7687282e2d` |
| [john3dc/mega20k (one sound file)](https://github.com/john3dc/mega20k) | `d7ec64133fa8` |

All credit for the machine belongs to those projects and the work they build on.
The changes here fit it to a different menu and system software, so this copy is
maintained separately; report faults in it here, not upstream.

## Starting point and changes

Everything here is also in [`upstream-changes/`](upstream-changes/): `origin.txt` gives the full commit hash(es), the origin's licence and how we know the commit; the patches take the origin at that commit to this core (`genesis-since-4f7687282e2d.patch`, `sd_card.v.delta`).

They are offered to the project's owner to take, in whole or part, under the same licence as this core.

Origin: shawnchivers/genthang (GPL-3.0). Target here: Tang Nano 20K with the MiSTle FPGA Companion (a Pico) instead of Gen Thang's PicoRV32 menu,
SPI flash, UART and DB9 pads. "diff" = genesis-since-4f7687282e2d.patch; our own files sit under port/ in it. Notes = the project's README, STATUS,
OVERNIGHT_REPORT and BOARD_DAY files.

### Bug fixes
- The J-Cart pad ports (0x38FFFE / 0x3FFFFE) are read as empty (lines high) unless pads are present, as a read of 0 would look like two more pads
  with every button held [diff src/system.sv, jcart_pad]. This is part of the J-Cart addition, not a repair of a Gen Thang fault.
- Declarations of T80_RESET_N, Z80_ZBUS_D, Z80_ZBUS_DTACK_N and genie_data moved above the instances that use them [diff src/system.sv]; the notes record
  zero EX3638 (used before declaration) warnings in the later builds.

### Performance and timing (optimisations, clock, SDRAM, utilisation)
- Gen Thang's seven-stage resampling audio mixer (1,600 registers) and unused low-pass filters replaced by the small mixer from john3dc/mega20k behind one pipeline
  register; the YM2612 register shadow (one block RAM) and the save-state logic removed [diff src/system.sv; README "Changes to upstream files"].
- Result recorded in the notes (build of 2026-11-28, Gowin 1.9.11.03): logic 18,480 of 20,736 (90 %) against 20,119 (98 %) for Gen Thang unchanged, block RAM 41 of 46 against 44,
  console clock 68.0 MHz (needs 54), pixel clock 90.9 (needs 74.25), no setup or hold violations; room is shared with the Companion interface, card controller and overlay.
- SDRAM controller: the menu CPU's port now takes a physical address and is used for loading cartridge, work RAM and save RAM; the separate ROM loader port is removed
  [diff src/memory/sdram_md20k.v].
- port/md.sdc: clocks for the 20K (54 MHz console, 27 MHz Z80/companion side, 371.25/74.25 HDMI, 20 MHz SPI), Gen Thang's two timing exceptions kept (clk_z80 to clk_sys, YM2612 phase increment).
- Frame lock to 60 Hz: console runs 54.000 MHz (0.6 % fast) and is halted about 0.4 % of the time to follow the screen [README "What it does" and "Known gaps"].

### Menu and Companion support (MiSTle FPGA Companion over SPI, F12 overlay, image mounting, settings, saves)
- Companion link, system control, settings, F12 overlay [port/rtl/md_companion.v, sysctrl_md.v, md_video.sv, port/config.xml]. Menu: Cartridge, Save file, Save game now,
  Controls (Players, Pad), Video+Sound (Screen, Scanlines, Blend, Volume), Sound+Sprites, System (Region, Autosave), Save settings, Console reset button, Reset game.
- Cartridge (.md .bin .gen, not interleaved, up to 4 MB) mounted by the Pico and moved from the SD card to SDRAM through a one-sector buffer; replaced at any time, also during a load;
  a file over 4 MB is refused [port/rtl/md_media.sv header; README].
- Save RAM (64 KB at 0x200000, .sav/.srm) loaded over a 0xFF-filled area, written back about 1 s after the game stops writing (at most 8 s after the first unsaved write), on F12 and on request;
  only changed 8 KB pieces, never past the file's end; a new cartridge never writes into the previous one's save [md_media.sv header; README test "detach"].
- sd_card.v (MiSTle NanoMig) gets an output core_pending saying a request of the core is still held [sd_card.v.delta].
- Background colour while no game runs shows state: blue waiting, green loading, red file refused [README].
- Settings kept in a megadrive.ini file [README].

### Sound
- Optional enhanced audio / F12 "Sound+Sprites": FM sound on or off and PSG sound on or off (both on by default), via ENABLE_FM / ENABLE_PSG of the mixer [port/rtl/md_machine.sv; config.xml].
  Whole-core simulation: FM off leaves PSG, PSG off leaves FM, both off silent (RMS figures in OVERNIGHT_REPORT); not listened to.
- Volume setting; 48 kHz stereo in the HDMI signal [README].
- The notes record the core as about 6 dB louder than MAME on steady test tones, same FM/PSG balance, and 0.6 % higher in pitch; no clipping seen [README "Known gaps"].

### Video
- 320x224 / 256x224 shown in a 4:3 window at 720p60; Screen setting (1280x720, 1024x768, 1024x600) for displays that show only the top left of the frame; scanlines; left-right blend [README; port/rtl/md_video.sv].
- Line ring and scaler rewritten: 8 block RAMs for the line ring instead of 12 [README "Resources and timing"].
- Sprite limit Normal or Raised (Gen Thang's high object limit as an F12 option, default Normal) [config.xml, md_machine.sv cfg_objhigh]. Simulation: Sonic 1 runs 1,200 frames; a visible benefit
  (less flicker) has not been shown [OVERNIGHT_REPORT].
- Region Auto / USA / Europe / Japan sets only the console version register (new IO_PAL input), the video stays 60 Hz [diff src/system.sv; README].

### Input (controllers, keyboard)
- Gamepads and keyboard through the Companion HID protocol [port/rtl/hid_md.v]. Players: 1 (every pad plays player 1), 2, or 4 (J-Cart); Pad: 3 or 6 buttons. Keyboard keys listed in README "Controls".
- Codemasters J-Cart pad ports (third and fourth player at 0x3FFFFE / 0x38FFFE) added in the bus [diff src/system.sv, JCART_PADS].

### Storage and flash ROMs
- Serial (I2C) memory of Codemasters cartridges (Micro Machines 2, Military, '96): 2 KB stored as the first 2 KB of the save file [port/rtl/md_i2c_eeprom.v; diff src/system.sv, I2C_CART].
  Recognised by serial number or by "DNLD" plus checksum, as MiSTer does [port/rtl/md_quirks.v]. Checked in simulation against MAME for the 1 KB parts; other serial EEPROM cartridges are not supported.
- Table of cartridges needing special handling, keyed by serial-number CRC, generated by port/tools/make_quirks.py into md_quirks.v (Gen Thang's table of 24 is built into the hardware per the notes).
- Gen Thang's save-state window (0x400000..), registers, level 7 hook, Z80 freeze are removed (no save states) [diff src/system.sv].

### Build and tooling
- port/build.sh and port/build.tcl: fail unless the configuration ROM is found in the bitstream, JTAG pins stay JTAG, fs_to_bin.py reproduces Gowin's .bin, and timing shows no violation.
- tools/fetch_upstream.sh fetches pinned sources and checks them against tools/upstream.sha256; tools/prepare.sh applies the patches to a copy; make_config.py, make_quirks.py, make_testrom.py (68000 test
  cartridge for the project), make_games.py (convert game dumps), make_keys.py (button scripts), check_timing.py, worst_paths.py, check_config_rom.py, collect_evidence.sh, make_deploy.sh.

### Known limits
- Hardware state per the notes: the build before the F12 additions was started from the menu on the board (BOARD_DAY, 2026-11-27) with no game result recorded in the core's notes; the current build
  (Sound+Sprites F12) is recorded as built and simulated only. The memory interface is unproven on the board.
- Simulated with whole-core Verilator runs against MAME on Sonic 1/2/3, Micro Machines 2 and '96 (first minute of each), 18 end-to-end tests and 135 pictures; sound only compared by notes, not listened to.
- 60 Hz only: Region Europe sets the version bit but timing stays NTSC.
- Console clock 54.000 MHz instead of 53.693 MHz. No .smd, no files over 4 MB, no SVP, Game Genie, multitap, mouse or light gun, no save states; SRAM above 64 KB is not saved.
- Serial memory support is Codemasters only; the serial memory always answers at once and is always 2 KB.
- Sonic 2 two-player split screen shows one field per frame.

## Licence

GPL-3.0, with BSD-licensed parts; upstream lists them in its THIRD_PARTY file.
See `LICENSE` in this folder. File headers take precedence.

## Getting it

In `release/tang-cores.tar.gz`; `server/make_folder.py` puts it in your folder.

Build (see [building](../../docs/building.md)):

    cd cores/genesis
    ./build.sh                 # fetches upstream/ the first time
    mkdir -p "../../sdcard/Mega Drive"
    cp out/md.bin "../../sdcard/Mega Drive/boot.core"

## Your files

`.md` and `.bin` cartridges in `Mega Drive/disk/`. Cartridges up to the core's size limit; battery saves are made on the card.

Folder rules: [your files](../../docs/your-files.md).

## Optional enhanced audio

The F12 menu, *Sound+Sprites*, has **FM sound** and **PSG sound**, each on or off (both on by default).

## State

Tested on the board by the author: works.
