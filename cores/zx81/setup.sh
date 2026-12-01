#!/bin/sh
# Fetches MiSTer-devel/ZX81_MiSTer at the pinned commit into
# upstream/ZX81_MiSTer (sources only, not the DE10 releases). Nothing in it is
# changed; tools/prepare.py makes the changed copies in gen/. Safe to run again.
set -e
cd "$(dirname "$0")"
URL=https://github.com/MiSTer-devel/ZX81_MiSTer.git
COMMIT=9b24af6d924f9032ddd4a7dee9cd52ba97d41bd2      # "Release 20260603."
DIR=upstream/ZX81_MiSTer

if [ ! -d "$DIR/.git" ]; then
    mkdir -p upstream
    git init -q "$DIR"
    git -C "$DIR" remote add origin "$URL"
fi
git -C "$DIR" config core.sparseCheckout true
printf '/rtl/\n/ZX81.sv\n/README.md\n' > "$DIR/.git/info/sparse-checkout"
if [ "$(git -C "$DIR" rev-parse -q --verify HEAD 2>/dev/null)" != "$COMMIT" ]; then
    git -C "$DIR" fetch -q --depth 1 --filter=blob:none origin "$COMMIT"
    git -C "$DIR" checkout -q --detach "$COMMIT"
fi
test "$(git -C "$DIR" rev-parse HEAD)" = "$COMMIT"
if [ -n "$(git -C "$DIR" status --porcelain)" ]; then
    echo "$DIR has local changes; it should be as fetched" >&2
    exit 1
fi
echo "upstream at $COMMIT"
