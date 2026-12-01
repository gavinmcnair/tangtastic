# ZX Spectrum (with fast tape loading)

A port to the Tang Nano 20K with this repository's menu and system software.

## Where it comes from

| Origin | Commit |
|---|---|
| [MiSTle-Dev/zx-spectrum v1.1.1](https://github.com/MiSTle-Dev/zx-spectrum) | `37cc8a05821f` |

All credit for the machine belongs to those projects and the work they build on.
The changes here fit it to a different menu and system software, so this copy is
maintained separately; report faults in it here, not upstream.

## Licence

The upstream repository has no licence file. File headers: GPL-2.0 or 3.0 or later, BSD-style, and one keyboard file for non-commercial use only. The core includes the Sinclair 48K ROM (copyright Amstrad). This port's own files: GPL-3.0-or-later.
See `LICENSE` in this folder. File headers take precedence.

## Getting it

Source only: no ready-made file here, because the built core contains a ROM and non-commercial code. Build it yourself. (`make_folder.py --upstream` fetches the upstream project's own release instead, without fast loading.)

Build (see [building](../../docs/building.md)):

    python3 shared/fetch.py spectrum
    cd cores/spectrum && ./build.sh
    mkdir -p "../../sdcard/ZX Spectrum"
    cp out/spectrum.bin "../../sdcard/ZX Spectrum/boot.core"

## Your files

`.tap` tapes in `ZX Spectrum/disk/`.

Folder rules: [your files](../../docs/your-files.md).

## Optional enhanced audio

The F12 menu has **Sound**: Original (the default), Clean, Wide, Hollow, Echo and Bass. Kept by *Save settings*.

## State

Tested on the board by the author: works.
