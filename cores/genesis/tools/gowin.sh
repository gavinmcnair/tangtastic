#!/bin/sh
# Runs one Gowin build in a directory, holding one of the Mac's two shared build
# slots. Touches no hardware.
#
#   tools/gowin.sh DIR [script.tcl] [log]
#
# Refuses to run with less than 1.5 GB free.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
dir=$(cd "$1" && pwd)
script=${2:-build.tcl}
log=${3:-$dir/build.log}
SLOT_DIR=${SLOT_DIR:-/tmp/gowin-slots}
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
        for n in 1 2; do
            if mkdir "$SLOT_DIR/slot$n" 2>/dev/null; then
                slot="$SLOT_DIR/slot$n"; break
            fi
        done
        [ -n "$slot" ] && break
        [ $waited -eq 0 ] && echo "both Gowin slots are taken, waiting"
        waited=$((waited + 1))
        [ $waited -gt 240 ] && { echo "no Gowin slot after 2 hours" >&2; exit 1; }
        sleep 30
    done
    echo "took $(basename "$slot") at $(date)"
fi
free_kb=$(df -k "$dir" | awk 'NR==2 {print $4}')
[ "$free_kb" -gt 1572864 ] || { echo "less than 1.5 GB free, not building" >&2; exit 1; }

cd "$dir"
rm -rf impl
start=$(date +%s)
# -NSAppSleepDisabled YES: macOS otherwise puts the windowless tool to sleep on
# a busy machine; the build script ignores the extra words.
rc=0
nice -n 15 "$here/../../../shared/tang/tools/gw_sh.sh" "$script" -NSAppSleepDisabled YES < /dev/null > "$log" 2>&1 || rc=$?
release
echo "gw_sh exit $rc after $(( $(date +%s) - start )) s"
exit $rc
