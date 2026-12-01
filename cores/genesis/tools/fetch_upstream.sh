#!/bin/sh
# Fetches the pinned third-party sources into upstream/ (unchanged) and checks
# them against tools/upstream.sha256.
#
#   tools/fetch_upstream.sh           from GitHub
#   MD_LOCAL=1 tools/fetch_upstream.sh   NanoMig from ../amiga500/upstream
#
# Our changes are in patches/ and are applied to a copy by tools/prepare.sh;
# nothing in upstream/ is ever edited. No project build script is run here.
set -eu
here=$(cd "$(dirname "$0")/.." && pwd)

GT_URL=https://github.com/shawnchivers/genthang.git
GT_REV=4f7687282e2df1acc9a31a462a1744c980f1a4f7      # v1.9.7
NM_URL=https://github.com/MiSTle-Dev/NanoMig.git
NM_REV=55628ba7a0ad6c30bd726a732319fb60f2f774ea
M20_URL=https://github.com/john3dc/mega20k.git
M20_REV=d7ec64133fa8db4cf7a4b69e5b2b02a04571ccd1

mkdir -p "$here/work"
tmp=$(mktemp -d "$here/work/fetch.XXXXXX")
trap 'rm -rf "$tmp"' EXIT

fetch() {   # url rev dir
    git init -q "$3"
    git -C "$3" fetch -q --depth 1 "$1" "$2"
    git -C "$3" checkout -q FETCH_HEAD
    [ "$(git -C "$3" rev-parse HEAD)" = "$2" ] || { echo "wrong commit for $1" >&2; exit 1; }
}

mkdir -p "$here/upstream"
fetch "$GT_URL" "$GT_REV" "$tmp/gt"
rm -rf "$here/upstream/genthang"
mkdir -p "$here/upstream/genthang"
for f in src verilator tests firmware/firmware.c build.sh build.tcl build_config.tcl \
         LICENSE THIRD_PARTY.md README.md VERSION; do
    mkdir -p "$here/upstream/genthang/$(dirname "$f")"
    cp -R "$tmp/gt/$f" "$here/upstream/genthang/$f"
done

if [ "${MD_LOCAL:-0}" = 1 ]; then
    nm="$here/../amiga500/upstream"
    [ "$(git -C "$nm" rev-parse HEAD)" = "$NM_REV" ] || { echo "cores/amiga500/upstream is at another commit" >&2; exit 1; }
else
    fetch "$NM_URL" "$NM_REV" "$tmp/nm"
    nm="$tmp/nm"
fi
rm -rf "$here/upstream/nanomig"
mkdir -p "$here/upstream/nanomig"
for f in mcu_spi.v sd_card.v sd_rw.v sdcmd_ctrl.v; do
    cp "$nm/src/misc/$f" "$here/upstream/nanomig/$f"
done

fetch "$M20_URL" "$M20_REV" "$tmp/m20"
rm -rf "$here/upstream/mega20k"
mkdir -p "$here/upstream/mega20k"
cp "$tmp/m20/src/rtl/jt12_genmix_small.v" "$tmp/m20/LICENSE" "$tmp/m20/THIRD-PARTY.txt" \
   "$here/upstream/mega20k/"

cd "$here"
if [ -f tools/upstream.sha256 ]; then
    shasum -a 256 -c --quiet tools/upstream.sha256
    echo "upstream/ fetched, checksums match"
else
    find upstream -type f | LC_ALL=C sort | xargs shasum -a 256 > tools/upstream.sha256
    echo "upstream/ fetched, tools/upstream.sha256 written"
fi
