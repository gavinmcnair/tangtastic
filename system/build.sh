#!/bin/sh
# Builds the system software for the Raspberry Pi Pico 2 W:
#   system/build.sh      ->  system/out/system.uf2
# Run system/setup-sdk.sh once first. Nothing here touches any hardware.
#
# No Wi-Fi name, password or server address is needed: they are set on the
# box's own screen. Options, as environment variables:
#   PICO_TOOLCHAIN_PATH   the Arm GNU toolchain
#   NETWORK_SERVICES=ON   FTP and telnet on your network. Neither has any
#                         protection: anyone on the network can read and change
#                         the SD card. Off unless you turn it on.
#   MENU_FLASH_WRITE=ON   let the box write a newer menu into the Tang's flash
#                         (it asks first). Off unless you turn it on.
set -e
cd "$(dirname "$0")"
SYS="$PWD"; ROOT="$(dirname "$SYS")"
SRC="$SYS/firmware/src/rp2040"
B="${BUILD_DIR:-$SYS/build}"
mkdir -p "$B" "$SYS/out"
NUMBER=$(cat "$SYS/BUILD_NUMBER" 2>/dev/null || echo 0)
cmake --fresh -S "$SRC" -B "$B" -G "Unix Makefiles" \
  -DCMAKE_BUILD_TYPE=Release -DBOARD=MSP20K -DUSB_JTAG=ON \
  -DPICO_BOARD=pico2_w -DPICO_PLATFORM=rp2350-arm-s \
  -DPICO_SDK_PATH="$ROOT/deps/pico-sdk" \
  ${PICO_TOOLCHAIN_PATH:+-DPICO_TOOLCHAIN_PATH="$PICO_TOOLCHAIN_PATH"} \
  -DFREERTOS_KERNEL_PATH="$SRC/FreeRTOS-Kernel" \
  -DNETWORK_SERVICES="${NETWORK_SERVICES:-OFF}" \
  -DMENU_FLASH_WRITE="${MENU_FLASH_WRITE:-OFF}" \
  -DCORE_CHANGE_RESTARTS=OFF -DSOFTWARE_BUILD="$NUMBER" \
  > "$B/configure.log" 2>&1 || { echo "configure failed, see $B/configure.log" >&2; exit 1; }
cmake --build "$B" -j"${JOBS:-8}" > "$B/build.log" 2>&1 || { echo "build failed, see $B/build.log" >&2; exit 1; }
# too little memory left for the C library and the box hangs while starting
arm-none-eabi-nm "$B/fpga_companion.elf" 2>/dev/null | python3 -I -c '
import sys
at = {w[2]: int(w[0], 16) for w in (l.split() for l in sys.stdin) if len(w) == 3}
if at:
    room = at["__StackLimit"] - at["__end__"]
    print("room for the C heap: %d bytes" % room)
    if room < 8192: sys.exit("too little memory left for the C heap: not released")
'
cp "$B/fpga_companion.uf2" "$SYS/out/system.uf2"
echo "built system/out/system.uf2"
