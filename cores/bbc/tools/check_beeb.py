#!/usr/bin/env python3
"""Judges a run of sim/tb_beeb.v.
check_beeb.py SCENARIO run.log printed.txt [saved-disc-image]"""
import pathlib
import re
import sys

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import mkdisk  # noqa: E402

scenario, log_path, text_path = sys.argv[1:4]
log = open(log_path, errors="replace").read()
text = open(text_path, "rb").read().decode("latin1")
text = "".join(c for c in text.replace("\n\r", "\n").replace("\r", "\n")
               if c == "\n" or " " <= c < "\x7f")
failed = 0


def check(ok, what):
    global failed
    print(("ok:   " if ok else "FAIL: ") + what)
    failed += not ok


def value(name):
    m = re.search(rf"^RESULT.*\b{name} (\d+)", log, re.M)
    return int(m.group(1)) if m else -1


check("SIMULATION FINISHED" in log, "ran to the end")
check(value("unknown") == 0, "no unknown instructions")
check(value("data_wrong") == 0 and value("data_bytes") > 0,
      f"{value('data_bytes')} bytes read from disc, all as in the file")
check(value("card_faults") == 0 and value("pico_faults") == 0, "no card or Pico faults")
check("FAIL" not in log, "no failures reported by the testbench")
ERRORS = ("fault", "Disk full", "Bad program", "not found", "Card?",
          "Card format", "Image not found", "No disc", "not formatted")
# (an empty drive's catalogue is titled "NO DISC": not the message "No disc")
said = text.replace("NO DISC (", "")
for word in ERRORS:
    check(word.lower() not in said.lower(), f"no '{word}' message")


def saved_file(image, side_offset, name):
    """(load, data) of a file in a one sided image, or None"""
    cat = image[:512]
    for i in range(cat[261] // 8):
        e, m = cat[8 + 8 * i:16 + 8 * i], cat[264 + 8 * i:272 + 8 * i]
        if bytes(c & 0x7f for c in e[:7]).decode().strip() == name:
            length = m[4] | m[5] << 8 | ((m[6] >> 4) & 3) << 16
            start = m[7] | (m[6] & 3) << 8
            load = m[0] | m[1] << 8
            return load, image[start * 256:start * 256 + length]
    return None


if scenario == "boot":
    check(value("resets") == 3, "three starts: power on, BREAK, Shift+BREAK")
    # the OS prints the memory size only on a power-on or Ctrl+BREAK
    check(text.count("BBC Computer 32K") == 1 and text.count("BBC Computer") == 3,
          "start-up banner each time, with the size only at power on")
    check(text.count("BOOT OK") == 2, "disc booted by itself, and again on Shift+BREAK only")
    check("READBACK 165 164 90" in text, "saved to disc and loaded back")
    check("$.SAVED" in text, "*INFO shows the new file")
    check("        13" in text, "typed P.6+7 on the keyboard: 13")
    check(value("card_writes") >= 4, "the card was written")
    image = open(sys.argv[4], "rb").read()
    found = saved_file(image, 0, "SAVED")
    check(found is not None and found[0] == 0x3000 and
          found[1] == bytes(i ^ 0xa5 for i in range(256)),
          "the file is in the image on the card, byte for byte")
    check(saved_file(image, 0, "!BOOT") is not None, "!BOOT still in the catalogue")
elif scenario == "dsd":
    check("DSD OK" in text, "double sided disc booted")
    check("SIDETWO" in text and "TWOSIDE" in text, "*CAT :2 shows side two")
    check("       255 254 0" in text, "file from side two loaded correctly")
    check(re.search(r"SIDETWO.*?NEW", text, re.S) is not None, "file saved to side two listed")
    image = open(sys.argv[4], "rb").read()
    side1 = bytearray()
    for track in range(80):
        side1 += image[(track * 2 + 1) * 2560:(track * 2 + 2) * 2560]
    found = saved_file(bytes(side1), 1, "NEW")
    source = bytes(range(255, -1, -1)) * 30
    check(found is not None and found[1] == source[:0x300],
          "saved file is on side two of the image, byte for byte")
    original = open("gen/sim/sides.dsd", "rb").read()
    check(all(image[at:at + 2560] == original[at:at + 2560]
              for at in range(0, len(original), 5120)), "side one untouched")
elif scenario in ("mmb", "card"):
    check(value("resets") == 1, "one start")
    check("BOOT OK" in text, "booted by itself from disc 0 of the MMB")
    check("READBACK 165 164 90" in text and "$.SAVED" in text,
          "saved into the MMB and loaded back")
    image = open(sys.argv[4], "rb").read()
    offset = 0 if scenario == "mmb" else int(open("gen/sim/bootcard.offset").read())
    disc = image[offset + 8192:offset + 8192 + 204800]
    found = saved_file(disc, 0, "SAVED")
    check(found is not None and found[1] == bytes(i ^ 0xa5 for i in range(256)),
          "the file is inside the MMB in the file on the card, byte for byte")
    original = open("gen/sim/boot.mmb" if scenario == "mmb"
                    else "gen/sim/bootcard.img", "rb").read()
    check(image[:offset + 8192] == original[:offset + 8192],
          "nothing before the disc was touched")
elif scenario == "basic":
    first = text.split("*CAT")[0]
    check(value("resets") == 2, "two starts: power on and Shift+BREAK")
    check("BBC Computer 32K" in first and "BASIC" in first and ">" in first,
          "comes up at the BASIC prompt")
    check(first.count("BBC Computer 32K") == 1 and "BOOT OK" not in first and
          "!BOOT" not in first, "no automatic boot, remembered disc or not")
    check("        13" in first, "the prompt takes a command: 13")
    parts = text.split("*CAT")
    check(len(parts) == 3, "both *CAT commands echoed")
    check(len(parts) == 3 and "NO DISC" in parts[1] and "        64" in parts[1],
          "*CAT of an empty drive lists an empty disc and returns to the prompt")
    check(len(parts) == 3 and "BOOTTEST" in parts[2],
          "a disc chosen afterwards is there without a restart")
    check(text.count("BOOT OK") == 1 and "READBACK 165 164 90" in text,
          "and boots with Shift+BREAK")
    check("Drive Faults" not in text, "no page of fault codes")
elif scenario == "elite":
    check("No 6502 2nd Processor detected." in text,
          "Elite (Master/Tube) loads and asks for a second processor")
elif scenario != "game":
    sys.exit("unknown scenario")

print(f"{scenario}: " + ("ALL BEEB CHECKS PASSED" if not failed else f"{failed} BEEB CHECKS FAILED"))
sys.exit(1 if failed else 0)
