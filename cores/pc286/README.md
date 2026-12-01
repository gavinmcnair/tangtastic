# PC 286

A port to the Tang Nano 20K with this repository's menu and system software.

![PC 286](../../docs/images/pc286.png)

Picture: FreeDOS (GPL), in simulation.

## Where it comes from

| Origin | Commit |
|---|---|
| [carlosbravoa/286-on-tang-nano20k](https://github.com/carlosbravoa/286-on-tang-nano20k) | `25b778e6ec4c` |
| [aitorgomez-net/SPK286 (the processor)](https://github.com/aitorgomez-net/SPK286) | `f1e40898645e` |

All credit for the machine belongs to those projects and the work they build on.
The changes here fit it to a different menu and system software, so this copy is
maintained separately; report faults in it here, not upstream.

## Starting point and changes

Everything here is also in [`upstream-changes/`](upstream-changes/): `origin.txt` gives the full commit hash(es), the origin's licence and how we know the commit; the patch take the origin at that commit to this core (`pc286-since-25b778e6ec4c.patch`).

They are offered to the project's owner to take, in whole or part, under the same licence as this core.

Sources: the patch in this folder, cores/pc286/README.md and the project notes project notes,
README.md ("Changes against upstream"). "Simulation" means the Verilator/Icarus harness of the notes,
not the board.

### Bug fixes
- BIOS: INT 10h AH=05h (page select) works in planar modes 0Dh/0Eh/10h and `video.sv` takes a new planar/256-colour
  start address at the next frame; the BIOS leaves the VGA sequencer index at 2 after a mode set (bios/video.asm,
  rtl/video.sv; project notes 2026-11-28 evening). Written after Duke Nukem flickered on a board build. In simulation of the
  Duke Nukem demo the earlier build never wrote the start address and the fix does; not yet tried on the board.
- BIOS pauses on the Pause key (bios/keyboard.asm, `BD_KFLAGS2` bit 3; project notes 2026-11-27).

### Performance and timing (optimisations, clock, SDRAM, utilisation)
- Processor clock 24.3 MHz and SDRAM 48.6 MHz instead of 25.3 / 50.6 (rtl/board/plls.v). With the added companion
  modules the chip was 96% full and the processor reached only 25.6 MHz; at 24.3 it reached 26.18 MHz (project notes, README.md).
- Plane writes are posted: the processor continues while the memory takes the byte (rtl/sdram_bridge.sv, three lines).
  Measured in simulation: 9.9 clocks per byte of `rep stosb` in planar modes against 14.2 without (project notes 2026-11-28).
- The processor's reset is registered through a three-stage synchroniser (rtl/pc286_soc.sv `reset_s`); the notes say a flip-flop on the reset wire removed the then-slowest path (project notes 2026-11-26 22:04).
- Gowin options reduced to `use_sspi_as_gpio`; the JTAG pins stay JTAG (build.tcl); build.sh fails if the JTAG pins are freed.
- Resources of the deployed build: 18,565 logic, 9,908 of 10,368 slices (96%), 41 of 46 block RAMs, 0 setup/hold violations
  (README.md "Resources and timing"; Gowin worst case figures).

### Menu and Companion support (MiSTle FPGA Companion over SPI, F12 overlay, image mounting, settings, saves)
- Companion interface: `rtl/companion_pc.sv`, `rtl/sysctrl_pc.sv` (menu, settings, system control), `rtl/osd_pc.sv`
  (overlay on two clocks), `config.xml` (menu description; the notes say the Pico firmware's own parser accepts it in simulation).
- Disks are image files on the SD card, mounted by the menu: `rtl/vdisk.sv` replaces the SPI-to-SD port; BIOS `bios/disk.asm`
  rewritten to use it (floppy A:, B:, hard disks C:/D:; geometry from image size or partition table; fragmented images
  translated by the companion). Disk change on a running PC; a changed hard disk stays hidden until reset.
- Menu items: disk slots, Reset PC, "Start from" (A: or C: first, BIOS boot order), Volume, "Pad is" (Mouse/Joystick/Not used),
  Save settings (`/pc286.ini`) (README.md "Using it"; rtl/sysctrl_pc.sv, rtl/pc286_soc.sv).
- Board top: S1/S2 go to the Companion instead of resetting the PC; Companion interrupt on pin 51; LEDs 15-20 (rtl/pc286_top.sv).
- Serial USB PC link, its drive B: and debug serial text removed (patches against origin pc286_system/pc286_core; frees logic).

### Sound
- Volume control (Mute, Low, Normal, Loud) in the F12 menu (rtl/sysctrl_pc.sv). Checked in simulation with a Sound Blaster
  test: peaks 0, 4096, 16384, 32768 (README.md).

### Video
- Unchained 256-colour ("Mode Y", 200 lines): sequencer register 4 bit 3 off puts A0000h on the four planes (rtl/ega_planes.sv);
  the picture then uses start address, line length, panning and line compare (rtl/video.sv). BIOS sets chain-4 and line length 40
  at a mode set (origin wrote 20, unused until now). Simulated: tests sim/modex.py pass; Wolfenstein 3D itself was not run in
  simulation, and the notes record that it "played well" on the board (user report, project notes 2026-11-28).
- Data rotate (graphics controller register 3 bits 2-0), `ROTATE` parameter in rtl/ega_planes.sv, for some 16-colour games.
- BIOS boot message and "no disk" message (bios/bios.asm).

### Input (controllers, keyboard)
- `rtl/hid_pc.sv` replaces the CH9350 serial keyboard adapter: USB/Bluetooth keyboard, mouse and joysticks come from the Companion.
  Typematic repeat made in the core; keys held when the menu opens are released; Pause.
- Scroll Lock + F1 / F2 give F11 / F12 to DOS (F11, F12 belong to the system/menu).
- Pad as a mouse (default): directions move the pointer (faster after 0.4 s), A/B are buttons, Start/Y/X send Escape/F5/full stop.
- Game port 201h from up to two pads (`rtl/gameport.sv`).
- Simulation only: every key, game port, pad mouse and keys were tested with the harness's model of the companion, not real devices.

### Storage and flash ROMs
- The core uses no flash. Writes by DOS go into the image file on the card (simulated: 11,500 disk-unit checks, 14 scenarios, 41 checks).

### Build and tooling
- `tools/asm286.py`: an assembler for the BIOS (NASM was not available); compared with llvm-mc's disassembly on all BIOS instructions
  (`tools/check_asm.py`; 3,140 per README.md). `tools/check_rom.py`: proves BIOS/font/menu/key-table ROM contents are in the bitstream
  by inverting them and counting block-RAM bits (project notes). Gowin warns only on a missing memory file, so build.sh fails on it.
- `tools/prepare.py` assembles the build folder; `tools/fetch.sh` pins both origins by commit; `tools/mkdisks.py` builds FreeDOS disk images;
  `tools/deploy.sh`, `tools/gowin_slot.sh` build helpers; `build.sh` checks timing, JTAG pins and the bitstream.
- SPK286 built without the hardware task switch (as origin's own trimming); LOADALL kept because HIMEM.SYS needs it.

### Known limits
- From README.md "Limits": 96% of the chip used; CPU 4% slower than origin; 80286 only; no EMS, serial, parallel, MIDI, CD-ROM;
  Mode X / 400-line tweaks not supported (vertical timing registers are not read); the README says a start-address change takes effect at once rather than at the next retrace (written before the 2026-11-28 page-flip fix);
  Sound Blaster 8-bit only; no clock chip; images cannot grow; a hard disk changed while running needs Reset; digital joysticks only;
  a failed card write goes unnoticed. The Duke Nukem page-flip fix is not board tested.

## Licence

GPL-3.0-or-later; the processor is MIT.
See `LICENSE` in this folder. File headers take precedence.

## Getting it

In `release/tang-cores.tar.gz`; `server/make_folder.py` puts it in your folder.

Build (see [building](../../docs/building.md)):

    cd cores/pc286
    ./build.sh                 # clones upstream/ the first time
    mkdir -p "../../sdcard/PC 286"
    cp out/pc286.bin "../../sdcard/PC 286/boot.core"

## Your files

Hard disk images (`.hdd`, `.vhd`) and floppy images (`.img`) in `PC 286/disk/`. FreeDOS is a free system to put on one.

Folder rules: [your files](../../docs/your-files.md).

## State

Tested on the board by the author: works.

Known: one DOS game (Duke Nukem) flickered on an earlier build.
