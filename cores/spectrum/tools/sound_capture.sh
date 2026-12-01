#!/bin/sh
# Captures speaker data from MAME (tools/sound_capture.lua), headless: no
# window, no sound.
#   tools/sound_capture.sh <workdir> <name> <frames> <keys> [mame media args...]
# <workdir> holds roms/spectrum/spectrum.rom (the 48K ROM); the capture goes to
# <workdir>/<name>.txt and pictures to <workdir>/snap_<name>/.  TAPE=1 also
# records the tape input.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
work=$1 name=$2 frames=$3 keys=$4
shift 4
export SDL_VIDEODRIVER=dummy SDL_VIDEO_DRIVER=dummy
cd "$work"
OUT="$PWD/$name.txt" FRAMES=$frames KEYS=$keys nice -n 15 mame spectrum -bios en \
    -rompath roms -homepath . -cfg_directory cfg -nvram_directory nv \
    -input_directory inp -state_directory sta -diff_directory diff \
    -video none -sound none -nothrottle -skip_gameinfo -noreadconfig \
    -autoboot_delay 0 -autoboot_script "$here/sound_capture.lua" \
    -snapshot_directory "snap_$name" "$@" > "$name.log" 2>&1
wc -l "$name.txt"
