# Vectrex

A port to the Tang Nano 20K with this repository's menu and system software.

## Where it comes from

| Origin | Commit |
|---|---|
| [MiSTer-devel/Vectrex_MiSTer (read as the reference, not copied)](https://github.com/MiSTer-devel/Vectrex_MiSTer) | `master` |
| [cavnex/mc6809 (the processor, BSD)](https://github.com/cavnex/mc6809) | |
| [jotego/jt49 (sound, GPL-3.0)](https://github.com/jotego/jt49) | |

All credit for the machine belongs to those projects and the work they build on.
The changes here fit it to a different menu and system software, so this copy is
maintained separately; report faults in it here, not upstream.

## Licence

GPL-3.0; processor BSD 3-clause; HDMI MIT or Apache-2.0.
See `LICENSE` in this folder. File headers take precedence.

## Getting it

Source only: not yet tried on the board, so no ready-made file.

Build (see [building](../../docs/building.md)):

    python3 shared/fetch.py            # the shared SD card files
    cd cores/vectrex && ./build.sh      # -> out/vectrex.bin
    mkdir -p "../../sdcard/Vectrex/disk"
    cp out/vectrex.bin "../../sdcard/Vectrex/boot.core"

## Your files

Cartridge files, and your system ROM.

Folder rules: [your files](../../docs/your-files.md).

## State

Never run on the board.
