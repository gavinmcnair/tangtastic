#!/bin/sh
# gowin_slot.sh SCRIPT.tcl [args]  - runs tang/tools/gw_sh.sh while holding one
# of the shared build slots, if GOWIN_SLOTS names the folder they live in (at
# most three Gowin builds at once on this machine). Without it, just runs.
GW="$(cd "$(dirname "$0")/../../.." && pwd)/shared/tang/tools/gw_sh.sh"
slot=
if [ -n "${GOWIN_SLOTS:-}" ] && [ -d "$GOWIN_SLOTS" ]; then
    while [ -z "$slot" ]; do
        for n in 1 2 3; do
            if mkdir "$GOWIN_SLOTS/gowin-slot-$n" 2>/dev/null; then
                slot="$GOWIN_SLOTS/gowin-slot-$n"
                break
            fi
        done
        [ -n "$slot" ] || sleep 5
    done
    trap 'rmdir "$slot" 2>/dev/null' EXIT INT TERM
fi
# -NSAppSleepDisabled YES (read by macOS from the arguments, for this process
# only): otherwise App Nap puts gw_sh, which does place and route itself, at
# background priority while it waits for synthesis, and on a busy machine it
# then hardly runs at all. It reaches the script as two extra arguments.
extra=
[ "$(uname)" = Darwin ] && extra="-NSAppSleepDisabled YES"
"$GW" "$@" $extra < /dev/null
