#!/bin/sh
# Rebuilds vendor/ from the pinned upstream commits and checks every file
# against vendor/MANIFEST.sha256. Only needed if vendor/ is missing or doubted.
#   tools/fetch_upstream.sh            fetch and verify
#   tools/fetch_upstream.sh --verify   verify what is in vendor/, no network
set -eu
cd "$(dirname "$0")/.."

OPGBC_URL=https://github.com/LakoMoor/open-pocket-gbc.git
OPGBC_REV=865574cf0c5d9c5dfb2b850a8019dd04cab8979f
MISTERY_URL=https://github.com/MiSTle-Dev/MiSTeryNano.git
MISTERY_REV=6c641e48691e21371f2e514087345b56ba7c8ce4
NANOMIG_URL=https://github.com/MiSTle-Dev/NanoMig.git
NANOMIG_REV=55628ba7a0ad6c30bd726a732319fb60f2f774ea

if [ "${1:-}" != "--verify" ]; then
    tmp=$(mktemp -d)
    trap 'rm -rf "$tmp"' EXIT
    fetch() {   # name url commit
        git init -q "$tmp/$1"
        git -C "$tmp/$1" remote add origin "$2"
        git -C "$tmp/$1" fetch -q --depth 1 origin "$3"
        git -C "$tmp/$1" checkout -q FETCH_HEAD
    }
    fetch opgbc "$OPGBC_URL" "$OPGBC_REV"
    fetch mistery "$MISTERY_URL" "$MISTERY_REV"
    fetch nanomig "$NANOMIG_URL" "$NANOMIG_REV"
    grep -v '^#' vendor/files.txt | while read -r repo file; do
        [ -n "$repo" ] || continue
        mkdir -p "vendor/$repo/$(dirname "$file")"
        cp "$tmp/$repo/$file" "vendor/$repo/$file"
    done
fi

(cd vendor && shasum -a 256 -c --quiet MANIFEST.sha256)
echo "vendor/: $(grep -c . vendor/MANIFEST.sha256) files match MANIFEST.sha256"
