#!/bin/sh
# gen/: the sources as built (vendor/ with patches/ applied), the tables and the
# two menus. A file is replaced in one step and only when it changes, so two
# builds may run this at the same time.
set -eu
cd "$(dirname "$0")/.."
(cd vendor && shasum -a 256 -c ../tools/vendor.sha256 > /dev/null) ||
    { echo "vendor/ differs from tools/vendor.sha256" >&2; exit 1; }

make_one() {   # source, destination, patch (used if it exists)
    mkdir -p "$(dirname "$2")"
    tmp="$2.new.$$"
    LC_ALL=C tr -d '\r' < "$1" > "$tmp"
    if [ -f "$3" ]; then
        patch -s "$tmp" < "$3" || { echo "patch $3 does not apply" >&2; exit 1; }
        [ ! -f "$tmp.orig" ] || rm "$tmp.orig"
    fi
    if cmp -s "$tmp" "$2"; then rm "$tmp"; else mv "$tmp" "$2"; fi
}

# Galaxian and Frogger
for f in vendor/scramble/*.vhd vendor/scramble/T80/*.vhd; do
    r=${f#vendor/scramble/}
    make_one "$f" "gen/vhdl/$r" "patches/$(basename "$r" .vhd).patch"
done
# Donkey Kong
(cd vendor/dkong && find . -type f) | while read -r f; do
    r=${f#./}
    make_one "vendor/dkong/$r" "gen/dkong/$r" "patches/dkong/$(printf '%s' "$r" | tr / _).patch"
done
python3 tools/make_tables.py > /dev/null
python3 tools/make_config.py
python3 tools/make_config.py config/dkong.xml gen/dkong
