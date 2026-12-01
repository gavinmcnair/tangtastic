# Master System and Game Gear

A port to the Tang Nano 20K with this repository's menu and system software.

## Where it comes from

| Origin | Commit |
|---|---|
| [Schmiddty/SMSTangNano20k](https://github.com/Schmiddty/SMSTangNano20k) | `5684d309f91f` |

All credit for the machine belongs to those projects and the work they build on.
The changes here fit it to a different menu and system software, so this copy is
maintained separately; report faults in it here, not upstream.

## Licence

The fork is GPL-3.0, but includes video files without a licence and an FM sound core that forbids commercial use.
See `LICENSE` in this folder. File headers take precedence.

## Getting it

Source only: no ready-made file here, because of those parts. Build it yourself.

Build (see [building](../../docs/building.md)):

    python3 shared/fetch.py            # the shared SD card files
    cd cores/sms && ./build.sh         # fetches upstream/ the first time
    mkdir -p "../../sdcard/Master System" "../../sdcard/Game Gear"
    cp out/sms.bin "../../sdcard/Master System/boot.core"
    cp out/sms.bin "../../sdcard/Game Gear/boot.core"

## Your files

`.sms` in `Master System/disk/`, `.gg` in `Game Gear/disk/`. One core serves both folders.

Folder rules: [your files](../../docs/your-files.md).

## Optional enhanced audio

The F12 menu has **FM sound** on or off (on by default), and a volume setting. It applies to the Game Gear too.

## State

Tested on the board by the author: works.
