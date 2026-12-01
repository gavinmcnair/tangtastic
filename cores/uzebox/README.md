# Uzebox

A port to the Tang Nano 20K with this repository's menu and system software.

![Uzebox](../../docs/images/uzebox.png)

Pictures: Bugz and Laser Puzzle by Matt Pandina (GPL-3.0), in simulation.

## Where it comes from

| Origin | Commit |
|---|---|
| [danboid/UzeTang](https://github.com/danboid/UzeTang) | `8a326962f14b` |

All credit for the machine belongs to those projects and the work they build on.
The changes here fit it to a different menu and system software, so this copy is
maintained separately; report faults in it here, not upstream.

## Licence

GPL-3.0-or-later; HDMI modules MIT or Apache-2.0; Bootloader5 (in program memory) GPL-3.0, source in github.com/Uzebox/uzebox.
See `LICENSE` in this folder. File headers take precedence.

## Getting it

In `release/tang-cores.tar.gz`; `server/make_folder.py` puts it in your folder.

Build (see [building](../../docs/building.md)):

    python3 shared/fetch.py            # the shared SD card files
    cd cores/uzebox && ./build.sh
    mkdir -p "../../sdcard/Uzebox"
    cp out/uzebox.bin "../../sdcard/Uzebox/boot.core"

## Your files

`.uze` games (and a game's card image) in `Uzebox/disk/`. Many Uzebox games are free software; check each one's licence.

Folder rules: [your files](../../docs/your-files.md).

## State

Tested on the board by the author: works.
