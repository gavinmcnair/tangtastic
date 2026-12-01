#!/bin/sh
# gen/uzetang = vendor/uzetang (pristine upstream) + patches/uzetang.patch
set -eu
cd "$(dirname "$0")/.."
rm -rf gen/uzetang
mkdir -p gen
cp -R vendor/uzetang gen/uzetang
patch -s -d gen/uzetang -p2 < patches/uzetang.patch
