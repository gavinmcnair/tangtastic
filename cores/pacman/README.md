# Pac-Man

A port to the Tang Nano 20K with this repository's menu and system software.

## Where it comes from

| Origin | Commit |
|---|---|
| [harbaum/Pacman-TangNano9k](https://github.com/harbaum/Pacman-TangNano9k) | `9498dfd1f8b4` |

All credit for the machine belongs to those projects and the work they build on.
The changes here fit it to a different menu and system software, so this copy is
maintained separately; report faults in it here, not upstream.

## Licence

GPL-3.0; T80 BSD-style; HDMI MIT or Apache-2.0.
See `LICENSE` in this folder. File headers take precedence.

## Getting it

Source only: not yet tried on the board, so no ready-made file.

Build (see [building](../../docs/building.md)):

    python3 shared/fetch.py            # the shared SD card files
    cd cores/pacman && ./build.sh       # -> out/pacman.bin
    mkdir -p "../../sdcard/Pac-Man/disk"
    cp out/pacman.bin "../../sdcard/Pac-Man/boot.core"
    python3 tools/make_arc.py pacman.zip "../../sdcard/Pac-Man/disk"   # your own set

## Your files

Your own arcade set, turned into a `.arc` file.

Folder rules: [your files](../../docs/your-files.md).

## State

Never run on the board, nor with the real game.
