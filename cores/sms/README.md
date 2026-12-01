# Master System and Game Gear

A port to the Tang Nano 20K with this repository's menu and system software.

## Where it comes from

| Origin | Commit |
|---|---|
| [Schmiddty/SMSTangNano20k](https://github.com/Schmiddty/SMSTangNano20k) | `5684d309f91f` |

All credit for the machine belongs to those projects and the work they build on.
The changes here fit it to a different menu and system software, so this copy is
maintained separately; report faults in it here, not upstream.

## Starting point and changes

Everything here is also in [`upstream-changes/`](upstream-changes/): `origin.txt` gives the full commit hash(es), the origin's licence and how we know the commit; the patches take the origin at that commit to this core (`delta`, `sms-since-5684d309f91f.patch`).

They are offered to the project's owner to take, in whole or part, under the same licence as this core.

Origin: the Nano 20K SMSTang fork (GPL-3.0 with unlicensed and non-commercial parts). Target here: Tang Nano 20K with the MiSTle FPGA Companion (Pico)
instead of the fork's PicoRV32 menu and its own SD-card core switching. This origin is handled additions-only (see origin.txt): "delta/<name>" are the
changes to origin files, "patch" is sms-since-5684d309f91f.patch with our own files under port/. Notes = the project's README, STATUS-type notes,
OVERNIGHT_REPORT, BOARD_DAY, and the ledger of 2026-11-28.

### Bug fixes
- NMI edge in the Z80 (t80.v) is looked for on enabled clocks only (it was every clock), so every register changes on the clock enable and the multicycle exception
  in sms.sdc is valid for every Z80 path [delta fpga__engine__t80__t80.v; port/sms.sdc].
- audiomix.v: a toggle register given a power-up value (stayed unknown for ever in simulation) [delta fpga__engine__audiomix.v].
- mcu_spi.v (C64Nano): spi_data_in_ready given a power-up value; spi_target / spi_in_cnt declared before use [delta C64Nano__src__misc__mcu_spi.v].
- jt89.v: clk_div and cen_16 declared before first use (strict Verilog tools) [delta fpga__engine__jt89__jt89.v].
- Not a fault of the origin: a Game Gear region header can make a .sms file start as Game Gear (finding with "Prince of Persia.sms" in the 2026-11-28 ledger); a system firmware patch
  (port/firmware/sms-system-per-launch.patch) picks Master System from the .sms file name at a launch. Written, "NOT applied, NOT compiled, never run" per its own header.

### Performance and timing (optimisations, clock, SDRAM, utilisation)
- Z80: syn_romstyle = "logic" on t80.v and t80_mcode.v keeps the decoder out of block RAM so that sms.sdc's two-clock exception covers every Z80 path
  [delta fpga__engine__t80__t80.v, t80_mcode.v].
- Console clock enables made from a 64.8 MHz system clock so that one console frame (342x262 pixels of 10 phases) takes exactly as long as one HDMI frame, i.e. frame lock, no tearing
  [port/rtl/sms_ce.sv header; README]. Picture 59.92 Hz locked.
- SDRAM arbitration written for the Companion: one channel shared by the console (priority) and the cartridge controller, with one byte cached per client and WAIT held [port/rtl/sms_memory.sv].
- build.tcl uses place and route option 2 since 2026-11-28: system clock reaches 68.8 MHz against 64.8 needed (option 1: 65.0, "thin") [port/build.tcl comment; README].
- Resource use in the notes (published build e3fcd690): 46 of 46 block RAM, CLS 9,122 of 10,368 (88 %), logic 13,260 (64 %); picture store 28 block RAMs [README "Fit"].
- Second VDP, second PSG, boot ROM, arcade decryption (MC8123, SEGASYS1) and Game Genie (CODES) removed from system.v as unused by this build [delta fpga__engine__system.v].

### Menu and Companion support (MiSTle FPGA Companion over SPI, F12 overlay, image mounting, settings, saves)
- Companion link, system control, input and card in rtl/companion_sms.v, sysctrl_sms.v, hid_sms.v; F12 overlay [port/rtl, port/config.xml].
- Menu: Cartridge, Game Gear, Save RAM, Settings (System Auto/SMS/Game Gear, Region Export/Japan, FM sound, Volume, Screen, Pads Normal/Swapped, Save settings), Write save RAM, Reset;
  settings kept in sms.ini [README "Menu"].
- One core for both consoles: drive 2 is always Game Gear; drive 0 is Game Gear when the header's "TMR SEGA" region is 5, 6 or 7, else Master System; the menu can force either [README].
- Cartridge (.sms .sg .bin .gg, up to 4 MB, 512-byte copier header skipped, padded to a power of two) read from the SD card into SDRAM by port/rtl/cart_ctrl.sv; replace/eject at any time.
- Save RAM (.sav, 32 KB) loaded on start, written back about 1 s after the game stops writing (at most 8 s after the first unsaved write), when the overlay opens and on request; only changed 512-byte pieces, never beyond the file [cart_ctrl.sv; README].
- sd_card.v gets an output saying a request of the core is still held, so a withdrawn request cannot deliver data to the next one [delta NanoMig__src__misc__sd_card.v].
- Blue / green / red picture colour: waiting for cartridge, loading, file unusable [README].

### Sound
- Optional enhanced audio: FM sound (YM2413) On/Off setting, default On, plus a volume setting; applies to the Game Gear too [config.xml; README]. The FM unit is the fork's (opll.v, not changed by us).
  Simulated only: Shinobi and Kenseiden write the FM unit as in MAME 0.289 with note likeness about 0.9; "not heard on the board" [README].
- Studies of a switchable "better sound" (echo/bass) exist as audio samples and fit arithmetic only; no RTL is shipped [notes README "stage 1"]. Nothing of it is in this core.

### Video
- Picture at 720p 59.92 Hz: Master System 256x192 (224, 240 lines) to 960x720, Game Gear 160x144 to 800x720 (5x), scaler, line buffer, status colours, overlay written for this project [port/rtl/sms_video.sv header].
- Screen setting (1280x720, 1024x600, 800x480) for displays that show only the top left of the frame; console released earlier in the small modes so the screen never reads unwritten rows
  [README "Screen size"; sms_video.sv]. Checked pixel for pixel in simulation (tb_video); built, not on the board per the notes; clk_sys margin thinner in that build.

### Input (controllers, keyboard)
- Two USB gamepads and keyboard through the Companion HID protocol [port/rtl/hid_sms.v]. Keyboard player 1: cursor keys, Z / left Ctrl / Space = button 1, X / left Alt = button 2, Enter / P = Pause/Start; player 2: WASD, G, H [README "Controls"].
- Pads normal/swapped setting [config.xml].

### Storage and flash ROMs
- Mappers as in the fork: Sega, Codemasters, Korean ($A000), Korean MSX 8 KB, detected from what the cartridge does [README]. Test cartridges (diagnostics, mappers) are generated by port/tools/make_testroms.py with the project's own Z80 assembler port/tools/z80asm.py.
- No VHDL in this build; the fork's older Verilog conversion lacks 93C46 EEPROM saves, newer mappers and save states [README].

### Build and tooling
- port/build.sh and build.tcl (Gowin; checks) ; tools/fetch_upstream.sh pins the three origins and checks tools/upstream.sha256; tools/check_timing.py, timing_paths.py, io_delays.py, try_pnr.sh for timing studies;
  make_config.py, check_config_rom.py (menu in the bitstream); make_deploy.sh; font8x8.py, sheet.py, ppm2png.py for pictures; sound_model.cpp and sound_clips.sh for the sound sample studies.

### Known limits
- Board status per notes: BOARD_DAY records "Sonic ... launched from the loader and 'is good' (user)" on the Master System; Game Gear and Screen-size and FM results from the board are not in these notes. The save code is not checked on a game that saves.
- Everything else is Gowin builds and simulation (Icarus, Verilator) of the whole core against MAME; sound not listened to; HDMI encoder, PLLs, card and SDRAM timing not simulated.
- NTSC only (59.92 Hz). No Game Genie, no second VDP/PSG (System E), no save states, no 93C46 EEPROM.
- Block RAM is fully used (46 of 46), which blocks adding more sound features without freeing some [README "Fit"].
- One uninterrupted full simulation run of the final sources was not done (tests passed in several invocations) [README].

## Licence

The fork is GPL-3.0, but includes video files without a licence and an FM sound core that forbids commercial use.
See `LICENSE` in this folder. File headers take precedence.

## Getting it

Source only: no ready-made file here, because of those parts. Build it yourself.

Build (see [building](../../docs/building.md)):

    python3 shared/fetch.py            # the shared SD card files
    cd cores/sms && ./build.sh         # fetches upstream/ the first time
    mkdir -p "../../sdcard/Master System" "../../sdcard/Game Gear"
    cp out/sms.bin "../../sdcard/Master System/boot.core"
    cp out/sms.bin "../../sdcard/Game Gear/boot.core"

## Your files

`.sms` in `Master System/disk/`, `.gg` in `Game Gear/disk/`. One core serves both folders.

Folder rules: [your files](../../docs/your-files.md).

## Optional enhanced audio

The F12 menu has **FM sound** on or off (on by default), and a volume setting. It applies to the Game Gear too.

## State

Tested on the board by the author: works.
