# Mega Drive / Genesis

A port to the Tang Nano 20K with this repository's menu and system software.

![Mega Drive / Genesis](../../docs/images/megadrive.png)

Picture: this project's own test cartridge, in simulation.

## Where it comes from

| Origin | Commit |
|---|---|
| [shawnchivers/genthang (Gen Thang v1.9.7)](https://github.com/shawnchivers/genthang) | `4f7687282e2d` |
| [john3dc/mega20k (one sound file)](https://github.com/john3dc/mega20k) | `d7ec64133fa8` |

All credit for the machine belongs to those projects and the work they build on.
The changes here fit it to a different menu and system software, so this copy is
maintained separately; report faults in it here, not upstream.

## Licence

GPL-3.0, with BSD-licensed parts; upstream lists them in its THIRD_PARTY file.
See `LICENSE` in this folder. File headers take precedence.

## Getting it

In `release/tang-cores.tar.gz`; `server/make_folder.py` puts it in your folder.

Build (see [building](../../docs/building.md)):

    cd cores/genesis
    ./build.sh                 # fetches upstream/ the first time
    mkdir -p "../../sdcard/Mega Drive"
    cp out/md.bin "../../sdcard/Mega Drive/boot.core"

## Your files

`.md` and `.bin` cartridges in `Mega Drive/disk/`. Cartridges up to the core's size limit; battery saves are made on the card.

Folder rules: [your files](../../docs/your-files.md).

## Optional enhanced audio

The F12 menu, *Sound+Sprites*, has **FM sound** and **PSG sound**, each on or off (both on by default).

## State

Tested on the board by the author: works.
