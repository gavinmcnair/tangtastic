# PC 286

A port to the Tang Nano 20K with this repository's menu and system software.

![PC 286](../../docs/images/pc286.png)

Picture: FreeDOS (GPL), in simulation.

## Where it comes from

| Origin | Commit |
|---|---|
| [carlosbravoa/286-on-tang-nano20k](https://github.com/carlosbravoa/286-on-tang-nano20k) | `25b778e6ec4c` |
| [aitorgomez-net/SPK286 (the processor)](https://github.com/aitorgomez-net/SPK286) | `f1e40898645e` |

All credit for the machine belongs to those projects and the work they build on.
The changes here fit it to a different menu and system software, so this copy is
maintained separately; report faults in it here, not upstream.

## Licence

GPL-3.0-or-later; the processor is MIT.
See `LICENSE` in this folder. File headers take precedence.

## Getting it

In `release/tang-cores.tar.gz`; `server/make_folder.py` puts it in your folder.

Build (see [building](../../docs/building.md)):

    cd cores/pc286
    ./build.sh                 # clones upstream/ the first time
    mkdir -p "../../sdcard/PC 286"
    cp out/pc286.bin "../../sdcard/PC 286/boot.core"

## Your files

Hard disk images (`.hdd`, `.vhd`) and floppy images (`.img`) in `PC 286/disk/`. FreeDOS is a free system to put on one.

Folder rules: [your files](../../docs/your-files.md).

## State

Tested on the board by the author: works.

Known: one DOS game (Duke Nukem) flickered on an earlier build.
