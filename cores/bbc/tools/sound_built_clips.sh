#!/bin/sh
# WAV files of the sound as built, in deploy/sound_clips/built/ (written, never
# played): the six settings at the board's own level, default volume.  1 is
# Original (the floating point model of the core's unchanged output); 2-6 come
# from tools/sound_fixed.cpp, which rtl/bbc_sound.v equals sample for sample.
# The chip only: speech is not in them.
#   tools/sound_built_clips.sh [work folder]
set -e
cd "$(dirname "$0")/.."
W=${1:-sim/out/sound_clips}; OUT=deploy/sound_clips/built; mkdir -p "$W" "$OUT"
python3 -B tools/sound_ucode.py
c++ -O2 -std=c++17 -o "$W/float" tools/sound_model.cpp
c++ -O2 -std=c++17 -o "$W/fixed" tools/sound_fixed.cpp
clip() {                 # name capture start seconds
    MODEL_RAW=1 nice -n 15 "$W/float" "sim/sound/captures/$2.txt" "$3" "$4" "$W/$1"
    mv "$W/$1_raw.wav" "$OUT/$1_1_original.wav"
    n=1
    for s in clean wide hollow echo bass; do
        nice -n 15 "$W/fixed" "sim/sound/captures/$2.txt" "$3" "$4" --mode $n \
            --wav "$OUT/$1_$((n + 1))_$s.wav"
        n=$((n + 1))
    done
}
clip citadel2_tune_drums   citadel2  1.8  16
clip repton_tune           repton   62    16
clip frak_tune             frak     22    16
clip droid_effects         droid    70    16
clip thrust_effects        thrust   40    16
clip repton3_samples       repton3  72    12
clip made_high_tones       made_high_tones 0 13
