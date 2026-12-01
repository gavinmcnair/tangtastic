# Atari 2600

Not built here: this system uses the released core of its own project, unchanged.

| Origin | Release | Terms |
|---|---|---|
| [MiSTle-Dev/A2600Nano](https://github.com/MiSTle-Dev/A2600Nano) | `v2.5` | GPL-3.0 |

All credit belongs to that project.

## Starting point and changes

Everything here is also in [`upstream-changes/`](upstream-changes/): `origin.txt` gives the full commit hash(es), the origin's licence and how we know the commit. This core is the origin's own release, so there is no patch.

Origin: https://github.com/MiSTle-Dev/A2600Nano release v2.5, commit `705bf787675579721d339806cb522905dec73ed3` (see origin.txt).

**This core is an unchanged upstream release.** The file we serve has the same SHA-256 as the project's own release asset (`e73e467858bb4da4...`; checked against a fresh download, and pinned in `server/make_folder.py`). Nothing in the origin's source was changed, so there is no patch and no source enhancement to list.

### Menu and Companion support (MiSTle FPGA Companion over SPI, F12 overlay, image mounting, settings, saves)

- The core already speaks the MiSTle FPGA Companion protocol; we use it as released. Our wiring is outside the core: the system software lists it as a folder (`Atari 2600`) with `boot.core` and `disk/`, and offers it in the menu catalogue (`server/make_folder.py` `UPSTREAM` table, `docs/your-files.md`).
- Files it reads, as set up by our menu: .bin, .a26 cartridges on disk/ (docs/your-files.md); no flash ROM.

### Build and tooling

- `server/make_folder.py --upstream` downloads the release file, refuses anything whose SHA-256 differs from the pinned value, and writes it to `<System>/boot.core` with a SOURCE.txt naming the project.

### Known limits

- Only as far as our notes say: the this README states "tested on the board by the author: works"; no test log of this core is kept in the notes read.
- A separate sound experiment (src a2600_sound/README.md, 2026-11-29): samples, source and a resource fit only. No sound Verilog was written, nothing was listened to, nothing was loaded on the board and nothing is published. The same note records block RAM 41 of 46 and that the 64 KB cartridge memory would have to shrink to 32 KB. It is not part of the shipped core.

## Getting it

    python3 server/make_folder.py --upstream

downloads the release file from the project's own page, checks it, and puts it in
`sdcard/Atari 2600/boot.core`.

## Your files

See [your files](../../docs/your-files.md).

## State

Tested on the board by the author: works.
