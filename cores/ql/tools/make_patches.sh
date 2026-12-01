#!/bin/sh
# Writes patches/: every change to NanoQL, as the difference between
# upstream/NanoQL/src and the changed copy in rtl/ (which is what is built).
set -eu
cd "$(dirname "$0")/.."
rm -rf patches; mkdir -p patches
for f in rtl/*.sv; do
    n=$(basename "$f")
    u=$(find upstream/NanoQL/src -name "$n")
    [ -n "$u" ] || continue
    diff -u --label "a/${u#upstream/NanoQL/}" --label "b/rtl/$n" "$u" "$f" \
        > "patches/${n%.sv}.patch" || true
    [ -s "patches/${n%.sv}.patch" ] || rm "patches/${n%.sv}.patch"
done
ls patches
