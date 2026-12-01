# ZX81 and ZX80

A port to the Tang Nano 20K with this repository's menu and system software.

## Where it comes from

| Origin | Commit |
|---|---|
| [MiSTer-devel/ZX81_MiSTer](https://github.com/MiSTer-devel/ZX81_MiSTer) | `9b24af6d924f` |

All credit for the machine belongs to those projects and the work they build on.
The changes here fit it to a different menu and system software, so this copy is
maintained separately; report faults in it here, not upstream.

## Licence

The upstream repository has no licence file; its files state GPL-2.0-or-later or BSD-style. The ROMs it builds in are Sinclair's. The port: GPL. The programs in `software/` are CC0.
See `LICENSE` in this folder. File headers take precedence.

## Getting it

Source only: no ready-made file here, because the built core contains the Sinclair ROMs. Build it yourself.

Build (see [building](../../docs/building.md)):

    python3 shared/fetch.py            # the shared SD card files
    cd cores/zx81 && ./build.sh        # fetches upstream/ the first time
    mkdir -p "../../sdcard/ZX81"
    cp out/zx81.bin "../../sdcard/ZX81/boot.core"

## Your files

`.p` programs in `ZX81/disk/`.

Folder rules: [your files](../../docs/your-files.md).

## State

Tested on the board by the author: works.
