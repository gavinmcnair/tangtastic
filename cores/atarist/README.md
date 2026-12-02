# Atari ST

Not built here: this system uses the released core of its own project, unchanged.

| Origin | Release | Terms |
|---|---|---|
| [MiSTle-Dev/MiSTeryNano](https://github.com/MiSTle-Dev/MiSTeryNano) | `v1.2.10` | no licence file in the repository |

All credit belongs to that project.

![Atari ST](../../docs/images/atarist.png)

The GEM desktop, from EmuTOS (the free TOS replacement, GPL-2.0-or-later) in the project's own simulation of the design, with no disk in either drive.

## Starting point and changes

Everything here is also in [`upstream-changes/`](upstream-changes/): `origin.txt` gives the full commit hash(es), the origin's licence and how we know the commit. This core is the origin's own release, so there is no patch.

None. The core is MiSTeryNano's released binary used unchanged (cores/atarist/README.md: "Not built here"; working copy atarist/README.md: submodule "unchanged"). No source patch to offer.

### Known limits
- Build-to-tag match depends on the pinned SHA-256 only (see origin.txt).
- The only addition is on the server side: server/make_folder.py adds a "!GEM Desktop" entry that starts the machine with empty drives (not a core change).

## Getting it

    python3 server/make_folder.py --upstream

downloads the release file from the project's own page, checks it, and puts it in
`sdcard/Atari ST/boot.core`.

## Your files

See [your files](../../docs/your-files.md).

## State

Tested on the board by the author: works.
