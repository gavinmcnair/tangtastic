# PDP-11

A port to the Tang Nano 20K with this repository's menu and system software.

## Where it comes from

| Origin | Commit |
|---|---|
| [MiSTle-Dev/PDP2011Nano (on Sytse van Slooten's pdp2011)](https://github.com/MiSTle-Dev/PDP2011Nano) | `25e71c679bda` |

All credit for the machine belongs to those projects and the work they build on.
The changes here fit it to a different menu and system software, so this copy is
maintained separately; report faults in it here, not upstream.

## Licence

pdp2011 is for personal, non-commercial use only, and includes DEC boot code.
See `LICENSE` in this folder. File headers take precedence.

## Getting it

Source only: no ready-made file here, because of those terms. Build it yourself.

Build (see [building](../../docs/building.md)):

    python3 shared/fetch.py pdp11
    cd cores/pdp11 && ./build.sh      # -> out/pdp11.bin
    mkdir -p "../../sdcard/PDP-11/disk"
    cp out/pdp11.bin "../../sdcard/PDP-11/boot.core"

## Your files

Disk images of the system you want to run.

Folder rules: [your files](../../docs/your-files.md).

## State

Never run on the board.
