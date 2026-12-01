#!/bin/sh
# Puts deps/pico-sdk into the state the system software is built with: SDK
# 2.3.1, a newer TinyUSB than the SDK names, plus Pico-PIO-USB with one patch.
# Run once after cloning.
set -e
cd "$(dirname "$0")/.."
SDK=deps/pico-sdk
git submodule update --init --depth 1 "$SDK"
git -C "$SDK" submodule update --init --depth 1
git submodule update --init --depth 1 system/firmware/src/u8g2 system/firmware/src/tusb_xinput \
    system/firmware/src/FreeRTOS-Kernel system/firmware/src/rp2040/FreeRTOS-Kernel
T="$SDK/lib/tinyusb"
git -C "$T" fetch --depth 1 origin e2c65d22c659e6e81aa7615df24e88ab02d1c97d
git -C "$T" checkout -q e2c65d22c659e6e81aa7615df24e88ab02d1c97d
P="$T/hw/mcu/raspberry_pi/Pico-PIO-USB"
[ -d "$P/.git" ] || git clone https://github.com/sekigon-gonnoc/Pico-PIO-USB.git "$P"
git -C "$P" checkout -q b186e36bea0f3bcc2ee94ca1fa81e7f71281443a
# multi-packet USB transfers for fast core loading
PATCH="$PWD/system/patches/pico-pio-usb-multi-packet.patch"
git -C "$P" apply --reverse --check "$PATCH" 2>/dev/null || git -C "$P" apply "$PATCH"
echo "SDK ready"
