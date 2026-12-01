# Amstrad CPC

A port to the Tang Nano 20K with this repository's menu and system software.

## Where it comes from

| Origin | Commit |
|---|---|
| [jb6128/TangCPCnano (a fork of Jefffr/CPCTang)](https://github.com/jb6128/TangCPCnano) | `6743f2c9a784` |

All credit for the machine belongs to those projects and the work they build on.
The changes here fit it to a different menu and system software, so this copy is
maintained separately; report faults in it here, not upstream.

## Licence

The upstream repository has no licence file, and several of its files state no terms. This port's own files: GPL-3.0.
See `LICENSE` in this folder. File headers take precedence.

## Getting it

Source only: no ready-made file here, because upstream states no licence. Build it yourself.

Build (see [building](../../docs/building.md)):

    python3 shared/fetch.py cpc
    cd cores/cpc && ./build.sh
    mkdir -p "../../sdcard/Amstrad CPC"
    cp -R "deploy/Amstrad CPC/." "../../sdcard/Amstrad CPC/"

## Your files

`.dsk` discs and `.cdt`/`.tzx` tapes in `Amstrad CPC/disk/`. The build places upstream's ROM file for `flash_layout/`.

Folder rules: [your files](../../docs/your-files.md).

## State

An earlier build reached BASIC on the board; discs and joystick not reported.
