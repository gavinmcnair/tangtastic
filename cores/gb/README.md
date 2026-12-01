# Game Boy and Game Boy Color

A port to the Tang Nano 20K with this repository's menu and system software.

![Game Boy and Game Boy Color](../../docs/images/gameboy.png)

Pictures: µCity by AntonioND (GPL-3.0) and Libbet and the Magic Floor by Damian Yerrick (zlib).

## Where it comes from

| Origin | Commit |
|---|---|
| [LakoMoor/open-pocket-gbc (the MiSTer Game Boy logic adapted to Gowin)](https://github.com/LakoMoor/open-pocket-gbc) | `865574cf0c5d` |

All credit for the machine belongs to those projects and the work they build on.
The changes here fit it to a different menu and system software, so this copy is
maintained separately; report faults in it here, not upstream.

## Licence

GPL-3.0, with SameBoy boot ROMs under the MIT licence. Texts in `licences/`.
See `LICENSE` in this folder. File headers take precedence.

## Getting it

In `release/tang-cores.tar.gz`; `server/make_folder.py` puts it in your folder.

Build (see [building](../../docs/building.md)):

    cd cores/gb
    ./build.sh                 # fetches vendor/ the first time
    mkdir -p "../../sdcard/Game Boy"
    cp out/gameboy.bin "../../sdcard/Game Boy/boot.core"

## Your files

`.gb` and `.gbc` in `Game Boy/disk/`. No boot ROM of yours is needed. Saves are made on the card.

Folder rules: [your files](../../docs/your-files.md).

## State

Games and battery saves have worked on the board. Colour games have not been reported.
