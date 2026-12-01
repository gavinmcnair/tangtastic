# Data East (Karnov hardware)

A port to the Tang Nano 20K with this repository's menu and system software.

## Where it comes from

| Origin | Commit |
|---|---|
| [danboid/nanodeco](https://github.com/danboid/nanodeco) | `7610d3471939` |
| [jotego/jtcores and sound cores](https://github.com/jotego/jtcores) | `3d9e0db6ea7d` |

All credit for the machine belongs to those projects and the work they build on.
The changes here fit it to a different menu and system software, so this copy is
maintained separately; report faults in it here, not upstream.

## Licence

GPL-3.0.
See `LICENSE` in this folder. File headers take precedence.

## Getting it

Source only: not yet tried on the board, so no ready-made file.

Build (see [building](../../docs/building.md)):

    python3 shared/fetch.py nanodeco
    cd cores/nanodeco && ./build.sh
    mkdir -p "../../sdcard/Data East"
    cp out/nanodeco.bin "../../sdcard/Data East/boot.core"
    python3 tools/make_games.py YOUR_MAME_ROMS --out "../../sdcard/Data East/disk"

## Your files

Your own arcade sets.

Folder rules: [your files](../../docs/your-files.md).

## State

Never run on the board.
