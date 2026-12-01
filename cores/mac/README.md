# Macintosh Plus

Not built here: this system uses the released core of its own project, unchanged.

| Origin | Release | Terms |
|---|---|---|
| [MiSTle-Dev/NanoMac](https://github.com/MiSTle-Dev/NanoMac) | `v1.3` | no licence file in the repository |

All credit belongs to that project.

## Starting point and changes

Everything here is also in [`upstream-changes/`](upstream-changes/): `origin.txt` gives the full commit hash(es), the origin's licence and how we know the commit. This core is the origin's own release, so there is no patch.

Origin: https://github.com/MiSTle-Dev/NanoMac release v1.3, commit `ca607b651141ee866be39f2900051fbad618847f` (see origin.txt).

**This core is an unchanged upstream release.** The file we serve has the same SHA-256 as the project's own release asset (`9ac23b9fc07bbd5c...`; checked against a fresh download, and pinned in `server/make_folder.py`). Nothing in the origin's source was changed, so there is no patch and no source enhancement to list.

### Menu and Companion support (MiSTle FPGA Companion over SPI, F12 overlay, image mounting, settings, saves)

- The core already speaks the MiSTle FPGA Companion protocol; we use it as released. Our wiring is outside the core: the system software lists it as a folder (`Mac`) with `boot.core` and `disk/`, and offers it in the menu catalogue (`server/make_folder.py` `UPSTREAM` table, `docs/your-files.md`).
- Files it reads, as set up by our menu: .vhd hard disk and floppy images on disk/; the Mac Plus ROM (flash_layout/mac_plus_rom_0x480000.bin, supplied by the user) is read from board flash at 0x480000.

### Build and tooling

- `server/make_folder.py --upstream` downloads the release file, refuses anything whose SHA-256 differs from the pinned value, and writes it to `<System>/boot.core` with a SOURCE.txt naming the project; the .fs is converted to the byte form the box loads by shared/tang/tools/fs_to_bin.py.

### Known limits

- Only as far as our notes say: the this README states "tested on the board by the author: works"; no test log of this core is kept in the notes read.
- The kept mac.fs was converted to boot.core with our fs_to_bin.py (bitstream text to the bytes the box loads); that is a format change, not a design change.

## Getting it

    python3 server/make_folder.py --upstream

downloads the release file from the project's own page, checks it, and puts it in
`sdcard/Mac/boot.core`.

## Your files

See [your files](../../docs/your-files.md).

## State

Tested on the board by the author: works.
