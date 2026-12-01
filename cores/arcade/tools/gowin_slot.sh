#!/bin/sh
# Runs a command while holding one of the two Gowin build slots shared by the
# porting agents on this Mac. Waits up to two hours; run it in the background
# when both are taken. Without the slot folder it just runs the command.
#   tools/gowin_slot.sh command args...
S=/tmp/gowin-slots
[ -d "$S" ] || exec "$@"
held=
release() {
    case "$held" in
        1) rmdir /tmp/gowin-slots/slot1 ;;
        2) rmdir /tmp/gowin-slots/slot2 ;;
    esac
    held=
}
trap release EXIT
trap 'release; exit 130' INT TERM
n=0
while :; do
    if mkdir "$S/slot1" 2>/dev/null; then held=1; break; fi
    if mkdir "$S/slot2" 2>/dev/null; then held=2; break; fi
    [ $n -eq 0 ] && echo "both Gowin slots are taken, waiting"
    n=$((n + 1))
    [ $n -gt 240 ] && { echo "no Gowin slot after two hours" >&2; exit 1; }
    sleep 30
done
echo "took Gowin slot $held"
"$@"
status=$?
release
exit $status
