#!/bin/sh
# Writes patches/: the difference between upstream and work/src, one file each.
set -e
cd "$(dirname "$0")/.."
rm -rf patches
mkdir -p patches
(cd work/src && find . -type f ! -name background.txt | sed 's|^\./||' | LC_ALL=C sort) |
while read -r f; do
    [ -f "upstream/src/$f" ] || { echo "work/src/$f is not an upstream file" >&2; exit 1; }
    if ! cmp -s "upstream/src/$f" "work/src/$f"; then
        name=$(echo "$f" | tr '/' '_')
        diff -u --label "a/src/$f" --label "b/src/$f" "upstream/src/$f" "work/src/$f" \
            > "patches/$name.patch" || [ $? -eq 1 ]
        echo "patches/$name.patch"
    fi
done
