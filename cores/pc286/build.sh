#!/bin/sh
# Builds the PC 286 core with Gowin: out/pc286.bin. Copy it to the server as
# "PC 286/boot.core". Nothing here touches any hardware. No disk images are
# made or fetched: bring your own (docs/your-files.md).
set -e
cd "$(dirname "$0")"
HERE=$(pwd)
export PYTHONDONTWRITEBYTECODE=1
repo() {    # repo DIR URL COMMIT
    [ -d "upstream/$1/.git" ] || { git clone -q "$2" "upstream/$1" && git -C "upstream/$1" checkout -q "$3"; }
    case $(git -C "upstream/$1" rev-parse HEAD) in
        "$3"*) ;;
        *) echo "upstream/$1 is not at $3" >&2; exit 1 ;;
    esac
}
mkdir -p upstream
repo 286 https://github.com/carlosbravoa/286-on-tang-nano20k.git 25b778e6ec4c
repo SPK286 https://github.com/aitorgomez-net/SPK286.git f1e40898645e
python3 -I tools/prepare.py build/src
rm -rf build/gowin
mkdir -p build/gowin out
tools/gowin_slot.sh "$HERE/build/gowin" "$HERE/build/gowin.log" "$HERE/build.tcl" ||
    { echo "build failed, see build/gowin.log" >&2; exit 1; }
if grep -E '^ERROR|Cannot open file|EX3988|EX3638' build/gowin.log; then exit 1; fi
P=build/gowin/impl/pnr
grep -q '^set JTAG regular_io = false' $P/device.cfg ||
    { echo "JTAG pins are not JTAG: no core could be loaded after this one" >&2; exit 1; }
python3 -I ../loader/tools/check_timing.py $P/pc286_tr_content.html
cp $P/pc286.bin out/pc286.bin
chmod u+w out/pc286.bin
echo "built out/pc286.bin ($(wc -c < out/pc286.bin | tr -d ' ') bytes)"
