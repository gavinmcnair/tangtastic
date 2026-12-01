# BBC Micro

A port to the Tang Nano 20K with this repository's menu and system software.

## Where it comes from

| Origin | Commit |
|---|---|
| [hoglet67/BeebFpga](https://github.com/hoglet67/BeebFpga) | `9b73fea2c7b2` |

All credit for the machine belongs to those projects and the work they build on.
The changes here fit it to a different menu and system software, so this copy is
maintained separately; report faults in it here, not upstream.

## Licence

Mixed: several upstream files allow non-commercial use only, others state nothing. The ROMs are Acorn's and others'.
See `LICENSE` in this folder. File headers take precedence.

## Getting it

Source only: no ready-made file here, because of the non-commercial and unstated terms. Build it yourself.

Build (see [building](../../docs/building.md)):

    python3 shared/fetch.py            # the shared SD card files
    cd cores/bbc && ./build.sh         # fetches upstream/ the first time
    mkdir -p "../../sdcard/BBC Micro" "../../sdcard/BBC Micro/flash_layout"
    cp out/bbc.bin "../../sdcard/BBC Micro/boot.core"
    cp gen/beeb_roms.bin "../../sdcard/BBC Micro/flash_layout/beeb_mmfs_0x600000.rom"

## Your files

`.ssd` and `.dsd` discs in `BBC Micro/disk/`; the ROM image above in `flash_layout/`.

Folder rules: [your files](../../docs/your-files.md).

## Optional enhanced audio

The F12 menu, *Picture and sound*, has **Sound**: Original (the default, the core's output unchanged), Clean, Wide, Hollow, Echo and Bass. Kept by *Save settings*.

## State

Tested on the board by the author: works.
