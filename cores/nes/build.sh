#!/bin/sh
# Builds the NES core with Gowin and checks the result. Writes out/nes.bin (the
# form cores/*.bin and a server's boot.core use) and out/reports/.
# Nothing here touches any hardware.
#
#   ./build.sh            prepare work/, run Gowin, check, convert
#   KEEP_IMPL=1 ./build.sh    keep Gowin's impl/ (about 100 MB)
#
# Run sim/run_all.sh first; it is the other half of the checks.
set -e
cd "$(dirname "$0")"
TOOLS=${TANG_TOOLS:-../../shared/tang/tools}

# Gowin's tool is a Qt program inside an app bundle: macOS naps it and, on a busy
# machine, it then gets no processor at all. Run it without a window system.
QT_QPA_PLATFORM=${QT_QPA_PLATFORM:-offscreen}
export QT_QPA_PLATFORM

# SKIP_PREPARE=1 builds work/ and gen/ as they stand (prepare_work.sh already run)
[ -n "$SKIP_PREPARE" ] || scripts/prepare_work.sh
rm -rf impl
mkdir -p out/reports
# (-NSAppSleepDisabled is read by macOS for this process only and ignored by the
# script: it is a second guard against the napping above)
"$TOOLS/gw_sh.sh" build.tcl -NSAppSleepDisabled YES < /dev/null > out/reports/build.log 2>&1 || {
    grep -E '^ERROR' out/reports/build.log | head -20 >&2
    echo "build failed, see nes/out/reports/build.log" >&2; exit 1; }

# Gowin only warns when a memory file is missing, and goes on without it
if grep -E '^ERROR|Cannot open file' out/reports/build.log; then
    echo "build log has errors" >&2; exit 1
fi
[ -f impl/pnr/nes.fs ] || { echo "no bitstream" >&2; exit 1; }

cp impl/pnr/nes.rpt.txt out/reports/
cp impl/pnr/nes_tr_content.html out/reports/
cp impl/gwsynthesis/nes_syn.rpt.html out/reports/ 2>/dev/null || true

# and it does not fail on timing violations either
python3 scripts/check_timing.py impl/pnr/nes_tr_content.html > out/reports/timing.txt || {
    cat out/reports/timing.txt; echo "timing not met" >&2; exit 1; }
cat out/reports/timing.txt

python3 "$TOOLS/fs_to_bin.py" impl/pnr/nes.fs out/nes.bin.tmp
python3 scripts/check_memories.py out/nes.bin.tmp gen/config.hex work/src/background.txt
mv out/nes.bin.tmp out/nes.bin
if [ -f impl/pnr/nes.bin ]; then
    cmp -s impl/pnr/nes.bin out/nes.bin || echo "note: differs from Gowin's own .bin"
fi
grep -m1 -a '^//Compress' impl/pnr/nes.fs | tr -d '/\r' || true
sed -n '/Resource Usage Summary/,/I\/O Bank Usage Summary/p' impl/pnr/nes.rpt.txt \
    > out/reports/usage.txt
[ -n "$KEEP_IMPL" ] || rm -rf impl
echo "built out/nes.bin ($(wc -c < out/nes.bin | tr -d ' ') bytes)"
