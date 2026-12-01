#!/bin/sh
# Runs a command while holding one of the three Gowin build slots that the
# processes on this machine share. Usage: gowin_slot.sh <slot directory> cmd...
# With an empty slot directory (""), runs the command at once.
base="$1"; shift
[ -n "$base" ] || exec "$@"
got=""
trap '[ -n "$got" ] && rmdir "$got" 2>/dev/null' EXIT
trap 'exit 130' INT TERM
while :; do
    for n in 1 2 3; do
        if mkdir "$base/gowin-slot-$n" 2>/dev/null; then got="$base/gowin-slot-$n"; break; fi
    done
    [ -n "$got" ] && break
    # a slot older than an hour with no gw_sh anywhere is a leftover
    if ! pgrep -f 'bin/gw_sh' >/dev/null 2>&1; then
        find "$base" -maxdepth 1 -name 'gowin-slot-?' -mmin +60 -exec rmdir {} \; 2>/dev/null
    fi
    sleep 2
done
free_kb=$(df -k . | awk 'NR==2{print $4}')
while [ "$free_kb" -lt 819200 ]; do
    echo "less than 800 MB free, waiting" >&2; sleep 30
    free_kb=$(df -k . | awk 'NR==2{print $4}')
done
echo "got $got at $(date -u +%H:%M:%S)" >&2
"$@"
status=$?
echo "released $got at $(date -u +%H:%M:%S)" >&2
exit $status
