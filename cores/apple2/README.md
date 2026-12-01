# Apple II

Not built here: this system uses the released core of its own project, unchanged.

| Origin | Release | Terms |
|---|---|---|
| [MiSTle-Dev/NanoApple2](https://github.com/MiSTle-Dev/NanoApple2) | `1.5` | GPL-3.0 |

All credit belongs to that project.

## Starting point and changes

Everything here is also in [`upstream-changes/`](upstream-changes/): `origin.txt` gives the full commit hash(es), the origin's licence and how we know the commit. This core is the origin's own release, so there is no patch.

Origin: https://github.com/MiSTle-Dev/NanoApple2 release 1.5, commit `4977e0494235cb2f812d71ce78f5ab2cf675747a` (see origin.txt).

**This core is an unchanged upstream release.** The file we serve has the same SHA-256 as the project's own release asset (`0cbe2e735fa3ce8a...`; checked against a fresh download, and pinned in `server/make_folder.py`). Nothing in the origin's source was changed, so there is no patch and no source enhancement to list.

### Menu and Companion support (MiSTle FPGA Companion over SPI, F12 overlay, image mounting, settings, saves)

- The core already speaks the MiSTle FPGA Companion protocol; we use it as released. Our wiring is outside the core: the system software lists it as a folder (`Apple II`) with `boot.core` and `disk/`, and offers it in the menu catalogue (`server/make_folder.py` `UPSTREAM` table, `docs/your-files.md`).
- Files it reads, as set up by our menu: .nib disk images on disk/ (docs/your-files.md); no flash ROM.

### Build and tooling

- `server/make_folder.py --upstream` downloads the release file, refuses anything whose SHA-256 differs from the pinned value, and writes it to `<System>/boot.core` with a SOURCE.txt naming the project.

### Known limits

- Only as far as our notes say: the this README states "tested on the board by the author: works"; no test log of this core is kept in the notes read.

## Getting it

    python3 server/make_folder.py --upstream

downloads the release file from the project's own page, checks it, and puts it in
`sdcard/Apple II/boot.core`.

## Your files

See [your files](../../docs/your-files.md).

## State

Tested on the board by the author: works.
