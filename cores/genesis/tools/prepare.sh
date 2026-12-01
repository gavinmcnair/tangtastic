#!/bin/sh
# Makes gen/: a copy of the pinned sources with our patches applied, and the
# configuration ROM. upstream/ is never changed.
set -eu
cd "$(dirname "$0")/.."
[ -f upstream/genthang/src/system.sv ] || tools/fetch_upstream.sh
shasum -a 256 -c --quiet tools/upstream.sha256
rm -rf gen/src gen/nanomig
mkdir -p gen/src gen/nanomig
cp -R upstream/genthang/src/. gen/src/
cp upstream/nanomig/*.v gen/nanomig/
cp upstream/mega20k/jt12_genmix_small.v gen/src/jt12_genmix_small.v
for p in patches/[0-9]*.patch; do
    patch -s -d gen/src -p1 < "$p"
done
for p in patches/nanomig-*.patch; do
    patch -s -d gen/nanomig -p1 < "$p"
done
python3 tools/make_config.py
python3 tools/make_quirks.py > /dev/null
echo "gen/ ready"
