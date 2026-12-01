#!/bin/sh
# Builds the core with other Gowin placement options in a scratch copy
# (tmp/pnr/NAME) and prints one result line. out/ and impl/ are not touched.
#   tools/try_pnr.sh NAME PLACE_OPTION ROUTE_OPTION [more tcl lines ...]
# EXTRA_SDC="..." appends constraint lines to the copy's sms.sdc.
# Takes a shared build slot (SLOT_DIR) through ../spectrum/tools/gowin_slot.sh.
set -u
cd "$(dirname "$0")/.."
name=$1 place=$2 route=$3
shift 3
dir=tmp/pnr/$name
rm -rf "$dir"
mkdir -p "$dir/gen"
cp -R rtl upstream sms.cst sms.sdc "$dir/"
cp gen/config.hex "$dir/gen/"
[ -z "${EXTRA_SDC:-}" ] || printf '%s\n' "$EXTRA_SDC" >> "$dir/sms.sdc"
{
    sed -e "s/^set_option -place_option .*/set_option -place_option $place/" \
        -e "s/^set_option -route_option .*/set_option -route_option $route/" \
        -e '/^run all/d' build.tcl
    for l in "$@"; do echo "$l"; done
    echo "run all"
} > "$dir/build.tcl"
sh ../spectrum/tools/gowin_slot.sh sh -c "cd '$dir' && nice -n 15 ../../../../../shared/tang/tools/gw_sh.sh build.tcl -NSAppSleepDisabled YES < /dev/null > build.log 2>&1"
[ -f "$dir/impl/pnr/sms.bin" ] || { echo "$name place $place route $route: BUILD FAILED"; exit 1; }
python3 - "$dir" "$name" "$place" "$route" <<'P'
import hashlib, html, re, sys
d, name, place, route = sys.argv[1:]
page = open(d + "/impl/pnr/sms_tr_content.html", errors="replace").read()
rows = [[re.sub(r"\s+", " ", html.unescape(re.sub(r"<[^>]+>", "", c))).strip()
         for c in re.findall(r"<t[dh][^>]*>(.*?)</t[dh]>", r, re.S)]
        for r in re.findall(r"<tr[^>]*>(.*?)</tr>", page, re.S)]
f = {r[1]: r[3] for r in rows if len(r) > 3 and r[1].startswith("clk_") and "MHz" in r[3]}
bad = sum(1 for r in rows if len(r) >= 8 and r[0].isdigit() and re.match(r"^-\d+\.\d+$", r[1]))
log = open(d + "/build.log", errors="replace").read()
jtag = "set JTAG regular_io = false" in open(d + "/impl/pnr/device.cfg").read()
h = hashlib.sha256(open(d + "/impl/pnr/sms.bin", "rb").read()).hexdigest()
print("%s place %s route %s: sys %s, pixel %s, violated paths %d, EX3638 %d, JTAG ok %s, %s"
      % (name, place, route, f.get("clk_sys"), f.get("clk_pixel"), bad,
         log.count("EX3638"), jtag, h[:16]))
P
