#!/usr/bin/env python3
# Converts a Gowin ASCII-text .fs bitstream (one '0'/'1' character per
# configuration bit, "//"-prefixed comment lines for metadata) into
# the packed binary format Gowin's own Programmer "Convert/Merge" tool
# produces and openFPGALoader/this project's SRAM-load path consume -
# 8 bits per byte, MSB-first, packed within each line independently
# (no bit-carry across line boundaries), comment lines dropped.
#
# Written from first principles after reading Gowin's own
# documentation (UG290E/SUG100E: ".fs is a text format file... lines
# beginning with // are annotations... *.bin ... pure data stream")
# confirming the binary form is exactly this and nothing more (no
# separate wrapper/header beyond what the configuration bits already
# encode) - not copied from any third-party script.
import sys

def convert(in_path, out_path):
    bad_lines = []
    total_bits = 0
    with open(in_path, "r") as f, open(out_path, "wb") as out:
        for lineno, raw in enumerate(f, 1):
            line = raw.strip()
            if not line or line.startswith("//"):
                continue
            if len(line) % 8 != 0:
                bad_lines.append((lineno, len(line)))
                continue
            total_bits += len(line)
            for i in range(0, len(line), 8):
                chunk = line[i:i+8]
                value = 0
                for ch in chunk:
                    value = (value << 1) | (1 if ch == '1' else 0)
                out.write(bytes([value]))
    return total_bits, bad_lines

if __name__ == "__main__":
    total_bits, bad_lines = convert(sys.argv[1], sys.argv[2])
    print(f"total data bits packed: {total_bits} ({total_bits//8} bytes)")
    if bad_lines:
        print(f"WARNING: {len(bad_lines)} non-comment line(s) not a multiple of 8 bits, skipped entirely:")
        for lineno, length in bad_lines[:10]:
            print(f"  line {lineno}: {length} chars")
