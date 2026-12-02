# BBC Micro

A port to the Tang Nano 20K with this repository's menu and system software.

## Where it comes from

| Origin | Commit |
|---|---|
| [hoglet67/BeebFpga](https://github.com/hoglet67/BeebFpga) | `9b73fea2c7b2` |

All credit for the machine belongs to those projects and the work they build on.
The changes here fit it to a different menu and system software, so this copy is
maintained separately; report faults in it here, not upstream.

![BBC Micro](../../docs/images/bbc.png)

BBC BASIC in MODE 1 with a short program of ours. The picture is drawn from the simulated machine's memory by the core's own `tools/screen.py`, not from the core's video output. The simulation used the BBC operating system and BASIC ROMs; none is in this repository.

## Starting point and changes

Everything here is also in [`upstream-changes/`](upstream-changes/): `origin.txt` gives the full commit hash(es), the origin's licence and how we know the commit; the patch take the origin at that commit to this core (`bbc-since-9b73fea2c7b2.patch`).

The origin has no licence that lets us republish its text, so the patch holds only our own lines in the `delta` format (read by `apply_delta.py`; run it on a fresh checkout of the origin), not a diff that plain `git apply` reads.

They are offered to the project's owner to take, in whole or part, under the same licence as this core.

Context: the origin's Tang Nano 20K target (src/gowin/tang20k) boots from its own multiboot flash and a PS/2/SD-card socket; this port runs the
unchanged BBC core under our MiSTle Companion. Sources: the patch, cores/bbc/README.md, and the project notes README.md, project notes (to 2026-11-29). The notes record: the build of 2026-11-26 ran on a board (game disc played, 576p50 accepted); the published build
03b90b1d of 2026-11-28 (with ROM files) was reported working; the better sound, the speech fix and the 2nd processor menu setting had not been run
on a board when the notes were written. Everything else listed as simulation is simulation (Icarus; Verilator on Gowin's routed netlist, no timing).

### Bug fixes
- TMS5220 speech chip: when the 16-byte buffer was full the origin held READY off but never took the byte, so it was lost (software sending as
  fast as the chip accepts, e.g. an OSBYTE 159 loop, was broken and short). Fixed in src/common/TMS5220.vhd (patches/tms5220-full-fifo.patch).
  In the whole-core bench: fed fast, 384 ms as MAME instead of 295 ms of broken audio; the paced result is sample for sample unchanged.
- Timing: the 25 longest paths (speech-chip registers to its multipliers, enabled only 5 times in 384 clocks) are excepted in bbc.sdc after the enable was
  read in the RTL and checked on the built netlist (tools/check_speech_enable.py); margin was 1.2 ns.
- Overlay needs sync even when the machine is held or has no ROMs: the frame then runs free (red screen = no ROMs in flash) (port/rtl/bbc_video.v).
- SDRAM refresh: the origin refreshes only by using it; with the Companion holding the machine in reset the controller's own refresh runs (port/rtl/bbc_mem.vhd, bbc_control.v).
- Card safety: every sector request of the Companion's card module is bounds checked (a block beyond the end of a mounted file otherwise ran into the next file) (port/rtl/bbc_mmc.v).

### Performance and timing (optimisations, clock, SDRAM, utilisation)
- Clocks: both PLLs run from the 27 MHz crystal (96/48 MHz and 135/27 MHz) instead of the board's MS5351 clock generator, which needs the BL616 console to program (port/rtl/bbc_tang_top.vhd).
- bbc.sdc: the clocks made by the PLLs, SPI clock and asynchronous groups; upstream's own multicycle exceptions kept, plus the speech one above.
- Resources (notes): published build 03b90b1d 15,542 logic (75%), 19 block RAM; candidate with better sound 17,834 logic (86%), 43 of 46 block RAM, 9,782 of 10,368 CLS
  (95%). 48 MHz machine clock reached 52.9 MHz (needs 48). 0 setup / 0 hold violations. Origin's Beeb build: 13,628 logic, 16 block RAM.
- build.sh: Gowin build, grep for errors / missing files, timing check (tools/check_timing.py), .fs -> .bin compared with Gowin's.

### Menu and Companion support (MiSTle FPGA Companion over SPI, F12 overlay, image mounting, settings, saves)
- Companion interface: port/rtl/bbc_sysctrl.v (system control and menu values), bbc_hid.v (keys and gamepads), bbc_io.v (glue in the 48 MHz clock), config.xml (menu in the bitstream).
- F12 menu (README.md): Drive 0 (`.ssd .dsd .mmb`, card images `.img .vhd`), Drive 1, Boot disc, Break, Power cycle, Auto boot, 2nd processor, disc writes allowed/protected,
  disc sides Auto/SSD/DSD, Reload ROMs, ROMs, Joystick, Picture and sound, Save settings (`bbcmicro.ini`, drives included).
- Disc images: port/rtl/bbc_mmc.v is a pretend SD card that the unchanged MMFS ROM talks to through its memory-mapped SPI port; it answers the SPI SD commands MMFS 1.61 uses,
  moves blocks through the Companion's `sd_card` and makes an MMB around floppy images, so `.ssd`/`.dsd` files mount directly (replaces the origin's SD-card socket / MMFS card). Simulated:
  reads and writes to a card model, fragmented files, `.ssd/.dsd/.mmb`, write protect, disc change, BREAK mid transfer (Icarus); a failed card write is not reported (`sd_card`).
- Auto boot: SHIFT is held out of reset whenever drive 0 holds a file (launch from the loader, remembered drive, power cycle) (bbc_control.v / bbc_io.v).
- Choose ROMs from the card (port/rtl/bbc_rom_files.v): ROM D, C, B, A (sideways slots 13..10), ROM F (BASIC) and the OS ROM, 16 KB files put over the flash ROMs
  (8 KB files appear twice); removing the file restores the flash ROM. Simulated: ROM D, ROM F and the OS ROM, eject, 256 KB compared each time.
- Second processor: `2nd processor` menu setting (6502 on the Tube, restarts the machine); notes: Elite's Tube version stops at a black screen with the flash ROM set (RAM Master utility in
  slot 14), the same in MAME; port/tools/tube_boot_disc.py makes a disc copy that works round it in the whole-core bench.

### Sound (including optional enhanced audio)
- F12 Sound: Original (default, the core's output bit for bit), Clean, Wide, Hollow, Echo, Bass (port/rtl/bbc_sound.v, bbc_sound_out.v, tables sound_*.hex/.mem made by tools/sound_ucode.py;
  src/common/sn76489.vhd gets a `regs_o` output (periods, levels, noise) and bbc_micro_core.vhd passes it out as `psg_regs` and takes a `psg_mute` input that leaves the chip out of the mix). A small sequenced engine (one multiplier, one adder) runs per 48 kHz sample.
  Loudness fixed ~8 dB above Original; soft limit. Notes: the candidate has not been heard on a board; model clips were picked by the user.
- Sound path checked 2026-11-28 in the whole-core bench against MAME `bbcb` (SN76489 pitches to 0.1 Hz, 16 volume steps, noise modes), decoding the audio out of the HDMI data islands
  (48 kHz, N 6144, CTS 27000, no packet or checksum error) (tools/sound_clips.sh, sound_capture.sh, sound_model.cpp).
- Speech fix (above). Volume setting on all modes.

### Video
- 576p50 HDMI with the origin's frame timing (clock for clock equal to the origin's HDMI block, per notes), but built from the core's VGA output so the F12 overlay can be mixed in
  (port/rtl/bbc_video.v; the core is built with `UseOrigKeyboard` and VGA output). Auto, 4:3, 16:9 or DVI (no sound) settings.
- No other video change; HDMI is 576p50 only.

### Input (controllers, keyboard)
- USB keyboard through the Companion (port/rtl/bbc_keyboard.v) feeding the core's "original keyboard" pins; matrix from the origin's keyboard.vhd; F11 = BREAK, F12 = overlay.
  All 128 USB codes compared in simulation with a table generated from the origin's PS/2 decoder and the Pico's USB table (tools/keymap_expect.py).
- Gamepads (port/rtl/bbc_joystick.v): Digital, Analogue (stick to the ADC), or Keys (`Z X : /` with RETURN and SPACE), players swappable.

### Storage and flash ROMs
- ROMs read from flash at 0x600000 (256 KB, `beeb_mmfs_0x600000.rom`, made by the origin's own make_rom_image_tangnano.sh; the origin uses 0x500000) (port/rtl/bbc_rom_loader.v, tools/make_roms.sh).
- bbc_rom_loader.v replaces the origin's bootstrap.vhd: it wakes the flash and ends continuous read mode first (the core is loaded into a running board after another core), checks the
  result and only ever reads. Simulated from a flash left asleep or in continuous read, erased flash, reload.

### Build and tooling
- patch_upstream.sh (patches with `patch -F0`), make_roms.sh (and the ROM-slot check), make_config.py, sound_ucode.py, check_timing.py, keep_builds.py (never lose a built bitstream), fs_to_bin.py,
  tools for sim screenshots and sound clips. The simulations themselves are not in the public tree.

### Known limits
- Not working or not tested (README.md): Elite with 2nd processor needs the disc workaround; no on-board speaker, VGA, cassette, AMX mouse, external second processor, Econet, Master 128;
  RS423 untried; a monitor that refuses 50 Hz shows nothing; taking a disc out while a block is fetched leaves MMFS waiting (press BREAK); SID and Music 5000 never exercised in simulation.

## Licence

Mixed: several upstream files allow non-commercial use only, others state nothing. The ROMs are Acorn's and others'.
See `LICENSE` in this folder. File headers take precedence.

## Getting it

Source only: no ready-made file here, because of the non-commercial and unstated terms. Build it yourself.

Build (see [building](../../docs/building.md)):

    python3 shared/fetch.py            # the shared SD card files
    cd cores/bbc && ./build.sh         # fetches upstream/ the first time
    mkdir -p "../../sdcard/BBC Micro" "../../sdcard/BBC Micro/flash_layout"
    cp out/bbc.bin "../../sdcard/BBC Micro/boot.core"
    cp gen/beeb_roms.bin "../../sdcard/BBC Micro/flash_layout/beeb_mmfs_0x600000.rom"

## Your files

`.ssd` and `.dsd` discs in `BBC Micro/disk/`; the ROM image above in `flash_layout/`.

Folder rules: [your files](../../docs/your-files.md).

## Optional enhanced audio

The F12 menu, *Picture and sound*, has **Sound**: Original (the default, the core's output unchanged), Clean, Wide, Hollow, Echo and Bass. Kept by *Save settings*.

## State

Tested on the board by the author: works.
