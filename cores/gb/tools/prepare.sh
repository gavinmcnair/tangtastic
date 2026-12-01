#!/bin/sh
# prepare.sh [output folder, default build/src]
# Makes it: every source of the core in one folder, as both Gowin and
# the simulations use it. vendor/ (checked against its checksums) plus
# patches/, the netlist fix, our rtl/ and the generated memory files.
set -eu
cd "$(dirname "$0")/.."
OUT=${1:-build/src}
tools/fetch_upstream.sh --verify >/dev/null

rm -rf "build/staging-$$" "$OUT"
mkdir -p "build/staging-$$" "$OUT"
cp -R vendor "build/staging-$$"/vendor
for p in patches/*.patch; do
    patch -s -d "build/staging-$$" -p1 < "$p" || { echo "patch $p failed" >&2; exit 1; }
done
V="build/staging-$$/vendor"

cp $V/opgbc/rtl/gb/gb.v $V/opgbc/rtl/gb/video.v $V/opgbc/rtl/gb/sprites.v \
   $V/opgbc/rtl/gb/timer.v $V/opgbc/rtl/gb/hdma.v $V/opgbc/rtl/gb/link.v \
   $V/opgbc/rtl/gb/cart.v $V/opgbc/rtl/gb/mappers/*.v $V/opgbc/rtl/gb/mappers/*.sv \
   $V/opgbc/rtl/gb_port/gb_stubs.v $V/opgbc/rtl/gb_port/gb_rams.sv \
   $V/opgbc/rtl/gb_port/boot_rom.hex \
   $V/opgbc/rtl/hdmi/*.sv $V/opgbc/rtl/sys/*.sv $V/opgbc/rtl/video/gb_color.sv \
   $V/mistery/src/tang/nano20k/gowin_dpb/sector_dpram.v \
   $V/nanomig/src/misc/mcu_spi.v $V/nanomig/src/misc/sd_card.v $V/nanomig/src/misc/sd_rw.v \
   $V/nanomig/src/misc/sdcmd_ctrl.v \
   "$OUT"/
for n in GBse gbc_snd; do
    python3 -I tools/fix_netlist.py $V/opgbc/rtl/gen/$n.v "$OUT"/$n.v >/dev/null
done
cp rtl/*.v rtl/*.sv "$OUT"/       # tmds_channel.sv replaces the upstream one
python3 -I tools/make_config.py config.xml "$OUT"/config.hex
python3 -I tools/make_text.py $V/opgbc/rtl/video/font8x8.hex "$OUT"/text.hex
rm -rf "build/staging-$$"
