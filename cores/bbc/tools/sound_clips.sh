#!/bin/sh
# Stage 1's WAV files to choose from, in deploy/sound_clips/ (written, never
# played; the floating point model). The sound as built: sound_built_clips.sh.
#   tools/sound_clips.sh [work folder]
set -e
cd "$(dirname "$0")/.."
W=${1:-sim/sound/out_capture}; mkdir -p "$W" deploy/sound_clips
c++ -O2 -std=c++17 -o "$W/sound_model" tools/sound_model.cpp
clip() { nice -n 15 "$W/sound_model" "sim/sound/captures/$2.txt" "$3" "$4" "deploy/sound_clips/$1"; }
clip citadel2_tune_drums   citadel2  1.8  16
clip repton_tune           repton   62    16
clip frak_tune             frak     22    16
clip droid_effects         droid    70    16
clip thrust_effects        thrust   40    16
clip repton3_samples       repton3  72    12
clip made_high_tones       made_high_tones 0 13
# the extras only where they show something; only this model's own two are
# removed (other files in extras/ are mock-ups the user listened to: kept)
for f in deploy/sound_clips/extras/*_x_pan.wav deploy/sound_clips/extras/*_x_echo_drums.wav; do
    case ${f##*/} in
    citadel2_*|thrust_*x_echo_drums*|repton_tune_x_pan*) ;;
    *) rm -f "$f" ;;
    esac
done
