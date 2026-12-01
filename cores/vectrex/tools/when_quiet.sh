#!/bin/sh
# when_quiet.sh LIMIT cmd...: waits until the one-minute load average is LIMIT or less
limit=$1; shift
while :; do
  l=$(uptime | sed 's/.*load averages*: *//; s/[ ,].*//')
  [ "$(echo "$l <= $limit" | bc)" = 1 ] && break
  sleep 4
done
exec "$@"
