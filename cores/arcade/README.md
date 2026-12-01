# Arcade (Galaxian, Frogger) and Donkey Kong

A port to the Tang Nano 20K with this repository's menu and system software.

## Where it comes from

| Origin | Commit |
|---|---|
| [MiSTer-devel/Arcade-Scramble_MiSTer](https://github.com/MiSTer-devel/Arcade-Scramble_MiSTer) | `52b7b50711cb` |
| [MiSTer-devel/Arcade-Galaxian_MiSTer](https://github.com/MiSTer-devel/Arcade-Galaxian_MiSTer) | `e6b4dc5e7a89` |
| [MiSTer-devel/Arcade-DonkeyKong_MiSTer](https://github.com/MiSTer-devel/Arcade-DonkeyKong_MiSTer) | `737a576b0b55` |

All credit for the machine belongs to those projects and the work they build on.
The changes here fit it to a different menu and system software, so this copy is
maintained separately; report faults in it here, not upstream.

## Licence

Parts are free for non-commercial use only and some contain recorded game sound; this cannot be combined with GPL code and published.
See `LICENSE` in this folder. File headers take precedence.

## Getting it

Source only: no ready-made file here, because of those terms. Build it yourself.

Build (see [building](../../docs/building.md)):

    python3 shared/fetch.py arcade
    cd cores/arcade && ./build.sh      # Galaxian and Frogger -> out/arcade.bin
    ./build.sh dkong                   # Donkey Kong          -> out/dkong.bin
    mkdir -p "../../sdcard/Arcade/disk" "../../sdcard/Donkey Kong/disk"
    cp out/arcade.bin "../../sdcard/Arcade/boot.core"
    cp out/dkong.bin "../../sdcard/Donkey Kong/boot.core"
    python3 tools/make_arc.py YOUR_MAME_ROMS gen/games   # galaxian.zip, frogger.zip, dkong.zip
    cp gen/games/Galaxian.arc gen/games/Frogger.arc "../../sdcard/Arcade/disk/"
    cp "gen/games/Donkey Kong.arc" "../../sdcard/Donkey Kong/disk/"

## Your files

Your own arcade sets as `.arc` files in `Arcade/disk/` and `Donkey Kong/disk/`.

Folder rules: [your files](../../docs/your-files.md).

## State

Donkey Kong works on the board; Galaxian and Frogger not reported.
