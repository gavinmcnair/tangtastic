#!/bin/sh
# Gets the sources this core is built from, at pinned commits:
#   upstream/           nand2mario/nestang           (GPL-3.0)
#   ../atarist/upstream    MiSTle-Dev/MiSTeryNano       (sector buffer block RAM)
#   ../amiga500/upstream   MiSTle-Dev/NanoMig           (SPI receiver, SD card)
# The two MiSTle trees are this project's submodules; if they are not there
# (a copy of this folder on its own) they are cloned into third_party/ instead.
set -e
cd "$(dirname "$0")/.."

NESTANG=5b24a710b176fc33575cb7a69d3afabad92f1f7d
MISTERYNANO=6c641e48691e21371f2e514087345b56ba7c8ce4
NANOMIG=55628ba7a0ad6c30bd726a732319fb60f2f774ea

get() {     # directory url commit
    if [ ! -d "$1/.git" ] && [ ! -f "$1/.git" ]; then
        git clone -q --filter=blob:limit=300k "$2" "$1"
    fi
    if [ "$(git -C "$1" rev-parse HEAD)" != "$3" ]; then
        git -C "$1" checkout -q "$3"
    fi
}

get upstream https://github.com/nand2mario/nestang.git $NESTANG

for pair in "MiSTeryNano $MISTERYNANO" "NanoMig $NANOMIG"; do
    set -- $pair
    case $1 in MiSTeryNano) tree=../atarist/upstream;; *) tree=../amiga500/upstream;; esac
    if [ -d "$tree/src" ]; then
        have=$(git -C "$tree" rev-parse HEAD 2>/dev/null || echo unknown)
        [ "$have" = "$2" ] || echo "note: $tree is at $have, this core was tested with $2" >&2
    else
        mkdir -p third_party
        get "third_party/$1" "https://github.com/MiSTle-Dev/$1.git" "$2"
    fi
done
echo "sources present"
