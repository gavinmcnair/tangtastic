# MSX2+

A port to the Tang Nano 20K with this repository's menu and system software.

## Where it comes from

| Origin | Commit |
|---|---|
| [RetroSilicon/MSXnano (branch standalone)](https://github.com/RetroSilicon/MSXnano) | `38eb7cdce4a2` |

All credit for the machine belongs to those projects and the work they build on.
The changes here fit it to a different menu and system software, so this copy is
maintained separately; report faults in it here, not upstream.

![MSX](../../docs/images/msx.png)

MSX BASIC 3.0 with Nextor BASIC 2.10 and two sums typed at the prompt, from an earlier simulation of the core's netlist (the core was later rebuilt). The simulation used the MSX ROMs; none is in this repository.

## Starting point and changes

Everything here is also in [`upstream-changes/`](upstream-changes/): `origin.txt` gives the full commit hash(es), the origin's licence and how we know the commit; the patch take the origin at that commit to this core (`msx-since-38eb7cdce4a2.patch`).

They are offered to the project's owner to take, in whole or part, under the same licence as this core.

Sources: the patch, cores/msx/README.md and the project notes README.md, project notes (2026-11-28). Those
notes say: "None has run on the board"; "sound, gamepads in a game, settings in a running machine, SD card and flash on real
hardware: untested". Everything marked "simulated" below was only run in Icarus/Verilator/MAME comparisons. (The this README
of the core states the author tested the core on the board; that is not detailed in the notes.)

### Bug fixes
- Disk path, three faults of our port found in simulation 2026-11-28 (tools/sd_adapter.v, made into fpga/top.v by make_rtl.py):
  with no image mounted a sector read waited for ever (now dropped; dropped on eject); the one-clock `image_mounted` strobe was used
  as a level (now latched); the sector buffer was read only while `outen` was high, so writes stored stale bytes (now read for the
  whole write). (README.md "The disk path")
- Declarations moved ahead of first use: eight signals Gowin warned about (EX3638), among them 16-bit `VrmDbi2` and 21-bit
  `megaram_addr`, are now declared first (fpga/top.v); build.sh fails on any EX3638.
- Joystick: PSG port A (register 14, I/O 0xA2) returned 0xFF (no joysticks); it now returns the gamepads (fpga/top.v, tools/psg_joy.v;
  decode simulated, 12 checks).
- Cartridge loader: lost one byte in eight when memory refresh was requested while writing; refresh now requested only while a sector is
  awaited (rtl cart_loader.v; README.md "Found by these runs and fixed", simulated).
- Super Lode Runner mapper answers at 8000-BFFFh only (upstream's MegaRAM also answers at 4000h, which restarts the game) (cart_loader.v).

### Performance and timing (optimisations, clock, SDRAM, utilisation)
- Timing constraints rewritten (fpga/tang20k.sdc): the origin's ~40 false/multicycle/max-delay paths removed (origin as built here:
  414 setup + 32 hold violations; the port without them: 3,894 setup); kept: the clock tree, two asynchronous clocks, SDRAM pins
  and two argued exceptions (SDRAM read data multicycle 2; inside-the-Z80 multicycle 2/hold 1). tools/check_exceptions.py fails the
  build if anything else is excepted. Result in the notes: 0 setup / 0 hold, `clock_54m` 58.8 MHz of 54 (margin moves with placement).
- Real timing faults fixed in source (README.md "Timing"): slot-setting latch -> clocked register (fpga/top.v); PSG envelope load
  made synchronous to remove combinational loops AG0100 (fpga/PSG_YM2149/YM2149.vhdl, same values up to one 37 ns cycle later);
  HDMI audio words change only at the falling edge of the audio clock and the divided clock leaves via its own register
  (v9958_top.v, clockdiv.v); HDMI serialiser reset from the pixel PLL lock only (v9958_top.v); CPU data-input select signals registered.
- SDRAM interface redone as in the project's PC Engine core: chip clock = clk_108m inverted through an ODDR, every command/address/
  mask/data/enable register alone behind its pad so Gowin puts it in the I/O cell (tools/iocheck.py: 116 of 116), one registered read
  sample, NOP and masks on unused cycles (fpga/src/memory.v, tools/sdram_*.{py,v}). Icarus model: passes at the pad-delay corners and
  fails with the wrong capture edge or an un-inverted clock. The notes say CAS latency 2 at 108 MHz and tRCD 18.5 ns are outside the
  data sheet as in the origin.
- Resources (notes, cart build): 13,175 of 20,736 logic (64%), 6,914 registers, 46 of 46 block RAM, 907,418 bytes.

### Menu and Companion support (MiSTle FPGA Companion over SPI, F12 overlay, image mounting, settings, saves)
- Companion link added: fpga/src/companion_msx.v (MiSTle `mcu_spi`, `hid`, our sysctrl_msx.v, `sd_card`), config.xml (menu XML:
  Disk/Cartridge selector, Mapper, Scanlines, Volume, mapper-RAM and MegaRAM slots, Reset; ids R A L P G C), settings saved to msx.ini.
  The origin's internal-BL616 pins, its sd_reader, uart and debug module are removed; pin file fpga/tang20k.cst for our pin set
  (m0s pins, IRQ pin 51, SD 80-85, HDMI, flash, LEDs, button S1).
- F12 overlay: `osd_u8g2` inserted between the VDP colour outputs and the HDMI encoder, its sync pulses placed to centre the
  256x128 window in the 720x480/576 picture (fpga/tn_vdp_v3_v9958/src/v9958_top.v).
- Disk images (`.dsk .img .hdd`) mount through the Companion's `sd_card` and replace upstream's `sd_reader`; Nextor sees the file as an SD
  card (CSD made up from the size); writes go into the image. Simulated: MSX-DOS boots, COPY writes a file into the image.
- Settings wiring (README.md table): scanlines, volume (arithmetic shift of PSG+SCC+OPLL), mapper-RAM/MegaRAM slot; wires checked,
  pictures/sound untested.

### Sound
- Volume setting Mute/25/50/100 % before the HDMI audio (fpga/top.v); untested per the notes. No enhanced audio mode.

### Video
- Overlay as above; Scanlines option wired to the VDP `scanlin_n`; standard 720x480/576 output, no scaler. Picture untested on the board.

### Input (controllers, keyboard)
- USB keyboard matrix kept from the origin, with right Ctrl also mapped to CTRL and left Alt = GRAPH, right Alt = CODE added (the origin had no GRAPH/CODE keys) (fpga/src/usb/usb_keyboard_msx.vhd); keyboard and two gamepads (d-pad, A/B =
  triggers 1/2) arrive through the Companion's `hid` (MiSTle keyboard vector indexed by USB usage code). Pads read as released while the
  overlay is open. Pads in a game untested.

### Storage and flash ROMs
- Nextor disk ROM read from flash rebased from 0x100000 to 0x500000-0x51FFFF (`ff_flash_addr` and top byte of `megarom_addr`,
  `8'b00001000` -> `8'b00101000`, fpga/top.v) to avoid another core's data in our flash map. Nothing in the notes shows the flash read on hardware.
- Cartridge files (`.rom .mx1 .mx2`): fpga/src/cart_loader.v holds the CPU after reset, reads the file through the disk buffer into
  MegaRAM (write-protected, slot 1), switches the disk ROM off (no flash needed), picks the mapper by counting `LD (nnnn),A` writes
  (fitted to 17 files; the notes say it agrees with MAME for all of them) or by the F12 Mapper setting. Mappers: Konami, Konami SCC,
  ASCII 8K, ASCII 16K, Super Lode Runner, none. Simulated (Verilator on the routed netlist): all 17 files load with no wrong byte; seven
  reach play, six more reach title/menu. 90 bench checks in Icarus (sim not shipped).

### Build and tooling
- build.sh: Gowin build with checks for EX3638, JTAG pins left as JTAG, timing (tools/check_timing.py), exceptions, SDRAM I/O-cell
  placement (tools/iocheck.py), ROM contents in the bitstream (tools/check_roms.py, check_config_rom.py), .fs->.bin converter compared with Gowin's.
- tools/make_rtl.py makes the seven patched HDL files from the origin with replacements that must each match exactly once.
- tools/netlist_sim.py rewrites Gowin's routed netlist for Verilator (whole-core simulation; the rewriter is not verified against the vendor model, per README.md).
- tools/cart_guess.py, dsk_autoexec.py, dsk_compare.py, make_blank_dsk.py, make_config.py, timing_paths.py: helpers.

### Known limits
- Tape, save and resume not done; one cartridge slot; no battery/serial memory in cartridges; SCC wave memory cannot be read back (origin);
  48 KB and 0000h-start plain cartridges not handled; no disk game tried; copy-protected or direct floppy-controller games will not run
  from an image; the clock_54m margin is small (1-9% across builds). Several settings changes reset the machine (README.md).

## Licence

GPL-3.0 upstream, which also carries Panasonic and Microsoft ROMs that its licence cannot cover.
See `LICENSE` in this folder. File headers take precedence.

## Getting it

Source only: no ready-made file here, because the built core contains those ROMs. Build it yourself.

Build (see [building](../../docs/building.md)):

    python3 shared/fetch.py msx
    cd cores/msx && ./build.sh
    mkdir -p "../../sdcard/MSX"
    cp out/msx.bin "../../sdcard/MSX/boot.core"

## Your files

`.rom`, `.mx2`, `.dsk` in `MSX/disk/`; the Nextor disk ROM in `MSX/flash_layout/nextor_wondertang_0x500000.bin` (the upstream project ships it).

Folder rules: [your files](../../docs/your-files.md).

## State

Tested on the board by the author: works.
