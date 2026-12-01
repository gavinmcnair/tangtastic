#!/bin/sh
# prepare.sh [output folder, default gen/src]
# Every source of the core in one folder, as both Gowin and the simulations use
# it: upstream/ (checked against its checksums) plus patches/, our rtl/ and the
# generated configuration ROM.
set -eu
cd "$(dirname "$0")/.."
OUT=${1:-gen/src}
tools/fetch_upstream.sh --verify >/dev/null
S="$OUT.staging"
rm -rf "$OUT" "$S"
mkdir -p "$OUT" "$S"
U=upstream/pcehero
cp $U/rtl/clocks_slow.v $U/rtl/init_pkg.vhd $U/rtl/dpram.vhd $U/rtl/dprom.vhd \
   $U/rtl/vram_bram.vhd $U/rtl/wram_bram.vhd $U/rtl/pce_top_extram.vhd \
   $U/rtl/huc6270.vhd $U/rtl/psg.vhd $U/rtl/cd_stub_mist.vhd \
   $U/rtl/joypad.v $U/rtl/pce_reset_seq.v $U/rtl/rom_loader.v $U/rtl/flash_reader.v \
   $U/rtl/pce_sdram_bank2.v $U/rtl/pce_sdram_bank2_client.v \
   $U/rtl/pce_scandoubler.v $U/rtl/crt_lite_px.v $U/rtl/pce_colour_pal.v \
   $U/rtl/pce_hdmi_di.v \
   $U/source/fpga_companion/osd_u8g2.v \
   $U/source/mist/huc6260.vhd $U/source/mist/huc6202.vhd \
   $U/source/mister/CEGen.vhd $U/source/mister/HUC6280/*.vhd \
   $U/source/hdmi/*.sv \
   upstream/mistle/*.v upstream/porting/companion_rom_loader.v $S/
for p in patches/*.patch; do
    patch -s --binary -d $S -p1 < "$p" || { echo "patch $p failed" >&2; exit 1; }
done
# a variant under trial: further patches from the folder EXTRA_PATCHES
if [ -n "${EXTRA_PATCHES:-}" ]; then
    for p in "$EXTRA_PATCHES"/*.patch; do
        patch -s --binary -d $S -p1 < "$p" || { echo "patch $p failed" >&2; exit 1; }
    done
fi
cp $S/* "$OUT"/
cp rtl/*.v "$OUT"/
python3 -I tools/make_config.py config.xml "$OUT"/config.hex
rm -rf "$S"
