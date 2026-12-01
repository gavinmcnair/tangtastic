#!/bin/sh
# Builds the unchanged upstream sources (a copy in build/upstream).
set -eu
cd "$(dirname "$0")/../build/upstream"
../../tools/gowin_slot.sh nice -n 15 ../../../../shared/tang/tools/gw_sh.sh build.tcl nano20k -NSAppSleepDisabled YES < /dev/null > build.log 2>&1
