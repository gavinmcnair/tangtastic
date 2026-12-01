#!/bin/sh
# Builds the core with Gowin and checks the result. Nothing here touches any
# hardware. Result: deploy/Amstrad CPC/boot.core and flash_layout/.
#   ./build.sh            simulate (sim/run.sh), build, check, copy to deploy/
#   ./build.sh --no-sim   build only
#   CPC_BOOT=boot.core.candidate ./build.sh ...   leave deploy/.../boot.core alone and write the candidate
set -e
cd "$(dirname "$0")"
HERE=$(pwd)
python3 -I tools/check_menu_hex.py upstream/TangCPC/src/mcu

# at most three Gowin builds at a time on this Mac, if a slot directory is given
SLOT=
if [ -n "$GOWIN_SLOTS" ]; then
    while [ -z "$SLOT" ]; do
        for n in 1 2 3; do
            if mkdir "$GOWIN_SLOTS/gowin-slot-$n" 2>/dev/null; then SLOT="$GOWIN_SLOTS/gowin-slot-$n"; break; fi
        done
        [ -n "$SLOT" ] || sleep 20
    done
    trap 'rmdir "$SLOT" 2>/dev/null || true' EXIT INT TERM
    echo "Gowin slot: $SLOT"
fi
rm -rf build
mkdir -p build
# (the last two arguments stop macOS napping the build when the Mac is busy;
# the script does not look at them)
(cd build && ../../../shared/tang/tools/gw_sh.sh ../build.tcl -NSAppSleepDisabled YES < /dev/null > ../build_gowin.log 2>&1) ||
    { echo "build failed, see cpc/build_gowin.log" >&2; exit 1; }
[ -z "$SLOT" ] || { rmdir "$SLOT"; trap - EXIT INT TERM; }
if grep -E '^ERROR|Cannot open file' build_gowin.log; then exit 1; fi
# a signal used before its declaration can be silently cut off (WARN EX3638). Upstream's Amstrad_motherboard.v
# has six of these; the netlist of 2026-11-28 shows those nets connected (porting notes). No new ones:
[ "$(grep -c 'EX3638' build_gowin.log)" -le 6 ] && ! grep 'EX3638' build_gowin.log | grep -qv 'Amstrad_motherboard\.v' ||
    { grep 'EX3638' build_gowin.log; echo "new signals used before their declaration" >&2; exit 1; }
# the Pico loads the next core over JTAG: the pins must stay JTAG
grep -q '^set JTAG regular_io = false' build/impl/pnr/device.cfg ||
    { echo "JTAG pins are not JTAG (use_jtag_as_gpio): no core could be loaded after this one" >&2; exit 1; }
python3 -I tools/check_timing.py build/impl/pnr/TangCPC_tr_content.html build_gowin.log
python3 -I tools/check_bitstream.py build/impl/pnr/TangCPC.bin upstream/TangCPC/src/mcu/cpc_xml.hex

OUT="deploy/Amstrad CPC"
mkdir -p "$OUT/flash_layout" "$OUT/disk"
BOOT=${CPC_BOOT:-boot.core}
rm -f "$OUT/$BOOT"
cp build/impl/pnr/TangCPC.bin "$OUT/$BOOT"
chmod 644 "$OUT/$BOOT"
# the name tells the loader where in the flash it goes: keep in step with ROM_FLASH_ADDR (top.sv)
ADDR=$(sed -n "s/^localparam \[23:0\] ROM_FLASH_ADDR *= 24'h\([0-9A-Fa-f]*\);.*/\1/p" upstream/TangCPC/src/top/top.sv)
[ -n "$ADDR" ] || { echo "ROM_FLASH_ADDR not found in top.sv" >&2; exit 1; }
rm -f "$OUT"/flash_layout/*
cp upstream/TangCPC/boot.rom "$OUT/flash_layout/cpc_boot_0x$ADDR.rom"
# the loader's "start with nothing in the drives" entry (listed first, as "BASIC prompt")
echo "starts the Amstrad CPC with no disk: the BASIC prompt" > "$OUT/disk/!BASIC prompt.core"
echo "built $OUT/$BOOT ($(wc -c < "$OUT/$BOOT" | tr -d ' ') bytes), flash file at 0x$ADDR"
# keep the reports and the .bin; the netlist and the text bitstream are large
[ -n "${CPC_KEEP_NETLIST:-}" ] || rm -f build/impl/gwsynthesis/TangCPC.vg
rm -f build/impl/pnr/TangCPC.fs build/impl/pnr/TangCPC.binx build/impl/pnr/TangCPC.db
(cd deploy && find . -type f ! -name SHA256SUMS | sort | tr '\n' '\0' | xargs -0 shasum -a 256 > SHA256SUMS)
