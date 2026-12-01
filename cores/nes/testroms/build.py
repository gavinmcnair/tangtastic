#!/usr/bin/env python3
"""Builds the test cartridges from nescheck.s. Written for this project;
the program, the cartridges and this script are public domain (CC0). The font
is the public domain "font8x8".

    build.py [outdir]      writes the .nes files (and blank .sav files)
"""
import pathlib
import sys

here = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(here))
sys.path.insert(0, str(here.parent / "scripts"))
from asm6502 import assemble  # noqa: E402

FONT = {}
exec((here.parent / "scripts" / "make_background.py").read_text()
     .split("BACK, WHITE")[0].split("import sys")[1], FONT)
FONT = FONT["FONT"]

# the picture chip's control value, and for mappers without a line counter
PLAIN = """
CTRL    = $80
mapper_frame:
        RTS
irq:    RTI
"""

# MMC3 counts picture lines: ask for one interrupt 100 lines into each frame
# and show whether exactly one arrived. The sprite patterns are put at $1000 so
# that address line 12 rises once a line, as the counter needs.
MMC3_LINES = """
CTRL    = $88
irq:
        PHA
        STA $E000           ; off, and acknowledged
        INC irqs
        PLA
        RTI
mapper_frame:
        LDA irqs
        STA report+9
        LDA #$23
        STA PPUADDR
        LDA #$24
        STA PPUADDR
        LDX #0
        LDA irqs
        CMP #1
        BEQ mf1
        LDX #16
mf1:    LDY #16
mf2:    LDA linetexts,X
        STA PPUDATA
        INX
        DEY
        BNE mf2
        LDA #0
        STA irqs
        LDA #100
        STA $C000
        STA $C001
        STA $E001
        RTS
linetexts:
        .text "LINE IRQ: GOOD  "
        .text "LINE IRQ: NONE  "
"""

MAPPER_CODE = {
    0: PLAIN + """
mapper_init:
        RTS
bank_check:
        LDA #0
        STA bankst
        STA report+6
        RTS
""",
    1: PLAIN + """
; MMC1: five one bit writes per register
mmc1_ctl:
        STA $8000
        LSR
        STA $8000
        LSR
        STA $8000
        LSR
        STA $8000
        LSR
        STA $8000
        RTS
mmc1_prg:
        STA $E000
        LSR
        STA $E000
        LSR
        STA $E000
        LSR
        STA $E000
        LSR
        STA $E000
        RTS
mapper_init:
        LDA #$80
        STA $8000           ; reset the shift register
        LDA #$0E            ; vertical mirroring, last bank fixed, 8K CHR
        JSR mmc1_ctl
        RTS
bank_check:
        LDX #0
        LDA #1
        STA bankst
mb1:    LDA bankorder,X
        BMI mb_end
        STA tmp
        JSR mmc1_prg
        LDA $8000
        CMP tmp
        BEQ mb2
        LDA #2
        STA bankst
mb2:    INX
        BNE mb1
mb_end: LDA bankst
        STA report+6
        RTS
bankorder: .byte 2, 0, 1, 2, 0, $FF
""",
    4: MMC3_LINES + """
mapper_init:
        LDA #0
        STA $E000           ; no interrupts
        STA $A000           ; vertical mirroring
        LDA #$80
        STA $A001           ; cartridge RAM on
        CLI                 ; the line counter's interrupt is used
        RTS
bank_check:
        LDX #0
        LDA #1
        STA bankst
mb1:    LDA bankorder,X
        BMI mb_end
        STA tmp
        LDA #6
        STA $8000
        LDA tmp
        STA $8001
        LDA $8000
        CMP tmp
        BEQ mb2
        LDA #2
        STA bankst
mb2:    INX
        BNE mb1
mb_end: LDA bankst
        STA report+6
        RTS
bankorder: .byte 5, 0, 3, 1, 4, 2, $FF
""",
    2: PLAIN + """
; UxROM: write the 16 KB bank number
mapper_init:
        RTS
bank_check:
        LDX #0
        LDA #1
        STA bankst
mb1:    LDA bankorder,X
        BMI mb_end
        STA tmp
        TAY
        STA banktable,Y     ; the ROM holds the same value there
        LDA $8000
        CMP tmp
        BEQ mb2
        LDA #2
        STA bankst
mb2:    INX
        BNE mb1
mb_end: LDA bankst
        STA report+6
        RTS
bankorder: .byte 2, 0, 1, 2, 0, $FF
banktable: .byte 0, 1, 2, 3
""",
    3: PLAIN + """
; CNROM: switch picture ROM banks, and read a marker back through the picture
; chip. These boards have bus conflicts: the byte written must be in ROM there.
mapper_init:
        RTS
bank_check:
        LDA #1
        STA bankst
        LDX #1
        JSR chr_try
        LDX #0
        JSR chr_try
        LDX #1
        JSR chr_try
        LDX #0
        JSR chr_try
        LDA bankst
        STA report+6
        RTS
chr_try:
        LDA banktable,X
        STA banktable,X
        LDA #$1F
        STA PPUADDR
        LDA #$F0
        STA PPUADDR
        LDA PPUDATA         ; the first read is the old buffer
        LDA PPUDATA
        CMP markers,X
        BEQ chr_ok
        LDA #2
        STA bankst
chr_ok: RTS
banktable: .byte 0, 1
markers:   .byte $5C, $A3
""",
    7: PLAIN + """
; AxROM: 32 KB banks; this program is in every one
mapper_init:
        RTS
bank_check:
        LDX #0
        LDA #1
        STA bankst
mb1:    LDA bankorder,X
        BMI mb_end
        STA tmp
        STA $8001
        LDA $8000
        CMP tmp
        BEQ mb2
        LDA #2
        STA bankst
mb2:    INX
        BNE mb1
mb_end: LDA #0
        STA $8001
        LDA bankst
        STA report+6
        RTS
bankorder: .byte 1, 0, 1, 0, $FF
""",
}


def chr_rom():
    tiles = bytearray(8192)
    for colour in (1, 2, 3):
        tiles[colour * 16:colour * 16 + 8] = bytes([0xFF if colour & 1 else 0] * 8)
        tiles[colour * 16 + 8:colour * 16 + 16] = bytes([0xFF if colour & 2 else 0] * 8)
    for char, hexrows in FONT.items():
        rows = bytes.fromhex(hexrows)
        mirrored = bytes(int(f"{r:08b}"[::-1], 2) for r in rows)
        at = ord(char) * 16
        tiles[at:at + 8] = mirrored
    return bytes(tiles)


def cartridge(mapper, name, battery=True):
    source = (here / "nescheck.s").read_text()
    source = source.replace("CARTNAME", f'"{name}"')
    source += MAPPER_CODE[mapper]
    source += "\n.org $FFFA\n        .word nmi, reset, irq\n"
    memory, symbols = assemble(source, 0xC000)
    top = max(a for a in memory if a < 0xFFFA)
    banks = 2 if mapper in (0, 3) else 4             # 16 KB each
    prg = bytearray([0xFF]) * (banks * 16384)
    fixed = (banks - 1) * 16384
    if mapper == 4:
        for bank in range(6):                        # 8 KB banks
            prg[bank * 8192] = bank
    elif mapper in (1, 2):
        for bank in range(3):
            prg[bank * 16384] = bank
    # where the program goes: the last 16 KB, or the upper half of every
    # 32 KB bank for AxROM
    places = [fixed]
    if mapper == 7:
        places = [16384, 3 * 16384]
        prg[0], prg[32768] = 0, 1
    for place in places:
        for address, byte in memory.items():
            prg[place + address - 0xC000] = byte
    graphics = bytearray(chr_rom())
    if mapper == 3:                                  # two picture ROM banks
        graphics = graphics + graphics
        graphics[0x1FF0] = 0x5C
        graphics[0x3FF0] = 0xA3
    header = bytearray(16)
    header[0:4] = b"NES\x1a"
    header[4] = banks
    header[5] = len(graphics) // 8192
    header[6] = ((mapper & 15) << 4) | (2 if battery else 0) | 1
    if mapper == 0 and battery:
        # NROM boards have cartridge RAM only when NES 2.0 says so
        header[7] = 0x08
        header[10] = 0x70
    return bytes(header) + bytes(prg) + bytes(graphics), top, symbols


def main():
    out = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else here / "out")
    out.mkdir(parents=True, exist_ok=True)
    for mapper, name, file in ((0, "MAPPER 0 NROM", "NES Check (NROM).nes"),
                               (1, "MAPPER 1 MMC1", "NES Check (MMC1).nes"),
                               (2, "MAPPER 2 UXROM", "NES Check (UxROM).nes"),
                               (3, "MAPPER 3 CNROM", "NES Check (CNROM).nes"),
                               (4, "MAPPER 4 MMC3", "NES Check (MMC3).nes"),
                               (7, "MAPPER 7 AXROM", "NES Check (AxROM).nes")):
        image, top, _ = cartridge(mapper, name, battery=mapper in (0, 1, 4))
        (out / file).write_bytes(image)
        print(f"{file}: {len(image)} bytes, program ends at ${top:04X}")


if __name__ == "__main__":
    main()
