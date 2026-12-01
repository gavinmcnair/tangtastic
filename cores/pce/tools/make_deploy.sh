#!/bin/sh
# Puts the built core and the licence texts into deploy/, laid out as the web
# server's cores/ folder. No game is copied: the games are the user's own.
set -eu
cd "$(dirname "$0")/.."
[ -f out/pce.bin ] || { echo "out/pce.bin missing: run ./build.sh first" >&2; exit 1; }
rm -rf deploy
d="deploy/PC Engine"
mkdir -p "$d/disk"
cp out/pce.bin "$d/boot.core"
cp licences/*.txt deploy/
( cd deploy && find . -type f ! -name SHA256SUMS | LC_ALL=C sort | tr '\n' '\0' |
  xargs -0 shasum -a 256 > SHA256SUMS )
find deploy -type f | LC_ALL=C sort
