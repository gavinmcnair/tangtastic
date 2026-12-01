# The menu

The core the Tang starts with. It lists the systems and games your server and card
hold, starts them, and holds the settings: screen size, Wi-Fi, server, Bluetooth.
A small RISC-V processor (PicoRV32) draws it and plays optional music; the system
software on the Pico fetches the files and loads the cores.

![Systems](../../docs/images/menu-systems.png)
![A system's folder](../../docs/images/menu-folder.png)

Left alone it shows one of its visualisations:

![Visualisations](../../docs/images/menu-visuals.png)

These pictures are drawn on a computer from the menu's own program, with a server
folder holding only free software.

## Origin

Written for this project. It speaks the MiSTle FPGA Companion's link
([MiSTle-Dev](https://github.com/MiSTle-Dev)) and uses:

| Part | From |
|---|---|
| processor | [YosysHQ/picorv32](https://github.com/YosysHQ/picorv32) (ISC), `deps/picorv32` |
| HDMI | [hdl-util/hdmi](https://github.com/hdl-util/hdmi) (MIT or Apache-2.0), `hdmi/` |
| SPI, SD card and overlay modules | [MiSTle-Dev/NanoMig](https://github.com/MiSTle-Dev/NanoMig) and [MiSTeryNano](https://github.com/MiSTle-Dev/MiSTeryNano), as submodules |

## Build

    git submodule update --init --depth 1
    python3 shared/fetch.py
    cd cores/loader && ./build.sh        # -> out/loader.bin and out/loader.sum
    mkdir -p ../../sdcard
    cp out/loader.bin out/loader.sum ../../sdcard/

Needs Gowin, Python 3, and clang and lld for RISC-V ([building](../../docs/building.md)).

## Licence

The files written for this project are under the Zero-Clause BSD licence
(`LICENSE`) unless a header says otherwise. The built menu includes SD card code
that is GPL-3.0 in origin, so pass the **built** menu on under GPL-3.0 with this
source. The MiSTle modules it is built with carry no licence file in their
repositories; they are not copied here. The menu's changes to two of them are
kept as the new lines only (`*.delta`) and applied by `shared/fetch.py`.

## State

In daily use on the board.
