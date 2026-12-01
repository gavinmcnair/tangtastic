#!/bin/sh
# Fetches upstream BeebFpga at the pinned commit into upstream/. Nothing in it
# is changed. Safe to run again.
set -e
cd "$(dirname "$0")"
URL=https://github.com/hoglet67/BeebFpga
# branch "dev", 2026-11-11: the commit the Tang Nano 20K multiboot release
# builds (49c63cc) plus a fix to the real time clock's RAM
COMMIT=9b73fea2c7b29c65ee727af795095e0a6cdfedfd

if [ ! -d upstream/.git ]; then
    git init -q upstream
    git -C upstream remote add origin "$URL"
fi
if [ "$(git -C upstream rev-parse -q --verify HEAD 2>/dev/null)" != "$COMMIT" ]; then
    git -C upstream fetch -q --depth 1 origin "$COMMIT"
    git -C upstream checkout -q --detach "$COMMIT"
fi
test "$(git -C upstream rev-parse HEAD)" = "$COMMIT"
if [ -n "$(git -C upstream status --porcelain)" ]; then
    echo "upstream/ has local changes; it should be as fetched" >&2
    exit 1
fi
echo "upstream at $COMMIT"
