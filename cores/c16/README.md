# Commodore 16

Not built here: this system uses the released core of its own project, unchanged.

| Origin | Release | Terms |
|---|---|---|
| [MiSTle-Dev/C16Nano](https://github.com/MiSTle-Dev/C16Nano) | `v9` | GPL-3.0 |

All credit belongs to that project.

![Commodore 16](../../docs/images/c16.png)

The core's boot screen: Commodore BASIC V3.5. Drawn in simulation of the core (processor, video chip and built-in ROMs), without the SD card, HDMI or drive. BASIC is built into the core, so no ROM file is needed.

## Starting point and changes

Everything here is also in [`upstream-changes/`](upstream-changes/): `origin.txt` gives the full commit hash(es), the origin's licence and how we know the commit. This core is the origin's own release, so there is no patch.

Origin: https://github.com/MiSTle-Dev/C16Nano release v9, commit `df53a40348cdec9e1939b33c8565e9e6e7d3899d` (see origin.txt).

**This core is an unchanged upstream release.** The file we serve has the same SHA-256 as the project's own release asset (`c4cec095efec0adc...`; checked against a fresh download, and pinned in `server/make_folder.py`). Nothing in the origin's source was changed, so there is no patch and no source enhancement to list.

### Menu and Companion support (MiSTle FPGA Companion over SPI, F12 overlay, image mounting, settings, saves)

- The core already speaks the MiSTle FPGA Companion protocol; we use it as released. Our wiring is outside the core: the system software lists it as a folder (`Commodore 16`) with `boot.core` and `disk/`, and offers it in the menu catalogue (`server/make_folder.py` `UPSTREAM` table, `docs/your-files.md`).
- Files it reads, as set up by our menu: .d64, .crt, .bin, .prg, .tap on disk/; the 1541 drive ROM block (flash_layout/c1541_cbm_dos_0x200000.bin, supplied by the user) is read from the board flash at 0x200000.

### Build and tooling

- `server/make_folder.py --upstream` downloads the release file, refuses anything whose SHA-256 differs from the pinned value, and writes it to `<System>/boot.core` with a SOURCE.txt naming the project.

### Known limits

- Only as far as our notes say: the this README states "tested on the board by the author: works"; no test log of this core is kept in the notes read.

## Getting it

    python3 server/make_folder.py --upstream

downloads the release file from the project's own page, checks it, and puts it in
`sdcard/Commodore 16/boot.core`.

## Your files

See [your files](../../docs/your-files.md).

## State

Tested on the board by the author: works.
