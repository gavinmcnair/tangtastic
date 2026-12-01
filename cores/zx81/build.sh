#!/bin/sh
# Simulates, builds with Gowin, checks the result and puts it in out/ and
# deploy/ZX81/. Nothing here touches any hardware.
#   ./build.sh             everything
# GOWIN_SLOTS=<dir> makes the Gowin run take one of three shared build slots.
set -e
cd "$(dirname "$0")"

[ -f upstream/ZX81_MiSTer/ZX81.sv ] || ./setup.sh
python3 tools/prepare.py
python3 tools/make_config.py

rm -rf build/gowin
mkdir -p build/gowin out
(cd build/gowin &&
 ../../tools/gowin_slot.sh "$GOWIN_SLOTS" \
    ../../../../shared/tang/tools/gw_sh.sh ../../build.tcl -NSAppSleepDisabled YES \
    < /dev/null > ../gowin.log 2>&1) ||
    { echo "build failed, see zx81/build/gowin.log" >&2; exit 1; }
# Gowin only warns about a missing memory file, and about a net used as a
# clock that zx81.sdc does not know (its paths would go unchecked)
if grep -E "^ERROR|Cannot open file|TA1132|SP00" build/gowin.log; then exit 1; fi

PNR=build/gowin/impl/pnr
python3 tools/check_timing.py $PNR/zx81_tr_content.html
python3 -I ../../shared/tang/tools/fs_to_bin.py $PNR/zx81.fs out/zx81.bin.new
cmp out/zx81.bin.new $PNR/zx81.bin ||
    { echo "the converted .fs and Gowin's .bin differ" >&2; exit 1; }
mv -f out/zx81.bin.new out/zx81.bin
python3 -I tools/check_bitstream.py out/zx81.bin gen/zx8x.bin config.xml

cp $PNR/zx81.rpt.txt $PNR/zx81_tr_content.html $PNR/zx81.pin.html out/
cp build/gowin.log out/gowin.log
# the reports are kept in out/; the netlist and text bitstream are large
rm -rf build/gowin
echo "built out/zx81.bin ($(wc -c < out/zx81.bin | tr -d ' ') bytes)"
