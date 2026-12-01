#!/usr/bin/env python3
"""What each USB key code the Companion can send (0..127) should do to the
Beeb's keyboard, worked out from two independent sources: upstream's PS/2
decoder (upstream/src/common/keyboard.vhd) and the Pico's USB to PS/2 table
(system/firmware/src/ps2helper.c and .h). The intended differences are listed
here, and printed. Writes gen/keymap.hex for sim/tb_keyboard.v: one word per
code, 0 = nothing, 0x100 | column << 3 | row, 0x200 = BREAK."""
import pathlib
import re
import sys

root = pathlib.Path(__file__).resolve().parent.parent
vhd = (root / "upstream/src/common/keyboard.vhd").read_text()
firmware = root.parents[1] / "system/firmware/src"
helper_c = firmware / "ps2helper.c"
if not helper_c.exists():
    sys.exit(f"{helper_c} not found")

# ---- upstream: PS/2 set 2 -> matrix ---------------------------------------
decode = vhd[vhd.index("-- Decode extended scan codes"):]
extended_part = decode[:decode.index("-- Decode normal scan codes")]
normal_part = decode[decode.index("-- Decode normal scan codes"):]


def table(text):
    result = {}
    for block in re.split(r"(?=\bwhen\s+[xX]\")", text)[1:]:
        code = int(re.match(r'when\s+[xX]"([0-9A-Fa-f]{2})"', block).group(1), 16)
        body = block.split("when others")[0]
        keys = re.findall(r"keys\(\s*(\d+)\)\((\d)\)", body)
        if keys:
            result[code] = ("key", int(keys[-1][0]), int(keys[-1][1]))
        elif "BREAK_OUT" in body:
            result[code] = ("break",)
    return result


normal, extended = table(normal_part), table(extended_part)
assert normal[0x15] == ("key", 0, 1) and extended[0x75] == ("key", 9, 3)

# ---- the Pico: USB usage -> PS/2 ----------------------------------------
source = helper_c.read_text()
body = source[source.index("static uint16_t hid_to_ps2_set2(uint8_t hid)\n{"):]
usb = {}
for code, ext, scan in re.findall(
        r"case (0x[0-9A-Fa-f]{2}): return (PS2_E0 \| )?(0x[0-9A-Fa-f]{2});", body):
    usb[int(code, 16)] = (bool(ext), int(scan, 16))
header = (firmware / "ps2helper.h").read_text()
mods = header[header.index("hid_modbit_to_ps2[8] = {"):header.index("};")]
entries = re.findall(r"^\s*(PS2_E0 \| )?(0x[0-9A-Fa-f]{2})", mods, re.M)
assert len(entries) == 8, "modifier table"
for bit, (ext, scan) in enumerate(entries):
    usb[0x68 + bit] = (bool(ext), int(scan, 16))      # as the Pico sends them
assert usb[0x04] == (False, 0x1c) and usb[0x45] == (False, 0x07)

expect = {}
for code, (ext, scan) in usb.items():
    hit = (extended if ext else normal).get(scan)
    if hit:
        expect[code] = hit

# ---- intended differences ---------------------------------------------------
changes = {
    0x44: (("break",), "F11 is BREAK"),
    0x45: (None, "F12 opens the overlay, never BREAK"),
    0x32: (("key", 8, 2), "ISO # key as the US backslash key"),
    0x4c: (("key", 9, 5), "Delete is DELETE (upstream: Master keypad delete)"),
    0x58: (("key", 9, 4), "keypad Enter is RETURN (upstream: Master keypad)"),
}
for code, (value, why) in changes.items():
    before = expect.get(code)
    if value is None:
        expect.pop(code, None)
    else:
        expect[code] = value
    print(f"  differs: usb {code:02x} {before} -> {value}: {why}")
# columns 10-12 are the Master's keypad: not on a Model B
for code in sorted(expect):
    hit = expect[code]
    if hit[0] == "key" and hit[1] >= 10:
        print(f"  differs: usb {code:02x} Master keypad {hit[1:]} not wired")
        del expect[code]

words = []
for code in range(128):
    hit = expect.get(code)
    if not hit:
        words.append(0)
    elif hit[0] == "break":
        words.append(0x200)
    else:
        words.append(0x100 | hit[1] << 3 | hit[2])
(root / "gen").mkdir(exist_ok=True)
(root / "gen/keymap.hex").write_text("".join(f"{w:03x}\n" for w in words))
positions = {w & 0xff for w in words if w & 0x100}
print(f"gen/keymap.hex: {sum(1 for w in words if w)} keys, {len(positions)} matrix positions")
# every key of a Model B: columns 0-9, rows 0-7, row 0 only SHIFT and CTRL
model_b = {c << 3 | r for c in range(10) for r in range(1, 8)} | {0 << 3, 1 << 3}
missing = model_b - positions
if missing:
    sys.exit("no USB key for matrix positions: " +
             ", ".join(f"({p >> 3},{p & 7})" for p in sorted(missing)))
print("  every key of the Model B keyboard has a USB key")
