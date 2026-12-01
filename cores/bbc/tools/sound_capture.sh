#!/bin/sh
# Sound chip writes from a disc in MAME (no window, no sound output).
#   tools/sound_capture.sh disc.ssd name seconds [KEYS] [work folder]
# Writes sim/sound/captures/<name>.txt; MAME's own sound and a picture every
# five seconds go to the work folder.  See sim/mame/mkroms.py for KEYS.
set -e
cd "$(dirname "$0")/.."
BBC=$PWD
DISK=$(cd "$(dirname "$1")" && pwd)/$(basename "$1"); NAME=$2; SECS=$3; KEYS=$4
W=${5:-$BBC/sim/sound/out_capture}
mkdir -p "$W/$NAME" "$BBC/sim/sound/captures"
[ -f "$W/mame/tube.rom" ] || python3 -B sim/mame/mkroms.py "$W/mame" > /dev/null
cp upstream/roms/bbcb/MMFS/M/SWMMFS.rom "$W/$NAME/mmfs.rom"
cd "$W/$NAME"
DISK="$DISK" KEYS="$KEYS" SECS=$SECS SNAP=${SNAP:-5} WRITES="$BBC/sim/sound/captures/$NAME.txt" \
SDL_VIDEODRIVER=dummy SDL_VIDEO_DRIVER=dummy SDL_AUDIODRIVER=dummy \
nice -n 15 mame bbcb -rompath "$W/mame/roms" -fdc "" -rom1 "$W/$NAME/mmfs.rom" \
    -video none -sound none -wavwrite "$W/$NAME/mame.wav" -samplerate 48000 \
    -skip_gameinfo -nothrottle -autoboot_delay 0 -autoboot_script "$BBC/sim/sound/capture.lua" \
    -cfg_directory cfg -nvram_directory nvram -snapshot_directory snap -noreadconfig > mame.log 2>&1
wc -l "$BBC/sim/sound/captures/$NAME.txt"
