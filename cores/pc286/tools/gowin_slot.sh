#!/bin/sh
# gowin_slot.sh DIR LOG SCRIPT.tcl [ARGS...]
# Runs one Gowin build in DIR. With GOWIN_SLOTS=<folder> set, first takes one of the
# two shared build slots (folders slot1, slot2), waiting if both are taken.
set -e
DIR=$1; LOG=$2; shift 2
HERE=$(cd "$(dirname "$0")" && pwd)
SLOT=
if [ -n "$GOWIN_SLOTS" ]; then
    while [ -z "$SLOT" ]; do
        for n in 1 2; do
            if mkdir "$GOWIN_SLOTS/slot$n" 2>/dev/null; then SLOT="$GOWIN_SLOTS/slot$n"; break; fi
        done
        [ -n "$SLOT" ] || sleep 20
    done
    trap 'rmdir "$SLOT" 2>/dev/null || true' EXIT INT TERM
    echo "Gowin slot $SLOT taken $(date '+%H:%M:%S')"
fi
cd "$DIR"
# the last two arguments stop macOS napping the build on a busy Mac
nice -n 15 "$HERE/../../../shared/tang/tools/gw_sh.sh" "$@" -NSAppSleepDisabled YES < /dev/null > "$LOG" 2>&1
echo "Gowin finished $(date '+%H:%M:%S')"
