#!/usr/bin/env python3
"""Builds this project's own Mega Drive test cartridge (CC0 1.0).

    tools/make_testrom.py out.md ["TITLE LINE" [serial|dnld]]

With "serial" or "dnld" (1 KB and 2 KB of serial memory) the cartridge passes for one of the Codemasters J-Cart
games (by serial number, or by "DNLD" at the start): it then keeps its start
counter in the cartridge's serial memory, tests that memory the way those games
drive it, and reads the J-Cart pad ports once (frame 20). Results in the save
file: byte 0 counter, byte 1 5A, byte 16 A5 (EE: a check failed), bytes 32..35
the pad ports with the select line high, then low.

Needs m68k-elf-as and m68k-elf-objcopy. The screen shows the buttons of both
pads and a start counter kept in save RAM; a steady PSG tone and an FM note
play. Used by the simulation and for the board test. Character shapes: the
public domain "font8x8" set (tools/font8x8.py).
"""
import pathlib
import subprocess
import sys
import tempfile

root = pathlib.Path(__file__).resolve().parent.parent

FONT_CHARS = " 0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ.-:+#"


def font():
    sys.path.insert(0, str(root / "tools"))
    sys.dont_write_bytecode = True
    import font8x8  # this project's copy of the public domain set

    def rows(ch):
        return list(bytes.fromhex(font8x8.GLYPHS[ch]))

    out = []
    for ch in FONT_CHARS:
        g = rows(ch)
        for r in g[:8]:
            word = 0
            for x in range(8):
                # font8x8: bit 0 is the leftmost pixel
                word |= (1 if (r >> x) & 1 else 0) << (28 - 4 * x)
            out.append(word)
    return out


def text_words(s):
    return [FONT_CHARS.index(c) for c in s]


VARIANT = sys.argv[3] if len(sys.argv) > 3 else ""
assert VARIANT in ("", "serial", "dnld")

# The serial memory, bit by bit: clock = bit 1, data = bit 0 of the byte written
# to 0x300000; the data line reads as bit 7 of 0x380001.
EEPROM_ASM = r"""
| the whole test; keeps the counter in d3, which it returns
ee_test:
        movem.l %d0-%d2/%d4-%d6/%a0-%a3, -(%sp)
        moveq   #0, %d6                | failures
        lea     0x00FF0000, %a3        | buffer
        move.w  #0, %d4                | counter and signature
        moveq   #2, %d5
        movea.l %a3, %a2
        bsr     ee_read
        moveq   #0, %d3
        cmpi.b  #0x5A, 1(%a3)
        bne.s   1f
        move.b  (%a3), %d3
1:      addq.b  #1, %d3
        move.b  %d3, (%a3)
        move.b  #0x5A, 1(%a3)
        move.w  #0, %d4
        moveq   #2, %d5
        movea.l %a3, %a2
        bsr     ee_write
        | a 16 byte page of the last block (PAGE), starting in its middle: it wraps
        movea.l %a3, %a2
        moveq   #0x10, %d0
2:      move.b  %d0, (%a2)+
        addq.b  #1, %d0
        cmpi.b  #0x20, %d0
        bne.s   2b
        move.w  #PAGE, %d4
        moveq   #16, %d5
        movea.l %a3, %a2
        bsr     ee_write
        move.b  #0xC3, (%a3)           | one byte in block 3
        move.w  #0x345, %d4
        moveq   #1, %d5
        movea.l %a3, %a2
        bsr     ee_write
        | read eight bytes of the page; on the 2 KB part two more, which are
        | the bytes at address 0 again
        move.w  #PAGE, %d4
        moveq   #COUNT, %d5
        lea     32(%a3), %a2
        bsr     ee_read
        lea     32(%a3), %a2
        moveq   #0x10, %d0
3:      cmp.b   (%a2)+, %d0
        beq.s   4f
        moveq   #1, %d6
4:      addq.b  #1, %d0
        cmpi.b  #0x18, %d0
        bne.s   3b
        .if COUNT == 10
        cmp.b   (%a2)+, %d3
        beq.s   5f
        moveq   #1, %d6
5:      cmpi.b  #0x5A, (%a2)
        beq.s   6f
        moveq   #1, %d6
        .endif
6:      move.w  #0x345, %d4
        moveq   #1, %d5
        lea     48(%a3), %a2
        bsr     ee_read
        cmpi.b  #0xC3, 48(%a3)
        beq.s   7f
        moveq   #1, %d6
7:      move.b  #0xA5, (%a3)
        tst.w   %d6
        beq.s   8f
        move.b  #0xEE, (%a3)
8:      move.w  #0x10, %d4
        moveq   #1, %d5
        movea.l %a3, %a2
        bsr     ee_write
        movem.l (%sp)+, %d0-%d2/%d4-%d6/%a0-%a3
        rts

| read the J-Cart ports with the select line high and low; keep the four bytes
jc_test:
        movem.l %d0-%d6/%a0-%a3, -(%sp)
        lea     0x00FF0040, %a3
        move.w  #1, 0x38FFFE
        nop
        move.w  0x38FFFE, %d0
        move.w  %d0, (%a3)
        move.w  #0, 0x38FFFE
        nop
        move.w  0x38FFFE, %d0
        move.w  %d0, 2(%a3)
        move.w  #0x20, %d4
        moveq   #4, %d5
        movea.l %a3, %a2
        moveq   #0, %d6
        bsr     ee_write
        movem.l (%sp)+, %d0-%d6/%a0-%a3
        rts

| write d5 bytes from (a2) to address d4 (within one page); d6 = 1 on no answer
ee_write:
        bsr     ee_address
1:      move.b  (%a2)+, %d0
        bsr     i2c_send
        subq.w  #1, %d5
        bne.s   1b
        bra     i2c_stop

| read d5 bytes from address d4 to (a2)
ee_read:
        bsr     ee_address
        bsr     i2c_start
        bsr     ee_device
        ori.b   #1, %d0
        bsr     i2c_send
1:      moveq   #1, %d2                | acknowledge all but the last
        cmpi.w  #1, %d5
        bne.s   2f
        moveq   #0, %d2
2:      bsr     i2c_recv
        move.b  %d0, (%a2)+
        subq.w  #1, %d5
        bne.s   1b
        bra     i2c_stop

ee_address:                            | start, device (write), word address
        bsr     i2c_start
        bsr     ee_device
        bsr     i2c_send
        move.w  %d4, %d0
        bra     i2c_send
ee_device:                             | d0 = 1010 bbb 0 for address d4
        move.w  %d4, %d0
        lsr.w   #8, %d0
        andi.w  #7, %d0
        add.w   %d0, %d0
        ori.w   #0xA0, %d0
        rts

i2c_start:
        move.b  #1, 0x300000
        move.b  #3, 0x300000
        move.b  #2, 0x300000
        move.b  #0, 0x300000
        rts
i2c_stop:
        move.b  #0, 0x300000
        move.b  #2, 0x300000
        move.b  #3, 0x300000
        rts
| send d0; sets d6 if it is not acknowledged
i2c_send:
        moveq   #7, %d1
1:      moveq   #0, %d2
        add.b   %d0, %d0
        bcc.s   2f
        moveq   #1, %d2
2:      move.b  %d2, 0x300000
        ori.b   #2, %d2
        move.b  %d2, 0x300000
        andi.b  #1, %d2
        move.b  %d2, 0x300000
        dbra    %d1, 1b
        move.b  #1, 0x300000           | let go
        btst    #7, 0x380001           | the answer is there with the clock low
        beq.s   3f
        moveq   #1, %d6
3:      move.b  #3, 0x300000
        btst    #7, 0x380001
        beq.s   4f
        moveq   #1, %d6
4:      move.b  #1, 0x300000
        rts
| receive into d0; d2 = 1 to ask for more
i2c_recv:
        moveq   #7, %d1
        moveq   #0, %d0
1:      move.b  #1, 0x300000
        move.b  #3, 0x300000
        add.b   %d0, %d0
        btst    #7, 0x380001
        beq.s   2f
        addq.b  #1, %d0
2:      move.b  #1, 0x300000
        dbra    %d1, 1b
        tst.b   %d2
        beq.s   3f
        move.b  #0, 0x300000
        move.b  #2, 0x300000
        move.b  #0, 0x300000
        rts
3:      move.b  #1, 0x300000
        move.b  #3, 0x300000
        move.b  #1, 0x300000
        rts
"""


def asm():
    tiles = font()
    lines = []
    a = lines.append
    a("        .text")
    a("        .globl _start")
    a("vectors:")
    a("        .long %s, _start" % ("0x444E4C44" if VARIANT == "dnld" else "0x00FFFE00"))
    for _ in range(62):
        a("        .long _trap")
    a('        .ascii "SEGA MEGA DRIVE "')
    a('        .ascii "(C)PROJ 2026.NOV"')
    a('        .ascii "CORE TEST CARTRIDGE                             "')
    a('        .ascii "CORE TEST CARTRIDGE                             "')
    a('        .ascii "%s"' % {"": "GM TEST0001-00", "serial": "GM T-120096-50",
                                "dnld": "GM 00000000-00"}[VARIANT])
    a("        .word 0")
    a('        .ascii "J6              "')
    a("        .long 0, 0x0000FFFF, 0x00FF0000, 0x00FFFFFF")
    a('        .ascii "RA"')
    a("        .byte 0xF8, 0x20")
    a("        .long 0x00200001, 0x00203FFF")
    a('        .ascii "            "')
    a('        .ascii "                                        "')
    a('        .ascii "JUE             "')
    a("""
_trap:  rte
_start: move.w  #0x2700, %sr
        lea     0xFFFE00, %sp
        | Z80 held off the bus, out of reset, so that the 68000 reaches the sound chips
        move.w  #0x0100, 0xA11200
        move.w  #0x0100, 0xA11100
1:      btst    #0, 0xA11100
        bne.s   1b
        lea     0xC00004, %a5          | VDP control
        lea     0xC00000, %a4          | VDP data
        tst.w   (%a5)
        lea     vdpregs(%pc), %a0
        moveq   #19-1, %d0
2:      move.w  (%a0)+, (%a5)
        dbra    %d0, 2b
        | clear VRAM
        move.l  #0x40000000, (%a5)
        move.w  #0x7FFF, %d0
        moveq   #0, %d1
3:      move.w  %d1, (%a4)
        dbra    %d0, 3b
        | colours: background dark blue, text white, second palette yellow
        move.l  #0xC0000000, (%a5)
        move.w  #0x0400, (%a4)
        move.w  #0x0EEE, (%a4)
        move.l  #0xC0200000, (%a5)
        move.w  #0x0400, (%a4)
        move.w  #0x00EE, (%a4)
        | font tiles at 0
        move.l  #0x40000000, (%a5)
        lea     fontdata(%pc), %a0
        move.w  #(fontend-fontdata)/4-1, %d0
4:      move.l  (%a0)+, (%a4)
        dbra    %d0, 4b
        | colour bars on rows 20..25 using palette entries 1 of both palettes
        lea     title(%pc), %a0
        moveq   #3, %d1
        moveq   #2, %d2
        bsr     print
        lea     line1(%pc), %a0
        moveq   #3, %d1
        moveq   #5, %d2
        bsr     print
        lea     line2(%pc), %a0
        moveq   #3, %d1
        moveq   #7, %d2
        bsr     print
        lea     line3(%pc), %a0
        moveq   #3, %d1
        moveq   #11, %d2
        bsr     print
        | PSG: channel 0 at 440 Hz (3579545/32/440 = 254)
        move.b  #0x8E, 0xC00011
        move.b  #0x0F, 0xC00011
        move.b  #0x94, 0xC00011        | a little attenuated
        | FM: channel 1, a simple sine on operator 4
        lea     fmtab(%pc), %a0
5:      move.b  (%a0)+, %d0
        cmpi.b  #0xFF, %d0
        beq.s   6f
        move.b  (%a0)+, %d1
        bsr     fm
        bra.s   5b
6:      | the start counter, in d3
""")
    if VARIANT:
        a("        bsr     ee_test")
    else:       # save RAM: the counter at 0x200001, a signature at 0x200003
        a(r"""
        move.b  #1, 0xA130F1
        moveq   #0, %d3
        cmpi.b  #0x5A, 0x200003
        bne.s   7f
        move.b  0x200001, %d3
7:      addq.b  #1, %d3
        move.b  %d3, 0x200001
        move.b  #0x5A, 0x200003
""")
    a(r"""
        move.l  %d3, %d0
        moveq   #18, %d1
        moveq   #7, %d2
        bsr     hexbyte
        | pads
        move.b  #0x40, 0xA10009
        move.b  #0x40, 0xA1000B
        move.b  #0x40, 0xA10003
        move.b  #0x40, 0xA10005
        moveq   #0, %d7                | frame counter
mainloop:
8:      move.w  (%a5), %d0
        btst    #3, %d0
        bne.s   8b
9:      move.w  (%a5), %d0
        btst    #3, %d0
        beq.s   9b
        addq.w  #1, %d7
""")
    if VARIANT:
        a(r"""
        cmpi.w  #20, %d7
        bne.s   77f
        bsr     jc_test
77:
""")
    a(r"""
        move.l  %d7, %d0
        moveq   #18, %d1
        moveq   #9, %d2
        bsr     hexword
        lea     0xA10003, %a1
        bsr     readpad
        moveq   #11, %d1
        moveq   #13, %d2
        bsr     showpad
        lea     0xA10005, %a1
        bsr     readpad
        moveq   #11, %d1
        moveq   #15, %d2
        bsr     showpad
        | version register: region bits
        moveq   #0, %d0
        move.b  0xA10001, %d0
        moveq   #18, %d1
        moveq   #17, %d2
        bsr     hexbyte
        bra     mainloop

| a1 = pad data port; result in d4: S A C B R L D U, 1 = pressed
readpad:
        move.b  #0x40, (%a1)
        nop
        nop
        moveq   #0, %d4
        move.b  (%a1), %d4             | . . C B R L D U
        move.b  #0x00, (%a1)
        nop
        nop
        moveq   #0, %d5
        move.b  (%a1), %d5             | . . S A 0 0 D U
        move.b  #0x40, (%a1)
        andi.w  #0x3F, %d4
        andi.w  #0x30, %d5
        lsl.w   #2, %d5
        or.w    %d5, %d4
        not.b   %d4
        rts
| d4 buttons, at column d1 row d2: one letter per button, a dash when released
showpad:
        lea     names(%pc), %a0
        moveq   #8-1, %d6
1:      move.b  (%a0)+, %d0
        btst    %d6, %d4
        bne.s   2f
        moveq   #38, %d0               | '-'
2:      andi.w  #0xFF, %d0
        bsr     putc
        addq.w  #2, %d1
        dbra    %d6, 1b
        rts
| a0 = list of tile numbers ending in 0xFF
print:  moveq   #0, %d0
1:      move.b  (%a0)+, %d0
        cmpi.b  #0xFF, %d0
        beq.s   2f
        bsr     putc
        addq.w  #1, %d1
        bra.s   1b
2:      rts
| d0 tile, d1 column, d2 row (plane A at 0xC000, 64 wide)
putc:   movem.l %d0-%d3, -(%sp)
        move.w  %d2, %d3
        lsl.w   #7, %d3
        add.w   %d1, %d3
        add.w   %d1, %d3
        andi.l  #0x0FFF, %d3
        ori.w   #0x4000, %d3
        swap    %d3
        move.w  #0x0003, %d3
        move.l  %d3, (%a5)
        move.w  %d0, (%a4)
        movem.l (%sp)+, %d0-%d3
        rts
hexword:
        movem.l %d0-%d1, -(%sp)
        ror.w   #8, %d0
        bsr     hexbyte
        ror.w   #8, %d0
        addq.w  #2, %d1
        bsr     hexbyte
        movem.l (%sp)+, %d0-%d1
        rts
hexbyte:
        movem.l %d0-%d1/%d3, -(%sp)
        move.w  %d0, %d3
        lsr.w   #4, %d0
        andi.w  #15, %d0
        addq.w  #1, %d0                | tile of '0' is 1
        bsr     putc
        move.w  %d3, %d0
        andi.w  #15, %d0
        addq.w  #1, %d0
        addq.w  #1, %d1
        bsr     putc
        movem.l (%sp)+, %d0-%d1/%d3
        rts
| d0 register, d1 value, YM2612 port 0
fm:     movem.l %d2, -(%sp)
1:      move.b  0xA04000, %d2
        bmi.s   1b
        move.b  %d0, 0xA04000
        nop
        nop
2:      move.b  0xA04000, %d2
        bmi.s   2b
        move.b  %d1, 0xA04001
        movem.l (%sp)+, %d2
        rts
""")
    if VARIANT:
        # the game recognised by serial number has a 1 KB part, the other 2 KB
        a(EEPROM_ASM.replace("PAGE", "0x3F8" if VARIANT == "serial" else "0x7F8")
          .replace("COUNT", "8" if VARIANT == "serial" else "10"))
    a("        .align 2")
    a("vdpregs:")
    # mode 5, display on, plane A 0xC000, window 0xB000, plane B 0xE000, sprites 0xD800,
    # H40, autoincrement 2, 64x32
    for v in (0x8004, 0x8144, 0x8230, 0x832C, 0x8407, 0x856C, 0x8600, 0x8700, 0x8AFF, 0x8B00,
              0x8C81, 0x8D3F, 0x8F02, 0x9001, 0x9100, 0x9200, 0x8114 | 0x0060, 0x8F02, 0x8144):
        a("        .word 0x%04x" % v)
    a("fmtab:")
    fm = [(0x22, 0), (0x27, 0), (0x28, 0), (0x2B, 0),
          (0x30, 0x71), (0x34, 0x0D), (0x38, 0x33), (0x3C, 0x01),
          (0x40, 0x7F), (0x44, 0x7F), (0x48, 0x7F), (0x4C, 0x10),
          (0x50, 0x1F), (0x54, 0x1F), (0x58, 0x1F), (0x5C, 0x1F),
          (0x60, 0), (0x64, 0), (0x68, 0), (0x6C, 0),
          (0x70, 0), (0x74, 0), (0x78, 0), (0x7C, 0),
          (0x80, 0x0F), (0x84, 0x0F), (0x88, 0x0F), (0x8C, 0x0F),
          (0x90, 0), (0x94, 0), (0x98, 0), (0x9C, 0),
          (0xB0, 0x07), (0xB4, 0xC0), (0x28, 0x00), (0xA4, 0x22), (0xA0, 0x69), (0x28, 0xF0)]
    for r, v in fm:
        a("        .byte 0x%02x, 0x%02x" % (r, v))
    a("        .byte 0xFF, 0xFF")

    def string(label, s):
        a(label + ":")
        a("        .byte " + ", ".join(str(n) for n in text_words(s)) + ", 0xFF")

    string("title", sys.argv[2] if len(sys.argv) > 2 else "MEGA DRIVE CORE TEST")
    string("line1", "RESOLUTION 320 X 224")
    string("line2", "STARTS SAVED:")
    string("line3", "PADS:  S A C B R L D U")
    a("names:")
    a("        .byte " + ", ".join(str(FONT_CHARS.index(c)) for c in "SACBRLDU"))
    a("        .align 2")
    a("fontdata:")
    for w in tiles:
        a("        .long 0x%08x" % w)
    a("fontend:")
    return "\n".join(lines) + "\n"


def main():
    out = pathlib.Path(sys.argv[1])
    (root / "work").mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir=root / "work") as d:
        d = pathlib.Path(d)
        (d / "t.s").write_text(asm())
        subprocess.run(["m68k-elf-as", "-m68000", "--register-prefix-optional",
                        str(d / "t.s"), "-o", str(d / "t.o")], check=True)
        subprocess.run(["m68k-elf-ld", "-Ttext=0", "-e", "_start", "--oformat=binary",
                        str(d / "t.o"), "-o", str(d / "t.bin")], check=True)
        data = bytearray((d / "t.bin").read_bytes())
    data += b"\xff" * (65536 - len(data) % 65536)
    data[0x1A4:0x1A8] = (len(data) - 1).to_bytes(4, "big")
    checksum = sum(int.from_bytes(data[i:i + 2], "big") for i in range(0x200, len(data), 2)) & 0xFFFF
    if VARIANT == "dnld":
        checksum = 0x165E       # what Micro Machines '96 carries
    data[0x18E:0x190] = checksum.to_bytes(2, "big")
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_bytes(data)
    print("%s: %d bytes" % (out, len(data)))


if __name__ == "__main__":
    main()
