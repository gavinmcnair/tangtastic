# NES

A port to the Tang Nano 20K with this repository's menu and system software.

![NES](../../docs/images/nes.png)

Picture: this project's own test cartridge (`testroms/`), in simulation.

## Where it comes from

| Origin | Commit |
|---|---|
| [nand2mario/nestang](https://github.com/nand2mario/nestang) | `5b24a710b176` |

All credit for the machine belongs to those projects and the work they build on.
The changes here fit it to a different menu and system software, so this copy is
maintained separately; report faults in it here, not upstream.

## Licence

GPL-3.0.
See `LICENSE` in this folder. File headers take precedence.

## Getting it

In `release/tang-cores.tar.gz`; `server/make_folder.py` puts it in your folder.

Build (see [building](../../docs/building.md)):

    cd cores/nes
    ./build.sh                 # fetches upstream/ the first time
    mkdir -p "../../sdcard/NES"
    cp out/nes.bin "../../sdcard/NES/boot.core"

## Your files

`.nes` files in `NES/disk/`. Battery saves are made on the card.

Folder rules: [your files](../../docs/your-files.md).

## State

An earlier build ran on the board. This build has not been reported. Timing on the HDMI clock has little margin.
