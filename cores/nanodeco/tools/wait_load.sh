#!/bin/sh
# Waits until the shared Mac has room for a Gowin build: one minute load below
# the limit (default 7, so the build does not take it above 9).
lim=${1:-7}
while :; do
    l=$(sysctl -n vm.loadavg | awk '{print $2}')
    awk -v l="$l" -v m="$lim" 'BEGIN{exit !(l < m)}' && break
    sleep 30
done
echo "load $l, going"
