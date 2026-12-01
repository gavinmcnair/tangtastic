#!/bin/sh
# gen/: the upstream video logic with the patch applied, and the menu. A file is
# replaced in one step and only when it changes.
set -eu
cd "$(dirname "$0")/.."
(cd vendor && shasum -a 256 -c ../tools/vendor.sha256 > /dev/null) ||
    { echo "vendor/ differs from tools/vendor.sha256" >&2; exit 1; }
make_one() {   # source, destination, patch
    mkdir -p "$(dirname "$2")"
    tmp="$2.new.$$"
    LC_ALL=C tr -d '\r' < "$1" > "$tmp"
    if [ -f "$3" ]; then
        patch -s "$tmp" < "$3" || { echo "patch $3 does not apply" >&2; exit 1; }
        [ ! -f "$tmp.orig" ] || rm "$tmp.orig"
    fi
    if cmp -s "$tmp" "$2"; then rm "$tmp"; else mv "$tmp" "$2"; fi
}
make_one vendor/pacman/video.v gen/video.v patches/video.v.patch
python3 tools/make_config.py > /dev/null
