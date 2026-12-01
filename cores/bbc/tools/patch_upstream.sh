#!/bin/sh
# upstream/ stays as fetched. A file that has to differ is copied to gen/ and
# patched there; build.tcl takes it from gen/. Fails if a patch does not apply
# exactly (no fuzz).
set -e
cd "$(dirname "$0")/.."
mkdir -p gen
one() {                  # one <file in upstream/src/common> <patch>
    cp "upstream/src/common/$1" "gen/$1.part"
    patch -s -F0 "gen/$1.part" "patches/$2.patch"
    mv "gen/$1.part" "gen/$1"
}
one TMS5220.vhd        tms5220-full-fifo
one sn76489.vhd        sn76489-better-sound
one bbc_micro_core.vhd bbc_micro_core-better-sound
