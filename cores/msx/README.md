# MSX2+

A port to the Tang Nano 20K with this repository's menu and system software.

## Where it comes from

| Origin | Commit |
|---|---|
| [RetroSilicon/MSXnano (branch standalone)](https://github.com/RetroSilicon/MSXnano) | `38eb7cdce4a2` |

All credit for the machine belongs to those projects and the work they build on.
The changes here fit it to a different menu and system software, so this copy is
maintained separately; report faults in it here, not upstream.

## Licence

GPL-3.0 upstream, which also carries Panasonic and Microsoft ROMs that its licence cannot cover.
See `LICENSE` in this folder. File headers take precedence.

## Getting it

Source only: no ready-made file here, because the built core contains those ROMs. Build it yourself.

Build (see [building](../../docs/building.md)):

    python3 shared/fetch.py msx
    cd cores/msx && ./build.sh
    mkdir -p "../../sdcard/MSX"
    cp out/msx.bin "../../sdcard/MSX/boot.core"

## Your files

`.rom`, `.mx2`, `.dsk` in `MSX/disk/`; the Nextor disk ROM in `MSX/flash_layout/nextor_wondertang_0x500000.bin` (the upstream project ships it).

Folder rules: [your files](../../docs/your-files.md).

## State

BASIC works on the board; games and disks not reported.
