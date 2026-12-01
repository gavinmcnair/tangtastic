#!/bin/sh
# Builds the core with Gowin and leaves it in out/sms.bin, checked. Touches no
# hardware. Needs upstream/ (tools/fetch_upstream.sh).
#
#   ./build.sh
#
# At most three Gowin builds may run on this machine at once: a slot directory
# is taken in $SLOT_DIR if that exists.
set -eu
cd "$(dirname "$0")"
[ -f upstream/engine/system.v ] || tools/fetch_upstream.sh
python3 tools/make_config.py

SLOT_DIR=${SLOT_DIR:-}
slot=
release() {
    if [ -n "$slot" ]; then
        rmdir "$slot" 2>/dev/null || echo "note: slot $slot was already gone" >&2
        slot=
    fi
}
trap release EXIT
trap 'release; exit 130' INT TERM
if [ -d "$SLOT_DIR" ]; then
    waited=0
    while [ -z "$slot" ]; do
        for n in 1 2 3; do
            if mkdir "$SLOT_DIR/gowin-slot-$n" 2>/dev/null; then
                slot="$SLOT_DIR/gowin-slot-$n"; break
            fi
        done
        [ -n "$slot" ] && break
        [ $waited -eq 0 ] && echo "all three Gowin slots are taken, waiting"
        waited=$((waited + 1))
        [ $waited -gt 180 ] && { echo "no Gowin slot after 90 minutes" >&2; exit 1; }
        sleep 30
    done
    echo "took $(basename "$slot")"
fi

free_kb=$(df -k . | awk 'NR==2 {print $4}')
[ "$free_kb" -gt 819200 ] || { echo "less than 800 MB free, not building" >&2; exit 1; }

rm -rf impl
mkdir -p out
# macOS puts the windowless tool to sleep on a busy machine ("App Nap",
# scheduling priority 4), which has been seen to stall placement for good. The
# extra words switch that off for this process; build.tcl ignores them.
if ! ../../shared/tang/tools/gw_sh.sh build.tcl -NSAppSleepDisabled YES < /dev/null > out/build.log 2>&1; then
    echo "build failed, see out/build.log" >&2; exit 1
fi
release
if grep -E '^ERROR|Cannot open file|can.t open file' out/build.log; then exit 1; fi
[ -f impl/pnr/sms.fs ] || { echo "no bitstream, see out/build.log" >&2; exit 1; }

# out/sms.bin appears only if every check passes
rm -f out/sms.bin out/sms.unchecked.bin
python3 ../../shared/tang/tools/fs_to_bin.py impl/pnr/sms.fs out/sms.unchecked.bin
cmp -s out/sms.unchecked.bin impl/pnr/sms.bin || echo "note: differs from Gowin's own .bin"

cp impl/pnr/sms.rpt.txt out/resources.rpt.txt
cp impl/pnr/sms_tr_content.html out/timing.html
python3 tools/check_config_rom.py out/sms.unchecked.bin gen/config.hex
python3 tools/check_timing.py impl/pnr/sms_tr_content.html
mv out/sms.unchecked.bin out/sms.bin
echo "out/sms.bin: $(wc -c < out/sms.bin | tr -d ' ') bytes, configuration present, no timing violations"
