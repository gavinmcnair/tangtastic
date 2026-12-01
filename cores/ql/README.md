# Sinclair QL

A port to the Tang Nano 20K with this repository's menu and system software.

![Sinclair QL](../../docs/images/ql.png)

Picture: Minerva and this project's demos, in simulation.

## Where it comes from

| Origin | Commit |
|---|---|
| [pR-0000/NanoQL v0.3.9](https://github.com/pR-0000/NanoQL) | `3f8e88c87844` |
| [MarcelKilgus/Minerva (a free QL ROM, put into the disk files, not into the core)](https://github.com/MarcelKilgus/Minerva) | `29e5365f6c03` |

All credit for the machine belongs to those projects and the work they build on.
The changes here fit it to a different menu and system software, so this copy is
maintained separately; report faults in it here, not upstream.

## Licence

GPL-3.0 (NanoQL and this port). Minerva is GPL-2.0.
See `LICENSE` in this folder. File headers take precedence.

## Getting it

In `release/tang-cores.tar.gz`; `server/make_folder.py` puts it in your folder. The ready-made core holds no QL ROM.

Build (see [building](../../docs/building.md)):

    python3 shared/fetch.py ql
    cd cores/ql && ./build.sh
    mkdir -p "../../sdcard/Sinclair QL"
    cp out/ql.bin "../../sdcard/Sinclair QL/boot.core"
    cp -R "deploy/Sinclair QL/disk" "../../sdcard/Sinclair QL/"   # Minerva and demos

## Your files

Disk files in `Sinclair QL/disk/`. The build makes a SuperBASIC entry and demo cartridges around Minerva, so you need a build (or your own QL ROM) before the machine does anything.

Folder rules: [your files](../../docs/your-files.md).

## State

Tested on the board by the author: works.
