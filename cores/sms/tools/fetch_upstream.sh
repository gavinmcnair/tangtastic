#!/bin/sh
# Gets the third party sources at pinned commits into upstream/ and applies
# patches/. Nothing else in this project edits them.
#
#   tools/fetch_upstream.sh            from GitHub
#   SMS_LOCAL=1 tools/fetch_upstream.sh   from the clones this Mac already has
#                                         (../../shared/porting, ../../../refs), same commits
set -eu
cd "$(dirname "$0")/.."
ROOT=$(pwd)

FORK_URL=https://github.com/Schmiddty/SMSTangNano20k.git
FORK_REV=5684d309f91f5a518b2cd6becfa6e327d35c135a
NANOMIG_URL=https://github.com/MiSTle-Dev/NanoMig.git
NANOMIG_REV=55628ba7a0ad6c30bd726a732319fb60f2f774ea
C64_URL=https://github.com/MiSTle-Dev/C64Nano.git
C64_REV=defe30e634d8afa1cecca1f45f4359f0a9cb8fc9

WORK="$ROOT/tmp/fetch"
rm -rf "$WORK"; mkdir -p "$WORK"

# get <name> <url> <rev> <local clone> <paths...>
get() {
    name=$1; url=$2; rev=$3; localdir=$4; shift 4
    dst="$WORK/$name"
    if [ -n "${SMS_LOCAL:-}" ] && [ -d "$localdir/.git" ] &&
       git -C "$localdir" cat-file -e "$rev^{commit}" 2>/dev/null; then
        mkdir -p "$dst"
        # read-only use of the other clone
        git -C "$localdir" archive "$rev" -- "$@" | tar -x -C "$dst"
        echo "$name: $rev from $localdir"
    else
        git init -q "$dst"
        git -C "$dst" fetch -q --depth 1 --filter=blob:limit=2m "$url" "$rev"
        git -C "$dst" checkout -q FETCH_HEAD -- "$@"
        echo "$name: $rev from $url"
    fi
}

get fork "$FORK_URL" "$FORK_REV" "$ROOT/../../shared/porting/clones/Schmiddty_SMSTangNano20k" \
    LICENSE THIRD_PARTY_NOTICES.md README.md \
    fpga/engine fpga/opll.v fpga/shared/hdmi2 fpga/shared/cdc_mailbox.sv \
    fpga/shared/reset_release.sv fpga/rtl/sms_nano_sdram.sv fpga/rtl/sms_nano_raster.v
get nanomig "$NANOMIG_URL" "$NANOMIG_REV" "$ROOT/../amiga500/upstream" \
    src/misc/sd_card.v src/misc/sd_rw.v src/misc/sdcmd_ctrl.v
get c64 "$C64_URL" "$C64_REV" "$ROOT/none" \
    LICENSE src/misc/mcu_spi.v src/misc/osd_u8g2.v

rm -rf upstream
mkdir -p upstream/engine/t80 upstream/engine/jt89 upstream/hdmi2 upstream/shared upstream/mistle
F="$WORK/fork/fpga"
for f in system.v vdp.v vdp_main.v vdp_background.v vdp_sprites.v vdp_sprite_shifter.v \
         vdp_cram.v io.v audiomix.v dpram.v spram.v; do
    cp "$F/engine/$f" upstream/engine/
done
cp "$F"/engine/t80/*.v upstream/engine/t80/
cp "$F"/engine/jt89/jt89.v "$F"/engine/jt89/jt89_*.v upstream/engine/jt89/
cp "$F/opll.v" upstream/engine/
cp "$F"/shared/hdmi2/*.sv upstream/hdmi2/
cp "$F/shared/cdc_mailbox.sv" "$F/shared/reset_release.sv" upstream/shared/
cp "$F/rtl/sms_nano_sdram.sv" "$F/rtl/sms_nano_raster.v" upstream/shared/
cp "$WORK/fork/LICENSE" upstream/LICENSE.GPL3
cp "$WORK/fork/THIRD_PARTY_NOTICES.md" upstream/
cp "$WORK/fork/README.md" upstream/README.fork.md
cp "$WORK"/nanomig/src/misc/*.v upstream/mistle/
cp "$WORK"/c64/src/misc/*.v upstream/mistle/

( cd upstream && find . -type f | LC_ALL=C sort | xargs shasum -a 256 ) > tmp/upstream.sha256
if [ -f tools/upstream.sha256 ]; then
    diff tools/upstream.sha256 tmp/upstream.sha256 > /dev/null || {
        echo "ERROR: fetched files differ from tools/upstream.sha256" >&2; exit 1; }
    echo "checksums match tools/upstream.sha256"
fi
for p in patches/*.patch; do
    [ -e "$p" ] || continue
    patch -d upstream -p1 --no-backup-if-mismatch -s < "$p"
    echo "applied $p"
done
rm -rf "$WORK"
echo "upstream/ is ready"
