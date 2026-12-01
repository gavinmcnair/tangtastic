#!/bin/sh
# deploy/<System>/: each built core, its game files made from the user's own
# sets, and the licence notes. Run after ./build.sh (and ./build.sh dkong).
#   [DEPLOY_DK=1] tools/make_deploy.sh [ROMDIR]   (default ~/roms/arcade, read only)
# Donkey Kong is put into deploy/ only when asked for with DEPLOY_DK=1: that is
# for a build whose comparison with MAME has passed (sim/dkong_cmp.sh and
# sim/system.sh dkong). Its bitstream is written as boot.core.candidate, for the
# main session to publish.
#
# Donkey Kong's jump and stomp sounds are recorded from the installed MAME
# (without a window or sound output) into gen/dk_samples.bin the first time.
set -eu
cd "$(dirname "$0")/.."
roms=${1:-$HOME/roms/arcade}
[ -f out/arcade.bin ] || { echo "no out/arcade.bin: run ./build.sh" >&2; exit 1; }

notices() {   # destination folder, source files...
    dest=$1; shift
    mkdir -p "$dest"
    cp LICENCES.md "$dest/LICENCES.md"
    # the notices the BSD-like licences ask to be reproduced with a
    # synthesised form
    for f in "$@"; do
        sed -n '/^library/q;/^module/q;p' "$f" | tr -d '\r' > "$dest/$(basename "${f%.*}").txt"
    done
}

mkdir -p deploy/Arcade/disk
cp out/arcade.bin deploy/Arcade/boot.core
python3 tools/make_arc.py "$roms" deploy/Arcade/disk Galaxian Frogger
notices deploy/Arcade/licences vendor/scramble/scramble.vhd \
    vendor/scramble/T80/T80.vhd vendor/scramble/YM2149_linmix_sep.vhd \
    vendor/galaxian/mc_sound_b.vhd
(cd deploy/Arcade && shasum -a 256 boot.core disk/*.arc)

if [ "${DEPLOY_DK:-0}" = 1 ]; then
    [ -f out/dkong.bin ] || { echo "no out/dkong.bin: run ./build.sh dkong" >&2; exit 1; }
    dk="deploy/Donkey Kong"
    mkdir -p "$dk/disk" gen
    cp out/dkong.bin "$dk/boot.core.candidate"
    [ -f gen/dk_samples.bin ] ||
        python3 tools/make_dk_samples.py "$roms" gen/dk_samples.bin
    python3 tools/make_arc.py "$roms" "$dk/disk" "Donkey Kong" \
        --samples gen/dk_samples.bin
    notices "$dk/licences" vendor/dkong/t48/t48_core.vhd \
        vendor/dkong/T80/T80.vhd vendor/dkong/dkong_top.v \
        vendor/dkong/mister-discrete/dk_walk.sv
    (cd "$dk" && shasum -a 256 boot.core.candidate disk/*.arc)
fi
