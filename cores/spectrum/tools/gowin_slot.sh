#!/bin/sh
# gowin_slot.sh command...
# Runs the command while holding one of the machine's two Gowin build slots
# (directories in $SLOT_DIR, if that exists). Waits up to 90 minutes.
SLOT_DIR=${SLOT_DIR:-/tmp/gowin-slots}
slot=
release() { [ -n "$slot" ] && rmdir "$slot" 2>/dev/null; slot=; }
trap release EXIT
trap 'release; exit 130' INT TERM
if [ -d "$SLOT_DIR" ]; then
    waited=0
    while [ -z "$slot" ]; do
        for n in 1 2; do
            if mkdir "$SLOT_DIR/slot$n" 2>/dev/null; then slot="$SLOT_DIR/slot$n"; break; fi
        done
        [ -n "$slot" ] && break
        [ $waited -eq 0 ] && echo "both Gowin slots are taken, waiting"
        waited=$((waited + 1))
        [ $waited -gt 180 ] && { echo "no Gowin slot after 90 minutes" >&2; exit 1; }
        sleep 30
    done
    echo "took $(basename "$slot")"
fi
"$@"
