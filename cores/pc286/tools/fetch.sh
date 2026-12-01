#!/bin/sh
# Fetches what is not our own, at the pinned versions, if it is not here already:
#   upstream/286     carlosbravoa/286-on-tang-nano20k   (GPL-3.0-or-later)
#   upstream/SPK286  aitorgomez-net/SPK286, the CPU      (MIT)
#   downloads/       FreeDOS 1.3 Floppy Edition and FDXMS286, from ibiblio.org,
#                    checked by SHA-256
# The other two candidates of the comparison (README) are not needed to build.
set -eu
cd "$(dirname "$0")/.."

repo() {    # repo DIR URL COMMIT
    if [ ! -d "upstream/$1/.git" ]; then
        git clone -q "$2" "upstream/$1"
        git -C "upstream/$1" checkout -q "$3"
    fi
    case $(git -C "upstream/$1" rev-parse HEAD) in
        "$3"*) ;;
        *) echo "upstream/$1 is not at $3" >&2; exit 1 ;;
    esac
}
file() {    # file PATH URL SHA256
    if [ ! -f "$1" ]; then
        mkdir -p "$(dirname "$1")"
        curl -fsSL --max-time 900 -o "$1.part" "$2"
        mv "$1.part" "$1"
    fi
    echo "$3  $1" | shasum -a 256 -c - >/dev/null || { echo "checksum mismatch: $1" >&2; exit 1; }
}

repo 286 https://github.com/carlosbravoa/286-on-tang-nano20k.git 25b778e6ec4c
repo SPK286 https://github.com/aitorgomez-net/SPK286.git f1e40898645e
B=https://www.ibiblio.org/pub/micro/pc-stuff/freedos/files
file downloads/fd13/FD13-FloppyEdition.zip "$B/distributions/1.3/official/FD13-FloppyEdition.zip" \
    75a4e11a7fce6f124e20927b3022b4b715a2a3f7324c5f5bfea42d90d80eb072
file downloads/fdxms286/fdxms286.zip "$B/repositories/1.3/base/fdxms286.zip" \
    2f9be31fb26159924ef4a0028c3d179b71f7303d186327b9e6612ff2a2af53cd
echo "sources and FreeDOS packages are here and as pinned"
