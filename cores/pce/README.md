# PC Engine / TurboGrafx-16

A port to the Tang Nano 20K with this repository's menu and system software.

## Where it comes from

| Origin | Commit |
|---|---|
| [terracide303/PCEHeroTN-Beta (RC3 source)](https://github.com/terracide303/PCEHeroTN-Beta) | `ac9872436a79` |

All credit for the machine belongs to those projects and the work they build on.
The changes here fit it to a different menu and system software, so this copy is
maintained separately; report faults in it here, not upstream.

## Licence

Several parts of the console, upstream, state no licence.
See `LICENSE` in this folder. File headers take precedence.

## Getting it

Source only: no ready-made file here, because parts of it state no licence. Build it yourself.

Build (see [building](../../docs/building.md)):

    python3 shared/fetch.py pce
    cd cores/pce && ./build.sh
    mkdir -p "../../sdcard/PC Engine"
    cp out/pce.bin "../../sdcard/PC Engine/boot.core"

## Your files

`.pce` cards in `PC Engine/disk/`.

Folder rules: [your files](../../docs/your-files.md).

## State

Tested on the board by the author: works.
