#!/bin/sh
# Runs Gowin's command line tool. The macOS package looks for its libraries in
# the wrong place, so point it at them. Usage: gw_sh.sh script.tcl
GWIDE="${GOWIN_IDE:-/Applications/GowinIDE.app/Contents/Resources/Gowin_EDA/IDE}"
[ -x "$GWIDE/bin/gw_sh" ] || { echo "gw_sh not found under $GWIDE" >&2; exit 1; }
export DYLD_LIBRARY_PATH="$GWIDE/lib" DYLD_FRAMEWORK_PATH="$GWIDE/lib"
exec "$GWIDE/bin/gw_sh" "$@"
