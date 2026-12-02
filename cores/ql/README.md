# Sinclair QL

A port to the Tang Nano 20K with this repository's menu and system software.

![Sinclair QL](../../docs/images/ql.png)

Picture: Minerva and this project's demos, in simulation.

## Where it comes from

| Origin | Commit |
|---|---|
| [pR-0000/NanoQL v0.3.9](https://github.com/pR-0000/NanoQL) | `3f8e88c87844` |
| [MarcelKilgus/Minerva (a free QL ROM, put into the disk files, not into the core)](https://github.com/MarcelKilgus/Minerva) | `29e5365f6c03` |

All credit for the machine belongs to those projects and the work they build on.
The changes here fit it to a different menu and system software, so this copy is
maintained separately; report faults in it here, not upstream.

![Sinclair QL SuperBASIC](../../docs/images/ql-superbasic.png)

SuperBASIC with Minerva: a program of ours in the program window, its output (squares) in the red window and the command window below, from the whole core in simulation.

## Starting point and changes

Everything here is also in [`upstream-changes/`](upstream-changes/): `origin.txt` gives the full commit hash(es), the origin's licence and how we know the commit; the patch take the origin at that commit to this core (`ql-since-3f8e88c87844.patch`).

They are offered to the project's owner to take, in whole or part, under the same licence as this core.

Origin: pR-0000/NanoQL (GPL-3.0), which targets a Tang Nano 20K with a BL616 companion (PC link, screenshots, QSound, board buttons). Target here: the same board with the MiSTle FPGA Companion
(Pico) system software. "diff" = ql-since-3f8e88c87844.patch; our own files sit under port/. Notes = the project's README, INTEGRATION, BOARD_TEST and LICENCES files.

### Bug fixes
- A QL ROM (or IPC ROM) chosen while another file was being loaded was lost; a mount arriving during a load is now acted on [diff src/companion/ql_sd_rom_loader.sv, src/ipc/ql_ipc_rom_loader.sv; README].
- Video lines are requested two HDMI rows before they are first shown (line zero during the last-but-one blanking line); one row, as before, was not always enough when the picture starts at the left edge
  [diff src/ql_hdmi_window.sv].
- Reset and video settings are synchronised to the pixel clock; the HDMI encoder and the test raster both start from reset_pixel [diff src/ql_video_test.sv, src/nanoql_hdmi.sv; README].
- Caps Lock treated as an ordinary key (the QL ROM keeps that state itself) [diff src/companion/ql_companion_hid.sv].

### Performance and timing (optimisations, clock, SDRAM, utilisation)
- ZX8301: the write strobe and data are registers of the falling bus-clock edge, held for a cycle, so the rising edge takes the same value and the path gets a whole cycle; the half-cycle path missed timing
  [diff src/ql_zx8301.sv].
- HDMI audio: the sample changes only as clk_audio falls, half a period before the edge that takes it, and the audio clock phase is kept apart from the phase accumulator so the accumulator is not timed as
  logic fed by a clock; one argued timing exception in port/ql.sdc (clk_audio as a clock of its own) [diff src/ql_hdmi_audio.sv; port/ql.sdc].
- One clock merge that failed timing was removed [README]; clock groups for 48 MHz system, SDRAM, pixel/5x, 20 MHz SPI and audio in port/ql.sdc.
- Notes (this build): logic 14,603 of 20,736 (71 %), registers 5,992, CLS 85 %, block RAM 17 of 46; system clock needs 48.0 MHz reaches 64.4, pixel 74.25 reaches 77.6, no setup or hold violations.
  NanoQL's own figures per the notes: 81 % logic, 21 block RAMs, 48 MHz met at 50.9 [README].

### Menu and Companion support (MiSTle FPGA Companion over SPI, F12 overlay, image mounting, settings, saves)
- The BL616 link is replaced by this system's SPI link, system control, settings and drive slots [port/rtl/ql_core.sv, ql_sysctrl.sv, src/companion/ql_companion_osd.sv, port/config/ql.xml].
- Menu: Microdrive 1, Reset QL, System (RAM 128 / 640 / 896 KiB, CPU QL / 16 / 24 MHz, Drive speed Authentic / Turbo, Pause, QL ROM, IPC ROM, QL-SD image), Display (Screen, Video mode),
  Keys and pads (Keyboard QWERTY/AZERTY, QL ROM keys English/French, First pad), Save settings (/ql.ini) [port/config/ql.xml; INTEGRATION].
- Drive slots: 0 Microdrive (.mdv, read and write; or .ql = ROM + cartridge), 1 QL-SD image (.win/.qxl), 2 QL ROM, 3 IPC ROM; the SD requests are serialised across ROM, IPC, QL-SD and Microdrive
  [diff src/ql_sd_request_arbiter.sv].
- Boot status screen texts changed to this system ("SINCLAIR QL", "NO QL ROM LOADED", "START QL BASIC FROM THE LIST" ...) [diff src/ql_boot_status.sv].
- The QL writes into the mounted cartridge or image on the card [INTEGRATION].
- Removed from NanoQL: PC link and remote keyboard, screenshots, building a cartridge from a folder, QSound, board buttons and RGB LED, on-screen diagnostics [README].

### Sound
- HDMI audio kept; the 8049 second processor (keyboard and sound) is replaced by a stand-in in logic, with keyboard queue, key row, sound (beep) and serial reads answered as empty; sound timing is "from the usual figures, not measured"
  [port/rtl/ql_ipc_builtin.sv header]. With an IPC ROM file the T48 8049 runs that instead (not simulated here). No enhanced audio option; QSound removed.

### Video
- 1024x600 screen setting (picture kept inside the top-left 1024x600 for small displays) next to 1280x720; six video modes (60/50 Hz, Sharp / Large / Fit) [diff src/ql_hdmi_window.sv; config.xml].
  Picture window and line requests simulated for 12 mode and screen combinations [README].

### Input (controllers, keyboard)
- Gamepads act as the QL's two keyboard joysticks (CTL1: cursor keys and space; CTL2: F1 to F5 keys); A fire, B Enter, Select Escape; a setting swaps which pad is CTL1 [diff src/companion/ql_companion_hid.sv].
- Keyboard language settings (QWERTY / AZERTY, QL ROM keys) in the menu.

### Storage and flash ROMs
- No QL ROM is in the core. The ROM is a file on the card: either chosen as "QL ROM" (slot 2, wins), or the first 48 KiB of the Microdrive-slot file (a `.ql` = ROM + cartridge, or a ROM alone); read once at start, so changing cartridges does not restart
  the QL [port/rtl/ql_rom_source.sv header]. Our build puts the free Minerva 1.98a1 ROM (GPL-2.0, separate origin) in front of the demo files [port/tools/make_rom.py, deploy_minerva.txt].
- port/tools/mkmdv.py writes QL Microdrive cartridge images (QLAY layout, 174,930 bytes) holding the demo programs in port/software (Snake, colours, keys and a boot file) [file headers].

### Build and tooling
- port/build.sh with the source list in tools/sources.sh; checks for signals used before declaration (tools/check_declared.py), timing check (check_timing.py), config ROM check (check_config_rom.py),
  make_config.py (menu to ROM), make_patches.sh (rebuild patches per file), ppm2png.py, deploy licence texts.

### Known limits
- Hardware: the project notes say nothing has run on the board (the this README says tested by the author, no detail in the notes). The bitstream is "built, timing met; never loaded".
- Simulated (Verilator whole core, Icarus units): start from Demos.ql through Minerva, SuperBASIC, BEEP, SAVE, DIR (13 checks), pad loading Snake, 1024x600 picture, ROM source rules (17 checks).
  Not simulated: start from a bare ROM or plain .mdv on the whole core, the IPC ROM and T48 8049 (VHDL), QL-SD, FORMAT, LOAD of a saved program, PLLs, HDMI serialiser, real SD, SDRAM, keyboard, pads.
- A plain .mdv started from the list has no ROM until one is remembered in the menu (a system-software change to fetch the ROM is described, not written) [README "The QL ROM"].
- Not in NanoQL either: Gold Card, 4 MB, clock, second Microdrive, serial ports, mouse. NanoQL's own test benches were not run.

## Licence

GPL-3.0 (NanoQL and this port). Minerva is GPL-2.0.
See `LICENSE` in this folder. File headers take precedence.

## Getting it

In `release/tang-cores.tar.gz`; `server/make_folder.py` puts it in your folder. The ready-made core holds no QL ROM.

Build (see [building](../../docs/building.md)):

    python3 shared/fetch.py ql
    cd cores/ql && ./build.sh
    mkdir -p "../../sdcard/Sinclair QL"
    cp out/ql.bin "../../sdcard/Sinclair QL/boot.core"
    cp -R "deploy/Sinclair QL/disk" "../../sdcard/Sinclair QL/"   # Minerva and demos

## Your files

Disk files in `Sinclair QL/disk/`. The build makes a SuperBASIC entry and demo cartridges around Minerva, so you need a build (or your own QL ROM) before the machine does anything.

Folder rules: [your files](../../docs/your-files.md).

## State

Tested on the board by the author: works.
