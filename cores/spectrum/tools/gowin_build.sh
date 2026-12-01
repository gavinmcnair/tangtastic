#!/bin/sh
# Prepares gen/src and runs Gowin on it. Output in impl/, log in out/build.log.
# Files of an earlier build are overwritten, never removed.
set -eu
cd "$(dirname "$0")/.."
tools/prepare.sh
mkdir -p out
free_kb=$(df -k . | awk 'NR==2 {print $4}')
[ "$free_kb" -gt 1572864 ] || { echo "less than 1.5 GB free, not building" >&2; exit 1; }
# so that a bitstream left from an earlier run cannot be taken for this one
if [ -f impl/pnr/zxspectrum_nano20k.fs ]; then touch out/before; fi
touch out/start
tools/gowin_slot.sh nice -n 15 ../../shared/tang/tools/gw_sh.sh build.tcl nano20k -NSAppSleepDisabled YES \
    < /dev/null > out/build.log 2>&1 || { echo "build failed, see out/build.log" >&2; exit 1; }
[ impl/pnr/zxspectrum_nano20k.fs -nt out/start ] || { echo "no new bitstream" >&2; exit 1; }
echo "Gowin finished"
