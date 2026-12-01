# PC Engine / TurboGrafx-16

A port to the Tang Nano 20K with this repository's menu and system software.

## Where it comes from

| Origin | Commit |
|---|---|
| [terracide303/PCEHeroTN-Beta (RC3 source)](https://github.com/terracide303/PCEHeroTN-Beta) | `ac9872436a79` |

All credit for the machine belongs to those projects and the work they build on.
The changes here fit it to a different menu and system software, so this copy is
maintained separately; report faults in it here, not upstream.

## Starting point and changes

Everything here is also in [`upstream-changes/`](upstream-changes/): `origin.txt` gives the full commit hash(es), the origin's licence and how we know the commit; the patches take the origin at that commit to this core (`deltas`, `pce-since-ac9872436a79.patch`).

They are offered to the project's owner to take, in whole or part, under the same licence as this core.

Origin: terracide303/PCEHeroTN-Beta `ac9872436a795dc20c84cc8b15bdc27450543e31`, RC3 source zip (see origin.txt).
Sources of the facts below: "README.md", "project notes", "project notes", "project notes", "project notes", "LICENCES.md" of our core folder, and the diff itself. The working tree has no commits of its own for this core (files staged only), so there is no git history to cite.

Target: Tang Nano 20K with a Raspberry Pi Pico 2 W running the MiSTle FPGA Companion firmware.

### Bug fixes

- **Street Fighter II' Champion Edition (2.5 MB) did not start.** Two causes found by reading the source: the top never produced size code 0x28, so the core's bank switch was never selected; and the ROM had one 2 MB SDRAM bank, so the last 512 KB wrapped onto the start. Fixed: `rtl/cart_loader.v` works out the size code; `rtl/pce_sdram_bank2.v` and `..._client.v` take a 20th address bit (bank 1 holds the ROM above 2 MB), ROM up to 4 MB (README "Faults found in upstream").
- **SDRAM refresh at half rate on a bank that gets no requests** (forced refresh asked for so late that its completion cancelled the next; 42 us per row against 31 us needed). Found by our `sim/run.sh`; fixed in `rtl/pce_sdram_bank2.v`.
- **Old controller drove the data bus for a write while the chip was still driving a refresh read.** Found by `sim/tb_sdram_timing.v`; the reworked controller leaves at least a whole cycle between (README "SDRAM pin timing").
- **33 setup violations in an unchanged upstream build** (32 on SDRAM read data, 1 of 0.2 ns on the HDMI serialiser reset) removed by `pce.sdc`: SDRAM read data timed on the second `clk_ram` edge (multicycle path 2) and a false path to the serialiser RESET. Result: no setup or hold violations (README "Resources and timing").
- Our notes record that the upstream arrangement gave corrupt sprites and tiles on the board; see Performance and timing.

### Performance and timing

- **SDRAM pin timing reworked (build "J"), after MiSTer's TurboGrafx16 `sdram.v`** (README "SDRAM pin timing", `rtl/pce_sdram_bank2.v`, `rtl/pce_tn20k_top.v`, `pce.sdc`): chip clock from the pin's output DDR cell (`clk_ram` inverted), every register that drives or samples an SDRAM pin as a plain flip-flop in the pin's I/O cell (command, address, bank, mask, data out, data in and 32 output-enable registers), burst length 1 with a ROM line as two READs two cycles apart, sample at edge 3.
- Origin's arrangement (PLL clock at 270 degrees, burst 2) showed corrupt sprites and tiles on the board; "J" played Gradius "perfectly" per the author (project notes). Why the origin failed is not proven (README says so).
- `tools/iocheck.py` checks that every SDRAM pad register sits in its I/O cell (116 of 116 in the final report).
- Sector buffer of `rtl/companion_rom_loader.v` in LUT RAM (`syn_ramstyle = "distributed_ram"`), because all 46 block RAMs are used.
- SD card clock 43.2 / 4 = 10.8 MHz (`rtl/companion_pce.v`), chosen as the NES core's rate, a lower-risk setting than 21.6 MHz.
- Final figures (README): 12,864 logic (63 %), 46 of 46 block RAM, no timing violations; clk_sys needs 43.2 MHz and reaches 56.2.

### Menu and Companion support (MiSTle FPGA Companion over SPI, F12 overlay, image mounting, settings, saves)

- **Pico side replaced.** The origin's own SD stack, first SDRAM controller, SDRAM work-RAM path, flash-reader pins, buttons, DB9 port, BL616 link and debug instruments are not used; `rtl/companion_pce.v` instead wires NanoMig's `mcu_spi`, `sd_card`, `sd_rw`, `sdcmd_ctrl` (unchanged) with our modules. Reason noted (README): the origin's SD logic has no path for the Pico to write the card (downloads, settings), no `init`/`ready` actions, and `R` resets to 0.
- `rtl/sysctrl_pce.v`: system control target (SPI target 0), serves the gzip-compressed menu description generated from `config.xml` by `tools/make_config.py`.
- `rtl/hid_pce.v`: keyboard and up to eight pads. A pad counts after its first button press; the lowest numbered counting pad is player one, the next player two; a new game or menu Reset starts the count afresh. Joystick and key commands as in our file header.
- `rtl/cart_loader.v` with `rtl/companion_rom_loader.v`: drive 0 mounted by the Pico is loaded into SDRAM; handles mount before `ready`, a second mount during and after a load, eject, fragmented files (simulated, `sim/run.sh`).
- `config.xml`: F12 menu with Game (file selector `.pce`), Buttons (2, 2 Turbo, 6), Picture (Overscan, Border, Colours, Scanlines), Save settings (`pcengine.ini`), Reset. Defaults checked equal to register reset values by `sim/check_config.py` (project notes "Settings audit").
- Saves: none (no backup RAM; HuCard only). Settings only.

### Video

- No video change in the core other than menu wiring of the origin's own options (Overscan, Border, Colours, Scanlines). The 720x480, 28.8 MHz, 910x526, 60.17 Hz mode is the origin's; see Known limits.

### Input

- **Six-button pad mode** (`rtl/joypad.v`, option `six_en`, added after MiSTer): every CLR pulse also swaps between the normal reply and one where all four directions read as pressed and the other nibble is VI, V, IV, III. Shown in Street Fighter II' in simulation: button IV makes the attack MAME's six-button pad makes at the same moment (README).
- Pad mapping: with Buttons "2", pad X and Y act as Run and Select for pads without them; "6" maps X, Y, L, R to III to VI. Keyboard map in README "Using it".
- Pad numbering/player assignment as above.

### Storage and flash ROMs

- `.pce` images up to 4 MB, with or without a 512-byte copier header; US dumps with reversed bits are recognised (`rtl/cart_loader.v`, simulated: copier header, reversed dump, mapper codes).
- ROM spans both SDRAM banks (2.5 MB tested in simulation across both banks).
- The board's flash is not used at all.

### Build and tooling

- `tools/check_log.py` (fails on Gowin warnings that mean the design is not what the source says, in our files), `tools/check_timing.py`, `tools/iocheck.py`, `tools/timing_paths.py`, `tools/make_config.py` (config.xml to ROM image).
- Our build flow (`build.sh`, `tools/prepare.sh`; not in the patch): verifies the origin's files against checksums, applies the patches, builds with Gowin, runs the checks, and only then releases `out/pce.bin` (size, JTAG pins left alone).
- Simulation (not shipped, notes only): `sim/run.sh` (real modules with models of the Pico SPI traffic, SD card and SDRAM), whole-core Verilator bench with Gowin's synthesis netlist of the console, MAME 0.289 picture and sound comparison. Results (README): five games run 1,920 frames; picture identical to MAME for many frames, with 0.3 to 13 % of pixels differing in play; sound compared for timing and loudness only. These are simulations; nobody has listened to the sound.

### Known limits

- Not supported: CD-ROM, SuperGrafx, Arcade Card, Populous cartridge RAM, mouse, more than two pads, 4 MB+ homebrew mappers, backup-RAM saves (README).
- Sound over HDMI only (the board's amplifier pins belong to the Pico).
- 720x480 / 60.17 Hz is not a standard mode; a screen may refuse it (the origin's mode; accepted by the author's screens with Gradius, project notes).
- Board testing recorded in our notes: build "J" runs Gradius; the other games, settings, two pads and long play were listed as untested on the board in project notes (our this README says "tested on the board by the author: works"; the notes do not give more detail).
- Several console files in the origin carry no licence (LICENCES.md); the built bitstream is not distributable.
- A later candidate "L" (MiSTer June 2025 video chip timing fixes) was simulated only and is not part of this patch.
- `rtl/pce_tn20k_top.v` is derived from the origin's `pcehero_nano_top.v`: it is delivered as a delta.

## Licence

Several parts of the console, upstream, state no licence.
See `LICENSE` in this folder. File headers take precedence.

## Getting it

Source only: no ready-made file here, because parts of it state no licence. Build it yourself.

Build (see [building](../../docs/building.md)):

    python3 shared/fetch.py pce
    cd cores/pce && ./build.sh
    mkdir -p "../../sdcard/PC Engine"
    cp out/pce.bin "../../sdcard/PC Engine/boot.core"

## Your files

`.pce` cards in `PC Engine/disk/`.

Folder rules: [your files](../../docs/your-files.md).

## State

Tested on the board by the author: works.
