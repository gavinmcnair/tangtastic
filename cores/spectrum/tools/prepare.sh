#!/bin/sh
# gen/src = upstream/src (unchanged) + patches/ + rtl/. Nothing is deleted:
# every file is copied over what is there.
set -eu
cd "$(dirname "$0")/.."
python3 -I tools/trap_rom.py
mkdir -p gen/src
cp -R upstream/src/. gen/src/
for p in patches/*.patch; do
    patch -s -p1 -d gen < "$p" || { echo "FAIL: $p does not apply" >&2; exit 1; }
done
cp rtl/fast_load.v rtl/trap_rom.vh gen/src/
# the improved sound and its tables ($readmemh paths are beside the source)
cp rtl/sound.v rtl/sound_fx.v rtl/sound_fir.mem rtl/sound_wave.hex rtl/sound_bass.hex gen/src/
