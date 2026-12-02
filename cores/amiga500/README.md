# Amiga 500

Not built here: this system uses the released core of its own project, unchanged.

| Origin | Release | Terms |
|---|---|---|
| [MiSTle-Dev/NanoMig](https://github.com/MiSTle-Dev/NanoMig) | `v0.16-beta` | no licence file in the repository |

All credit belongs to that project.

![Amiga 500](../../docs/images/amiga500.png)

The Kickstart 1.3 screen asking for a Workbench disk, in the project's own simulation of the design with an empty floppy drive. The simulation used a Kickstart 1.3 ROM file; none is in this repository.

## Starting point and changes

Everything here is also in [`upstream-changes/`](upstream-changes/): `origin.txt` gives the full commit hash(es), the origin's licence and how we know the commit. This core is the origin's own release, so there is no patch.

None. The core is NanoMig's own released binary, used unchanged (cores/amiga500/README.md: "Not built here"; working copy amiga500/README.md: submodule "unchanged"). There is no source patch to offer.

### Known limits
- The README states it was tested on the board by the author: works. No change was made, so there is nothing of ours to adopt.
- Release/commit discrepancy: our development note says v0.15 build, this repository pins v0.16-beta by hash (see origin.txt).

## Getting it

    python3 server/make_folder.py --upstream

downloads the release file from the project's own page, checks it, and puts it in
`sdcard/Amiga 500/boot.core`.

## Your files

See [your files](../../docs/your-files.md).

## State

Tested on the board by the author: works.
