#!/bin/sh
# Fetch upstream, simulate, build with Gowin, check, and fill deploy/.
# Nothing here touches any hardware, and no core is lost: the new bitstream
# becomes deploy/BBC Micro/boot.core.candidate, boot.core is never written, and
# every bitstream that a step would replace is first copied to builds/.
#   ./build.sh            everything
set -e
cd "$(dirname "$0")"
GW_SH="${GW_SH:-../../shared/tang/tools/gw_sh.sh}"

python3 tools/keep_builds.py    # before anything below removes a bitstream
./setup.sh
tools/patch_upstream.sh         # gen/: upstream files with patches/ applied
python3 -B tools/sound_ucode.py # rtl/sound_*: the better sound's program and tables
python3 tools/make_config.py
tools/make_roms.sh

rm -rf impl
mkdir -p out
# (the last two arguments stop macOS slowing a build that has no window; gw_sh
# runs build.tcl as usual, and they change no setting)
"$GW_SH" build.tcl -NSAppSleepDisabled YES < /dev/null > build.log 2>&1 || { echo "build failed, see bbc/build.log" >&2; exit 1; }
# Gowin carries on after some errors, and only warns about a missing memory file
if grep -E -i '^ERROR|cannot open|can.t open|no such file' build.log; then exit 1; fi
test -f impl/pnr/bbc.fs
python3 tools/check_timing.py impl/pnr/bbc_tr_content.html > out/timing.txt && cat out/timing.txt || { cat out/timing.txt; exit 1; }

# the resource summary is kept; the working folder can then go
sed -n '/^3. Resource Usage Summary/,/^4. I.O Bank/p' impl/pnr/bbc.rpt.txt > out/resources.txt
rm -f out/bbc.bin
python3 tools/fs_to_bin.py impl/pnr/bbc.fs out/bbc.bin
cmp out/bbc.bin impl/pnr/bbc.bin    # the same bytes Gowin's own .bin holds
grep -m1 -a '^//Compress' impl/pnr/bbc.fs | tr -d '/\r' || true
echo "built out/bbc.bin ($(wc -c < out/bbc.bin | tr -d ' ') bytes)"
