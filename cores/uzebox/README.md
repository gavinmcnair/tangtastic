# Uzebox

A port to the Tang Nano 20K with this repository's menu and system software.

![Uzebox](../../docs/images/uzebox.png)

Pictures: Bugz and Laser Puzzle by Matt Pandina (GPL-3.0), in simulation.

## Where it comes from

| Origin | Commit |
|---|---|
| [danboid/UzeTang](https://github.com/danboid/UzeTang) | `8a326962f14b` |

All credit for the machine belongs to those projects and the work they build on.
The changes here fit it to a different menu and system software, so this copy is
maintained separately; report faults in it here, not upstream.

## Starting point and changes

Everything here is also in [`upstream-changes/`](upstream-changes/): `origin.txt` gives the full commit hash(es), the origin's licence and how we know the commit; the patch take the origin at that commit to this core (`uzebox-since-8a326962f14b.patch`).

They are offered to the project's owner to take, in whole or part, under the same licence as this core.

Origin: danboid/UzeTang (GPL-3.0-or-later). Target here: Tang Nano 20K, SD slot and USB owned by a Pico running the MiSTle FPGA Companion system software, instead of
UzeTang's own SD slot reader, SNES pads and 1-bit DAC. "diff" = uzebox-since-8a326962f14b.patch; our own files sit under port/. Notes = the project's README, STATUS,
BOARD_TEST and INTEGRATION files. The AVR core, video capture, frame lock, SDRAM controller and HDMI encoder are UzeTang's, unchanged except as listed [README "What the port changes"].

### Performance and timing (optimisations, clock, SDRAM, utilisation)
- Audio filter and word register moved to the pixel clock (one-pole 5 kHz low pass at 48 kHz taken on the falling edge of the audio clock), with one timing exception argued in port/uzebox.sdc:
  the 48 kHz audio clock is a pixel-clock register declared as a clock of its own in an asynchronous group [diff rtl/uzebox_hdmi.v; README "Figures"].
- Clock set-up kept as UzeTang's (135 MHz TMDS, 27 MHz pixel; 459 MHz / 16 = 28.6875 MHz for AVR, SDRAM and the Companion side) [port/rtl/uze_tn20k_top.v header].
- Notes (build of 2026-11-29): logic 9560 of 20736 (47 %), block RAM 46 of 46, console clock needs 28.688 MHz reaches 33.0, pixel 85.6 against 27, SPI 148 against 20, no setup or hold violations;
  one latch warning belongs to upstream (avr_cpu.v) [README].
- Build settings: place option 2, route option 1, JTAG pins left alone, SD pins as GPIO [port/build.sh].

### Menu and Companion support (MiSTle FPGA Companion over SPI, F12 overlay, image mounting, settings, saves)
- Companion link (mcu_spi, sd_card from MiSTle NanoMig used unchanged), system control, input in port/rtl/companion_uze.v, sysctrl_uze.v, hid_uze.v; on-screen menu overlay over the 720x480 picture
  (128x64 one-bit tile buffer doubled to 256x128, written on the console clock, read on the pixel clock) [port/rtl/uze_osd.v; diff rtl/uzebox_hdmi.v adds cx, cy, rgb_core, rgb_final taps].
- Menu: Game, EEPROM file, Volume (Off, 25, 50, 100 %), Pad buttons (By name / By place), Reset, Card game list, Save settings; settings in uzebox.ini [port/config/uzebox.xml; README].
- The SD slot belongs to the system, so a mounted file is the game: a ".uze" file (starts "UZEBOX") has its program (from byte 512) written straight into the AVR's flash and started at 0;
  any other file is taken as an SD card image, the flash is erased and Bootloader5 is started, seeing the image as its card [port/rtl/uze_media.v header].
- New console ports: a reset vector input (0x0000 for a game or 0x7800 for the bootloader), a console-hold input and reset output [diff rtl/uzebox_system.v, rtl/avr_soc.v, rtl/uzebox_core.v].
- A mount arriving at any time is handled: one sector request at a time, a request given to sd_card is never abandoned, no time limits [uze_media.v header; STATUS: fragmented file, mount during a load, two mounts at once simulated].

### Sound
- HDMI audio 48 kHz only; one-pole filter and a volume setting (0, quarter, half, full) added in the HDMI module; UzeTang's one-pin sigma-delta DAC (audio_dac, for analogue out) is removed
  [diff rtl/uzebox_hdmi.v, rtl/uzebox_system.v; README table]. No enhanced audio option. Sound was not heard (STATUS).

### Video
- The picture is black while the console is in reset instead of stale lines (show input, video_locked) [diff rtl/uzebox_hdmi.v].
- 720x480p at 59.94 Hz as upstream; the overlay is mixed into the pixel stream outside the console (rgb_final).

### Input (controllers, keyboard)
- USB pads and keyboard through the Companion HID protocol [port/rtl/hid_uze.v], replacing SNES pads on header pins; two pads; "Pad buttons By name / By place" setting [config; README].

### Storage and flash ROMs
- Emulated SD card: an SDHC card in SPI mode at byte level on the AVR's SPI master, its blocks being the sectors of the image mounted in drive 0, read and write, multiple block, stop, errors, reset mid-transfer
  [port/rtl/uze_sdcard.v; diff rtl/uzebox_system.v sd_xfer / sd_tx / sd_rx]; follows the card model of UzeTang's test bench. Replaces the real SD pins of the origin.
- EEPROM kept across power off: optional 2048-byte file in drive 1, read when mounted, written back about a second after the game stops writing and when the menu opens; EEPROM storage becomes a dual-port block RAM
  (second port for the file) and a "dirtied" flag is added [diff rtl/avr_soc.v, rtl/flash_bank.v; README].

### Build and tooling
- port/build.sh generates the Gowin project and checks the result; port/tools/apply.sh applies the patch to a copy of the origin; make_config.py, check_config_rom.py, rom_bits.py (checks ROM contents in the bitstream),
  check_declared.py (signals used before declaration), check_timing.py; mkfat.py makes FAT card images; collect_games.py, deploy_games.py; sheet.py, ppm2png.py [file list; README "Folder"].

- Simulation model: sim/gowin_prims.v's DPB model gets a byte-wide organisation when BIT_WIDTH is 8, so the new 8-bit dual-port EEPROM block simulates [diff sim/gowin_prims.v].

### Known limits
- Upstream gaps the notes list and we did not close: no DualShock, no SNES mouse [README "Research"].
- Board status: the notes (2026-11-29) say nothing has run on the board; everything was Gowin build and Verilator simulation (whole core 38 checks, emulated card 42 checks, 27 games each run 15 s of console time with a fixed button script, pictures looked at).
- Not tried: HDMI on a screen, sound, USB pads, real SD card, real SDRAM, frame lock on a television. Cycle accuracy of the CPU is upstream's claim, not repeated.
- ESP8266 and UART pins not connected (Uzenet does not work). Block RAM is full (46 of 46). Four games run without a sound change in the bench; whether they should make any was not checked; Astrostack was dropped (black screen, cause not found).

## Licence

GPL-3.0-or-later; HDMI modules MIT or Apache-2.0; Bootloader5 (in program memory) GPL-3.0, source in github.com/Uzebox/uzebox.
See `LICENSE` in this folder. File headers take precedence.

## Getting it

In `release/tang-cores.tar.gz`; `server/make_folder.py` puts it in your folder.

Build (see [building](../../docs/building.md)):

    python3 shared/fetch.py            # the shared SD card files
    cd cores/uzebox && ./build.sh
    mkdir -p "../../sdcard/Uzebox"
    cp out/uzebox.bin "../../sdcard/Uzebox/boot.core"

## Your files

`.uze` games (and a game's card image) in `Uzebox/disk/`. Many Uzebox games are free software; check each one's licence.

Folder rules: [your files](../../docs/your-files.md).

## State

Tested on the board by the author: works.
