#!/bin/sh
# Copies every source of a file list into one flat folder with the memory
# images beside them (Gowin resolves $readmem paths relative to the source).
# usage: assemble.sh LIST DEST        LIST lines: "v path", paths relative to
#        nanodeco/, with $JTCORES meaning vendor/jtcores
set -eu
N=$(cd "$(dirname "$0")/.." && pwd)
LIST=$1 DEST=$2
rm -rf "$DEST"; mkdir -p "$DEST/inc"
: > "$DEST/list.txt"
grep '^v ' "$LIST" | while read -r _ f; do
    case $f in \$JTCORES/*) p="$N/vendor/jtcores/${f#\$JTCORES/}";; *) p="$N/$f";; esac
    b=$(basename "$p")
    [ -e "$DEST/$b" ] && { echo "assemble: two sources called $b" >&2; exit 1; }
    cp "$p" "$DEST/$b"
    echo "$b" >> "$DEST/list.txt"
done
cp "$N"/vendor/jtcores/modules/jtframe/hdl/inc/* "$DEST/inc/"
cp "$N"/upstream/gen/*.vh "$N"/upstream/gen/*.inc "$DEST/inc/"
cp "$N"/upstream/gen/*.hex "$N"/upstream/gen/*.uc "$DEST/"
cp "$N"/vendor/jtcores/modules/fx68k/hdl/*.mem "$DEST/"
# this port's generated files take the place of upstream's
cp "$N"/gen/*.vh "$DEST/inc/"
cp "$N"/gen/*.uc "$N"/gen/config.hex "$DEST/"
# changes to upstream sources
for q in "$N"/patches/*.patch; do
    [ -e "$q" ] || continue
    b=$(sed -n '2s#^+++ b/\([^[:space:]]*\).*#\1#p' "$q")
    [ -n "$b" ] && [ -e "$DEST/$b" ] || { echo "assemble: patch for a source not listed: $q" >&2; exit 1; }
    patch -s --binary -d "$DEST" -p1 < "$q"
done
