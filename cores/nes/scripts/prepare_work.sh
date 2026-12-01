#!/bin/sh
# Rebuilds work/ and gen/ from nothing: the upstream files this core uses, our
# patches to them, the MiSTle modules, and the generated memory contents.
# work/ is disposable. To change an upstream file: edit it in work/src, then
# run scripts/make_patches.sh.
set -e
cd "$(dirname "$0")/.."
[ -d upstream/src ] || scripts/fetch.sh

UPSTREAM_FILES="nes.v cart.sv ppu.v apu.v compat.v dpram.v EEPROM_24C0x.sv
game_loader.v autofire.v sdram_nes.v nes2hdmi.sv
t65/T65.v t65/T65_ALU.v t65/T65_MCode.v t65/T65_Pack.v
pllr/gowin_pll_nes.v pllr/gowin_pll_hdmi.v"

rm -rf work gen
mkdir -p work/src/t65 work/src/pllr work/third_party gen
for f in $UPSTREAM_FILES; do cp "upstream/src/$f" "work/src/$f"; done
cp -R upstream/src/mappers upstream/src/hdmi2 work/src/

for p in patches/*.patch; do
    patch -s -p1 -d work < "$p" || { echo "patch $p does not apply" >&2; exit 1; }
done

third() {   # tree
    case $1 in MiSTeryNano) tree=../atarist/upstream;; *) tree=../amiga500/upstream;; esac
    if [ -d "$tree/src" ]; then echo "$tree"; else echo "third_party/$1"; fi
}
M=$(third MiSTeryNano); G=$(third NanoMig)
cp "$M/src/tang/nano20k/gowin_dpb/sector_dpram.v" work/third_party/
# NanoMig's SPI receiver tolerates an earlier chip deselect at a 21 MHz core
# clock than MiSTeryNano's does (porting notes, trap T2)
cp "$G/src/misc/mcu_spi.v" "$G/src/misc/sd_card.v" "$G/src/misc/sd_rw.v" \
    "$G/src/misc/sdcmd_ctrl.v" work/third_party/
chmod -R u+w work

python3 scripts/make_config.py config/nes.xml gen/config.hex
python3 scripts/make_background.py work/src/background.txt
echo "work/ and gen/ ready"
