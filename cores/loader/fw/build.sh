#!/bin/sh
# Builds the core's program into gen/fw0.hex .. fw3.hex (one per byte lane)
# and the screen font. Needs Homebrew's llvm@21 and lld@21.
# Arguments are extra compiler options for main.c (see AUTOTEST there).
set -e
cd "$(dirname "$0")/.."
LLVM="${LLVM:-/opt/homebrew/opt/llvm@21/bin}"
LLD="${LLD:-/opt/homebrew/opt/lld@21/bin/ld.lld}"
mkdir -p gen
python3 tools/make_font.py
FLAGS="--target=riscv32-unknown-elf -march=rv32i -mabi=ilp32 -Os
       -mllvm -enable-machine-outliner
       -ffreestanding -fno-builtin -Wall -Wextra -Werror -Ifw
       -I../../system/firmware/src"
# the menu's build number: build.sh raises it, and says it with the release
MENU_BUILD="${MENU_BUILD:-$(cat BUILD_NUMBER 2>/dev/null || echo 0)}"
FLAGS="$FLAGS -DMENU_BUILD=$MENU_BUILD"
"$LLVM/clang" $FLAGS -c fw/start.S -o gen/start.o
"$LLVM/clang" $FLAGS -c fw/lib.c   -o gen/lib.o
# (the menu's logic is built for size: the program's memory is nearly full)
"$LLVM/clang" $FLAGS -Oz -c fw/menu.c  -o gen/menu.o
"$LLVM/clang" $FLAGS -c fw/balls.c -o gen/balls.o
"$LLVM/clang" $FLAGS -c fw/screen.c -o gen/screen.o
"$LLVM/clang" $FLAGS -c fw/music.c  -o gen/music.o
"$LLVM/clang" $FLAGS -c fw/main.c  -o gen/main.o "$@"
"$LLD" -T fw/link.ld gen/start.o gen/menu.o gen/balls.o gen/music.o gen/screen.o gen/main.o gen/lib.o -o gen/fw.elf
"$LLVM/llvm-objcopy" -O binary gen/fw.elf gen/fw.bin
python3 tools/bin2hex.py gen/fw.bin gen/fw
