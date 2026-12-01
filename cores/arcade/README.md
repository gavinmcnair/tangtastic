# Arcade (Galaxian, Frogger) and Donkey Kong

A port to the Tang Nano 20K with this repository's menu and system software.

## Where it comes from

| Origin | Commit |
|---|---|
| [MiSTer-devel/Arcade-Scramble_MiSTer](https://github.com/MiSTer-devel/Arcade-Scramble_MiSTer) | `52b7b50711cb` |
| [MiSTer-devel/Arcade-Galaxian_MiSTer](https://github.com/MiSTer-devel/Arcade-Galaxian_MiSTer) | `e6b4dc5e7a89` |
| [MiSTer-devel/Arcade-DonkeyKong_MiSTer](https://github.com/MiSTer-devel/Arcade-DonkeyKong_MiSTer) | `737a576b0b55` |

All credit for the machine belongs to those projects and the work they build on.
The changes here fit it to a different menu and system software, so this copy is
maintained separately; report faults in it here, not upstream.

## Starting point and changes

Everything here is also in [`upstream-changes/`](upstream-changes/): `origin.txt` gives the full commit hash(es), the origin's licence and how we know the commit; the patches take the origin at that commit to this core (`arcade-donkeykong-since-737a576b0b55.delta`, `arcade-galaxian-since-e6b4dc5e7a89.delta`, `arcade-scramble-since-52b7b50711cb.delta`).

The origin has no licence that lets us republish its text, so the patch holds only our own lines in the `delta` format (read by `apply_delta.py`; run it on a fresh checkout of the origin), not a diff that plain `git apply` reads.

They are offered to the project's owner to take, in whole or part, under the same licence as this core.

Origins: Arcade-Scramble_MiSTer 52b7b50711cb (Galaxian and Frogger machine), Arcade-Galaxian_MiSTer e6b4dc5e7a89 (sound), Arcade-DonkeyKong_MiSTer 737a576b0b55 (Donkey Kong build). Deltas: arcade-scramble-*, arcade-galaxian-*, arcade-donkeykong-*.
Facts from the development README.md and project notes (2026-11-26 to 28) and the patches. **Donkey Kong: loaded on the board 2026-11-28; the notes record only "the user reported that everything they tested works well".** The Arcade core (Galaxian, Frogger) has **no board report**. Everything else below is simulation (Verilator, compared with MAME 0.289 pictures and sound) or Gowin build results.

### Bug fixes
- dkong_adec.v (DK): the NMI edge detector follows vertical blank all the time; upstream's stood still while the NMI was masked, so enabling it inside a blank raised an NMI at once ("L=00" was missing from the attract screen). Fixed and checked in simulation (sim/dk_nmi.sh).
- dkong_top.v / dkong_vram.v / dkong_col_pal.v / dkong_bram.v (DK): signals declared before first use (Gowin silently removed the sprite DMA: EX3638); two-port RAMs rewritten as single-port or one-write-one-read because this chip lacks the write mode Gowin inferred; every port of the RAM wrapper connected.
- scramble_video.vhd: the star module moved in front of its use (Gowin silently dropped it otherwise); object RAM readable.
- dkong_obj.v (DK): sprite logic taken off derived clocks onto the 24 MHz clock with enables; the 74109 match flip-flop was first translated wrongly (toggled instead of holding) and fixed, found in simulation (project notes 2026-11-26 23:40).
- T80.vhd, T80_MCode.vhd, T80s.vhd, t48 decoders, dkong_soundboard.sv, dkong_wav_sound.sv, i8035ip.v, dk_walk.sv, scramble_audio.vhd: expressions or instantiation syntax Gowin rejects; opcode decoders kept out of block RAM.
- tools/make_arc.py: Galaxian's two graphics ROMs were in the wrong order (two pixel values' colours swapped); fixed (project notes 2026-11-26 22:27).

### Performance and timing
- Whole machine on one 24.3 MHz clock with enables (original 24.576 MHz: 98.9 % speed, 59.92 pictures a second against the screen's 60; one picture repeats about every 13 s).
- Gowin results: "Arcade" 48 % logic, 32 of 46 block RAM, machine clock reaches 50.7 MHz (needs 24.3); Donkey Kong 43 % logic, 44 of 46 block RAM, machine clock reaches only 25.0 MHz (3 % margin); 0 setup / 0 hold violations; no timing exceptions.
- SDRAM clock phase (135 degrees) was chosen by calculation, not measured on a board; the memory paths carry no timing constraint.

### Menu and Companion support
- Games are `.arc` files chosen from the menu (Companion link over SPI, SD card, rtl/companion_arcade.v, sysctrl_arcade.v; tools/make_arc.py builds the file from the user's own MAME sets, checks names/CRCs).
- F12 menu (config/arcade.xml, config/dkong.xml; settings in /arcade.ini and /dkong.ini): Screen 1280x720 / 1024x600; Size sharp / full height; Monitor normal / upside down / on its side; Galaxian ships, extra ship, coins; Frogger lives; DK lives, extra life, coins; Volume; Save settings; Reset. All switch values checked against MAME's switch definitions (evidence/settings/mame_switches.txt); each setting run beside MAME in simulation for Arcade (7 runs) and partly for DK (lives, coins, two-player start).
- Status colours without a running game: blue waiting, green loading, red unusable file.

### Sound
- rtl/galaxian_sound.v: Katsumi Degawa's discrete Galaxian sound circuits translated from VHDL onto one clock (with his fire and hit samples). Differs from MAME's approximation in tone; not judged by ear.
- Frogger sound level raised three times (clipped); DK sound level doubled and clipped (it came out at about 0.3 of MAME's level and the platform halves it again). Not judged by ear.
- DK: jump and stomp effects are recorded from the user's installed MAME by tools/make_dk_samples.py and put into the game file; none are in the source or bitstream. DK walking steps are the core's imitation.
- Volume setting; HDMI audio at 48 kHz.

### Video
- Vertical games on a landscape screen: the machine's 256x224 picture is written pixel by pixel at the turned address into three SDRAM frame buffers (rtl/fb_sdram.sv, 48.6 MHz), and rtl/fb_video.sv scales whole upright lines out of the newest finished buffer (no tearing) to 720p or 1024x600, sharp or full-height, three monitor orientations; menu overlay always level with the screen.
- DK colours: the red/green/blue levels MAME computes for the board's resistor and amplifier circuit instead of upstream's even steps (rtl/dkong/dkong_core.sv; largest channel error against MAME before the change 78 of 255).
- scramble_video.vhd: Galaxian bullets white and yellow; 2 KB graphics ROMs.

### Input
- Four pads and the keyboard drive one shared set of controls; coin Select/L/5/6/C/Tab/right Shift, Start 1/Enter, Start 2 R/2; four-way stick for Frogger and DK (last direction wins); taps held 0.1 s (rtl/hid_arcade.v).

### Storage and flash ROMs
- ROMs are in block RAM written from the game file at load (rtl/vhdl/dpram.vhd etc.), not in the bitstream; no flash use. Galaxian is added as a second memory map (program ROM 16 KB, input ports, sound strobes) on the Scramble video circuit (scramble.vhd).

### Build and tooling
- build.sh [arcade|dkong] with checks (EX3638, config ROM present, timing, JTAG pins left alone); tools/prepare.sh (CR strip + patches, hash-checked via tools/vendor.sha256); sources.sha256 pins every origin file by SHA-256; make_tables.py, check_order.py, check_timing.py, netlist scripts. Verilator system and game benches are private (46 of 46 checks in the whole-core bench).

### Known limits
- No board report for "Arcade"; DK's is brief (see top). PLLs and the HDMI encoder not simulated.
- High scores are not kept; no pause; one set of controls (players take turns).
- Galaxian stars not in phase with MAME's; DK compared with MAME beyond the first screen only with changed program bytes; DK's sprite logic proven only by those comparisons.

## Licence

Parts are free for non-commercial use only and some contain recorded game sound; this cannot be combined with GPL code and published.
See `LICENSE` in this folder. File headers take precedence.

## Getting it

Source only: no ready-made file here, because of those terms. Build it yourself.

Build (see [building](../../docs/building.md)):

    python3 shared/fetch.py arcade
    cd cores/arcade && ./build.sh      # Galaxian and Frogger -> out/arcade.bin
    ./build.sh dkong                   # Donkey Kong          -> out/dkong.bin
    mkdir -p "../../sdcard/Arcade/disk" "../../sdcard/Donkey Kong/disk"
    cp out/arcade.bin "../../sdcard/Arcade/boot.core"
    cp out/dkong.bin "../../sdcard/Donkey Kong/boot.core"
    python3 tools/make_arc.py YOUR_MAME_ROMS gen/games   # galaxian.zip, frogger.zip, dkong.zip
    cp gen/games/Galaxian.arc gen/games/Frogger.arc "../../sdcard/Arcade/disk/"
    cp "gen/games/Donkey Kong.arc" "../../sdcard/Donkey Kong/disk/"

## Your files

Your own arcade sets as `.arc` files in `Arcade/disk/` and `Donkey Kong/disk/`.

Folder rules: [your files](../../docs/your-files.md).

## State

Tested on the board by the author: works.
