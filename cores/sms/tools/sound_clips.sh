#!/bin/sh
# Stage 1's WAV files to choose from, in deploy/sound_clips/ (written, never
# played; the floating point model).  First the captures (sim/sound/
# capture_all.sh, MAME); the two FM clips use the game bench's own sound
# (sim/out/fm/, made by sim/fmrun.sh: the real FM netlist).
#   tools/sound_clips.sh [work folder]
# Note: tools/make_deploy.sh empties deploy/; run this again after it.
set -e
cd "$(dirname "$0")/.."
W=${1:-sim/sound/out_capture}; OUT=deploy/sound_clips
mkdir -p "$W" "$OUT"
c++ -O2 -std=c++17 -Wall -o "$W/sound_model" tools/sound_model.cpp
clip() {            # name capture start seconds
    nice -n 15 "$W/sound_model" psg "sim/sound/captures/$2.txt" "$3" "$4" "$OUT" "$1"
}
fmclip() {          # name bench-run start seconds
    nice -n 15 "$W/sound_model" fm "sim/out/fm/$2/sound.wav" "sim/out/fm/$2/fm.log" "$3" "$4" "$OUT" "$1"
}
clip   gg_sonic_title          gg_sonic_title    6.5 19
clip   gg_sonic_green_hill     gg_sonic_play    32   20
clip   gg_sonic2_title         gg_sonic2        39   18
clip   gg_sonic2_stereo_demo   gg_sonic2        58   12
clip   gg_streets_of_rage      gg_streets       38   20
clip   sms_sonic_title         sms_sonic_title   0   18
clip   sms_alex_kidd           sms_alexkidd     24   20
clip   sms_shinobi_fm_off      sms_shinobi_psg  20   22
fmclip sms_shinobi_fm          shinobi_export   12   20
fmclip sms_kenseiden_fm        kenseiden_jp      7   20
