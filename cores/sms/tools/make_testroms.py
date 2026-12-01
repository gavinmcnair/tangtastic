#!/usr/bin/env python3
"""Builds this project's own test cartridges (public domain, CC0 1.0):

    smsdiag.sms    Master System self test: work RAM, Sega mapper, save RAM,
                   FM unit, controllers, pause, picture, sound
    ggdiag.gg      the same for the Game Gear (160x144 window, 12 bit colour,
                   Start button, stereo)
    codemasters.sms, korean.sms, msx.sms
                   one test of each other cartridge mapper

Usage: make_testroms.py OUTPUT_DIR

Results are shown on screen, left in work RAM from $C100 (read by the
simulation) and, for the diag cartridges, written to save RAM so that they can
be read from the .sav file on the card afterwards:

    $0000  "SMSDSAVE"
    $0008  number of starts with this save file
    $0009  work RAM     'P' or 'F'
    $000A  mapper       'P' or 'F'
    $000B  save RAM     'P' or 'F'
    $000C  second page  'P' or 'F'
    $000D  FM unit      'Y' or 'N'
    $0010  every controller 1 button seen so far (bits U D L R 1 2 start)
    $0011  every controller 2 button seen so far
    $0012  pause presses
"""
import pathlib
import re
import sys

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
from z80asm import assemble          # noqa: E402
from font8x8 import GLYPHS           # noqa: E402

BANK = 0x4000
BANKS = 16                           # 256 KB


def reverse_bits(b):
    return int(f"{b:08b}"[::-1], 2)


def font_data():
    """characters 32..95 as 1 bit rows, leftmost pixel in bit 7"""
    out = []
    for code in range(32, 96):
        rows = bytes.fromhex(GLYPHS.get(chr(code), "0000000000000000"))
        out += [reverse_bits(r) for r in rows]
    return out


def db_lines(data):
    return "\n".join("    db " + ",".join(str(b) for b in data[i:i + 16])
                     for i in range(0, len(data), 16))


# ---------------------------------------------------------------- diag ------
DIAG = r"""
VDPC    equ $bf
VDPD    equ $be
PSG     equ $7f
RES     equ $c100          ; done, ram, mapper, sram, page, fm, boots
DONE    equ RES+0
R_RAM   equ RES+1
R_MAP   equ RES+2
R_SRAM  equ RES+3
R_PAGE  equ RES+4
R_FM    equ RES+5
R_BOOT  equ RES+6
VBL     equ $c110          ; set by the vertical blank interrupt
FRAMES  equ $c111          ; 16 bit
PAUSES  equ $c113
PAD1    equ $c114
PAD2    equ $c115
SEEN1   equ $c116
SEEN2   equ $c117
SPRX    equ $c118
SPRY    equ $c119
CUR     equ $c11a          ; 16 bit: name table address
HIGH    equ $c11c          ; tile high bit set for the next text
OFFSET  equ $c11d          ; added to characters: 0 white, 128 green, 256 red
LAST1   equ $c11e

        org 0
        di
        im 1
        ld sp,$dff0
        jp start

        org $38
        push af
        in a,(VDPC)
        ld a,1
        ld (VBL),a
        pop af
        ei
        reti

        org $66            ; pause button (Master System)
        push af
        ld a,(PAUSES)
        inc a
        ld (PAUSES),a
        pop af
        retn

; ---- slot 0 test: must run below $0400, which never moves ------------
        org $300
slot0test:
        ld a,BANKS-1       ; the last bank
        ld ($fffd),a
        ld a,($3fe2)
        ld b,a
        xor a
        ld ($fffd),a
        ld a,b
        cp BANKS-1
        ret z
        ld a,'F'
        ld (R_MAP),a
        ret

        org $400
start:
        ld a,0
        ld ($fffc),a       ; no save RAM mapped
        ld a,0
        ld ($fffd),a
        ld a,1
        ld ($fffe),a
        ld a,2
        ld ($ffff),a
        ld hl,$c100        ; clear our variables
        ld de,$c101
        ld bc,$3f
        ld (hl),0
        ldir
        ld a,128
        ld (SPRX),a
        ld a,100
        ld (SPRY),a

        call vdpinit
        call psgoff

        ld hl,title
        ld bc,POS_TITLE
        call text

; ---- work RAM ------------------------------------------------------------
        ld a,'P'
        ld (R_RAM),a
        ld c,0             ; pattern
        call ramtest
        ld c,$ff
        call ramtest
        ld c,$5a
        call ramtest
        ld hl,t_ram
        ld bc,POS_RAM
        ld a,(R_RAM)
        call result

; ---- the Sega mapper: 16 banks in slot 2, 14 in slot 1, one in slot 0 ----
        ld a,'P'
        ld (R_MAP),a
        ld b,0
map2:
        ld a,b
        ld ($ffff),a
        ld hl,$bfe0
        call checksig
        inc b
        ld a,b
        cp BANKS
        jr nz,map2
        ld b,2
map1:
        ld a,b
        ld ($fffe),a
        ld hl,$7fe0
        call checksig
        inc b
        ld a,b
        cp BANKS
        jr nz,map1
        ld a,1
        ld ($fffe),a
        ld a,2
        ld ($ffff),a
        call slot0test
        ld hl,t_map
        ld bc,POS_MAP
        ld a,(R_MAP)
        call result

; ---- save RAM ------------------------------------------------------------
        ld a,'P'
        ld (R_SRAM),a
        ld (R_PAGE),a
        ld a,$08
        ld ($fffc),a       ; save RAM page 0 at $8000
        ld hl,magic
        ld de,$8000
        ld b,8
chkmagic:
        ld a,(de)
        cp (hl)
        jr nz,fresh
        inc hl
        inc de
        djnz chkmagic
        ld a,($8008)
        inc a
        ld (R_BOOT),a
        ld a,($8010)       ; what earlier runs saw
        ld (SEEN1),a
        ld a,($8011)
        ld (SEEN2),a
        ld a,($8012)
        ld (PAUSES),a
        jr counted
fresh:
        ld a,1
        ld (R_BOOT),a
        ld hl,$8000        ; clear the result block
        ld de,$8001
        ld bc,$1f
        ld (hl),0
        ldir
counted:
        ld hl,magic
        ld de,$8000
        ld bc,8
        ldir
        ld a,(R_BOOT)
        ld ($8008),a
        ld a,($8008)
        ld hl,R_BOOT
        cp (hl)
        jr z,bootok
        ld a,'F'
        ld (R_SRAM),a
bootok:
        ld hl,$9000        ; 512 bytes of pattern, and the last byte
        ld bc,512
        ld e,$a5
wr0:
        ld a,l
        xor h
        xor e
        ld (hl),a
        inc hl
        dec bc
        ld a,b
        or c
        jr nz,wr0
        ld a,$3c
        ld ($bfff),a
        ld a,$0c
        ld ($fffc),a       ; page 1 at $8000
        ld hl,$9000
        ld bc,512
        ld e,$17
wr1:
        ld a,l
        xor h
        xor e
        ld (hl),a
        inc hl
        dec bc
        ld a,b
        or c
        jr nz,wr1
        ld hl,$9000        ; read page 1 back
        ld bc,512
        ld e,$17
rd1:
        ld a,l
        xor h
        xor e
        cp (hl)
        jr z,rd1ok
        ld a,'F'
        ld (R_PAGE),a
rd1ok:
        inc hl
        dec bc
        ld a,b
        or c
        jr nz,rd1
        ld a,$08
        ld ($fffc),a       ; page 0 must be as it was
        ld hl,$9000
        ld bc,512
        ld e,$a5
rd0:
        ld a,l
        xor h
        xor e
        cp (hl)
        jr z,rd0ok
        ld a,'F'
        ld (R_SRAM),a
rd0ok:
        inc hl
        dec bc
        ld a,b
        or c
        jr nz,rd0
        ld a,($bfff)
        cp $3c
        jr z,lastok
        ld a,'F'
        ld (R_SRAM),a
lastok:
        xor a
        ld ($fffc),a       ; unmapped again: bank 2 is back
        ld a,($bfe2)
        cp 2
        jr z,unmapped
        ld a,'F'
        ld (R_SRAM),a
unmapped:
        ld hl,t_sram
        ld bc,POS_SRAM
        ld a,(R_SRAM)
        call result
        ld hl,t_page
        ld bc,POS_PAGE
        ld a,(R_PAGE)
        call result
        ld hl,t_boot
        ld bc,POS_BOOT
        call text
        ld a,(R_BOOT)
        call hex

; ---- FM unit (Master System only) ----------------------------------------
        ld a,'N'
        ld (R_FM),a
        if_sms_start
        ld a,1             ; the unit's control port gives back what is
        out ($f2),a        ; written; without the unit a controller port
        in a,($f2)         ; answers instead
        and 3
        cp 1
        jr nz,nofm
        xor a
        out ($f2),a
        in a,($f2)
        and 3
        jr nz,nofm
        ld a,'Y'
        ld (R_FM),a
nofm:
        ld a,3             ; PSG and FM both heard
        out ($f2),a
        if_sms_end
        ld hl,t_fm
        ld bc,POS_FM
        call text
        ld a,(R_FM)
        call putc

        ld hl,t_pad1
        ld bc,POS_PAD1
        call text
        ld hl,t_pad2
        ld bc,POS_PAD2
        call text
        ld hl,t_pause
        ld bc,POS_PAUSE
        call text
        ld hl,t_frame
        ld bc,POS_FRAME
        call text
        ld hl,t_help
        ld bc,POS_HELP
        call text
        call bars
        call writeresults
        ld a,$a5
        ld (DONE),a

        ld a,$e0           ; display on, frame interrupt on
        ld b,1
        call setreg
        ei
        if_full_start
        call jingle
        if_full_end

; ---- every frame ---------------------------------------------------------
main:
        xor a
        ld (VBL),a
wait:
        halt
        ld a,(VBL)
        or a
        jr z,wait
        ld hl,(FRAMES)
        inc hl
        ld (FRAMES),hl

        call sprite
        call readpads
        ld bc,POS_PAD1+10
        call setpos
        ld a,(PAD1)
        call showpad
        ld bc,POS_PAD2+10
        call setpos
        ld a,(PAD2)
        call showpad
        ld bc,POS_PAUSE+10
        call setpos
        ld a,(PAUSES)
        call hex
        ld bc,POS_FRAME+10
        call setpos
        ld a,(FRAMES+1)
        call hex
        ld a,(FRAMES)
        call hex

        call movesprite
        call sound
        call remember
        jp main

; remember in save RAM every button ever pressed and the pause count
remember:
        ld a,(PAD1)
        ld hl,SEEN1
        or (hl)
        ld (hl),a
        ld a,(PAD2)
        ld hl,SEEN2
        or (hl)
        ld (hl),a
        ld a,$08
        ld ($fffc),a
        ld a,(SEEN1)
        ld hl,$8010
        cp (hl)
        jr z,same1
        ld (hl),a
same1:
        ld a,(SEEN2)
        ld hl,$8011
        cp (hl)
        jr z,same2
        ld (hl),a
same2:
        ld a,(PAUSES)
        ld hl,$8012
        cp (hl)
        jr z,same3
        ld (hl),a
same3:
        xor a
        ld ($fffc),a
        ret

writeresults:
        ld a,$08
        ld ($fffc),a
        ld hl,R_RAM
        ld de,$8009
        ld bc,5
        ldir
        xor a
        ld ($fffc),a
        ret

; PAD bits: 0 up, 1 down, 2 left, 3 right, 4 button 1, 5 button 2, 6 start
readpads:
        in a,($dc)
        cpl
        ld c,a
        and $3f
        ld b,a
        if_gg_start
        in a,($00)
        bit 7,a
        jr nz,nostart
        set 6,b
nostart:
        if_gg_end
        ld a,b
        ld (PAD1),a
        ld a,c             ; P2 up and down are bits 6 and 7 of $DC
        rlca
        rlca
        and 3
        ld b,a
        in a,($dd)
        cpl
        and $0f            ; left, right, 1, 2
        add a,a
        add a,a
        or b
        ld (PAD2),a
        ret

showpad:                   ; A = PAD bits, prints "UDLR12S" or dots
        ld c,a
        ld hl,padnames
        ld b,7
sp1:
        rr c
        ld a,(hl)
        jr c,sp2
        ld a,'.'
sp2:
        push bc
        call putc
        pop bc
        inc hl
        djnz sp1
        ret

movesprite:
        ld a,(PAD1)
        ld hl,SPRY
        bit 0,a
        jr z,ms1
        dec (hl)
ms1:
        bit 1,a
        jr z,ms2
        inc (hl)
ms2:
        ld hl,SPRX
        bit 2,a
        jr z,ms3
        dec (hl)
ms3:
        bit 3,a
        ret z
        inc (hl)
        ret

sprite:
        ld hl,$3f00
        call vaddr
        ld a,(SPRY)
        out (VDPD),a
        ld a,$d0
        out (VDPD),a
        ld hl,$3f80
        call vaddr
        ld a,(SPRX)
        out (VDPD),a
        ld a,'*'
        out (VDPD),a
        ret

; button 1: square wave from the PSG; button 2: a note on the FM unit.
; Game Gear: button 1 left speaker, button 2 right speaker.
sound:
        ld a,(PAD1)
        ld hl,LAST1
        cp (hl)
        ret z
        ld (hl),a
        bit 4,a
        jr nz,tone_on
        bit 5,a
        jr nz,tone2
        call psgoff
        jr fmpart
tone_on:
        if_gg_start
        ld a,$f0           ; left only
        bit 5,(hl)
        jr z,stereo
        ld a,$ff
stereo:
        out ($06),a
        if_gg_end
        call psgon
        jr fmpart
tone2:
        if_gg_start
        ld a,$0f           ; right only
        out ($06),a
        call psgon
        if_gg_end
        if_sms_start
        call psgoff
        if_sms_end
fmpart:
        if_sms_start
        ld a,(PAD1)
        bit 5,a
        jr z,fmoff
        ld a,$30           ; instrument 3, loudest
        ld b,$30
        call fmw
        ld a,$10
        ld b,$22
        call fmw
        ld a,$20
        ld b,$19           ; key on, block 4, A 440 Hz
        call fmw
        ret
fmoff:
        ld a,$20
        ld b,$09
        call fmw
        if_sms_end
        ret

fmw:                       ; register A, value B
        out ($f0),a
        call delay
        ld a,b
        out ($f1),a
        call delay
        ret

delay:
        push bc
        ld b,20
d1:
        djnz d1
        pop bc
        ret

psgon:
        ld a,$8e           ; channel 0, 440 Hz: period $0FE
        out (PSG),a
        ld a,$0f
        out (PSG),a
        ld a,$90
        out (PSG),a
        ret

psgoff:
        ld a,$9f
        out (PSG),a
        ld a,$bf
        out (PSG),a
        ld a,$df
        out (PSG),a
        ld a,$ff
        out (PSG),a
        ret

jingle:                    ; three rising notes at the start
        ld hl,notes
        ld b,3
jn1:
        ld a,(hl)
        out (PSG),a
        inc hl
        ld a,(hl)
        out (PSG),a
        inc hl
        ld a,$92
        out (PSG),a
        push bc
        ld b,8
jn2:
        xor a
        ld (VBL),a
jn3:
        halt
        ld a,(VBL)
        or a
        jr z,jn3
        djnz jn2
        pop bc
        djnz jn1
        call psgoff
        ret

ramtest:                   ; RAMLEN bytes from $c400 with pattern C
        ld hl,$c400
        ld de,RAMLEN
rt1:
        ld a,l
        xor h
        xor c
        ld (hl),a
        inc hl
        dec de
        ld a,d
        or e
        jr nz,rt1
        ld hl,$c400
        ld de,RAMLEN
rt2:
        ld a,l
        xor h
        xor c
        cp (hl)
        jr z,rt3
        ld a,'F'
        ld (R_RAM),a
rt3:
        inc hl
        dec de
        ld a,d
        or e
        jr nz,rt2
        ret

checksig:                  ; "BK", bank B, B xor $ff at HL
        ld a,(hl)
        cp 'B'
        jr nz,badsig
        inc hl
        ld a,(hl)
        cp 'K'
        jr nz,badsig
        inc hl
        ld a,(hl)
        cp b
        jr nz,badsig
        inc hl
        ld a,b
        cpl
        cp (hl)
        ret z
badsig:
        ld a,'F'
        ld (R_MAP),a
        ret

; ---- screen ----------------------------------------------------------
setreg:                    ; register B = A
        out (VDPC),a
        ld a,b
        or $80
        out (VDPC),a
        ret

vaddr:                     ; VRAM write address HL
        ld a,l
        out (VDPC),a
        ld a,h
        or $40
        out (VDPC),a
        ret

vdpinit:
        in a,(VDPC)
        ld hl,regs
        ld b,0
vi1:
        ld a,(hl)
        call setreg
        inc hl
        inc b
        ld a,b
        cp 11
        jr nz,vi1
        if_full_start
        ld hl,0            ; clear VRAM
        ld bc,$4000
        call clear
        if_full_end
        if_quick_start
        ld hl,0            ; clear the blank tiles and the name table only
        ld bc,$0400
        call clear
        ld hl,$3800
        ld bc,$0800
        call clear
        if_quick_end
        xor a              ; colours
        out (VDPC),a
        ld a,$c0
        out (VDPC),a
        ld hl,palette
        ld bc,PALBYTES
vi3:
        ld a,(hl)
        out (VDPD),a
        inc hl
        dec bc
        ld a,b
        or c
        jr nz,vi3
        ld hl,32           ; tiles 1..15: solid colour 1..15
        call vaddr
        ld d,1
vi4:
        ld b,8
vi5:
        ld e,4
        ld c,d
vi6:
        ld a,c
        rra
        ld c,a
        ld a,0
        jr nc,vi7
        ld a,$ff
vi7:
        out (VDPD),a
        dec e
        jr nz,vi6
        djnz vi5
        inc d
        ld a,d
        cp 16
        jr nz,vi4
        ld hl,32*32        ; the font in colour 1 at tiles 32..95
        ld c,1
        call loadfont
        if_full_start
        ld hl,160*32       ; in colour 2 at tiles 160..223
        ld c,2
        call loadfont
        ld hl,288*32       ; in colour 3 at tiles 288..351
        ld c,3
        call loadfont
        if_full_end
        ret

clear:                     ; BC bytes of VRAM from HL
        call vaddr
cl1:
        xor a
        out (VDPD),a
        dec bc
        ld a,b
        or c
        jr nz,cl1
        ret

loadfont:                  ; to VRAM HL in colour C (1..3)
        call vaddr
        ld hl,font
        ld de,512
lf1:
        ld b,(hl)
        xor a
        bit 0,c
        jr z,lf2
        ld a,b
lf2:
        out (VDPD),a
        xor a
        bit 1,c
        jr z,lf3
        ld a,b
lf3:
        out (VDPD),a
        xor a
        out (VDPD),a
        nop
        out (VDPD),a
        inc hl
        dec de
        ld a,d
        or e
        jr nz,lf1
        ret

setpos:                    ; name table position BC = row*64 + col*2
        ld hl,$3800
        add hl,bc
        ld (CUR),hl
        xor a
        ld (HIGH),a
        ld (OFFSET),a
        ret

putc:                      ; character A at the cursor
        push hl
        push bc
        ld c,a
        ld hl,(CUR)
        call vaddr
        ld a,(OFFSET)
        add a,c
        out (VDPD),a
        ld a,(HIGH)
        out (VDPD),a
        ld hl,(CUR)
        inc hl
        inc hl
        ld (CUR),hl
        pop bc
        pop hl
        ret

text:                      ; zero terminated HL at position BC
        push hl
        call setpos
        pop hl
tx1:
        ld a,(hl)
        or a
        ret z
        call putc
        inc hl
        jr tx1

result:                    ; label HL at BC, then PASS or FAIL from A
        push af
        call text
        pop af
        cp 'P'
        jr nz,rfail
        if_full_start
        ld a,128           ; green
        ld (OFFSET),a
        if_full_end
        ld hl,t_pass
        jr rprint
rfail:
        if_full_start
        ld a,32            ; red: tiles 288 on
        ld (OFFSET),a
        ld a,1
        ld (HIGH),a
        if_full_end
        ld hl,t_fail
rprint:
        call tx1
        xor a
        ld (OFFSET),a
        ld (HIGH),a
        ret

hex:                       ; A as two hex digits
        push af
        rrca
        rrca
        rrca
        rrca
        call nibble
        pop af
nibble:
        and $0f
        add a,'0'
        cp '9'+1
        jr c,putc
        add a,'A'-'9'-1
        jp putc

bars:                      ; colours 1..15, one column each
        ld bc,POS_BARS
        call bar
        ld bc,POS_BARS+64
bar:
        call setpos
        ld a,1
b1:
        push af
        call putc
        pop af
        inc a
        cp 16
        jr nz,b1
        ret

magic:      db "SMSDSAVE"
t_ram:      db "RAM       ",0
t_map:      db "MAPPER    ",0
t_sram:     db "SAVE RAM  ",0
t_page:     db "SAVE PAGE ",0
t_boot:     db "BOOTS     ",0
t_fm:       db "FM UNIT   ",0
t_pad1:     db "PAD 1     ",0
t_pad2:     db "PAD 2     ",0
t_frame:    db "FRAME     ",0
t_pass:     db "PASS",0
t_fail:     db "FAIL",0
padnames:   db "UDLR12S"
notes:      db $8c,$1a, $8a,$15, $8f,$11

regs:       db $04,$80,$ff,$ff,$ff,$ff,$fb,$00,$00,$00,$ff
"""

SMS_TAIL = r"""
title:      db "SMS DIAG 1",0
t_pause:    db "PAUSE     ",0
t_help:     db "1 PSG   2 FM",0
; --BBGGRR; background then sprite palette
palette:
        db $10,$3f,$0c,$03,$0f,$30,$33,$3c,$15,$2a,$01,$04,$05,$20,$11,$14
        db $00,$0f,$0c,$03,$0f,$30,$33,$3c,$15,$2a,$01,$04,$05,$20,$11,$14
PALBYTES equ 32
"""

GG_TAIL = r"""
title:      db "GG DIAG 1",0
t_pause:    db "PAUSE     ",0
t_help:     db "1 LEFT 2 RIGHT",0
; two bytes a colour: GGGGRRRR, 0000BBBB
palette:
        dw $0400,$0fff,$00f0,$000f,$00ff,$0f00,$0f0f,$0ff0
        dw $0555,$0aaa,$0007,$0070,$0077,$0700,$0707,$0770
        dw $0000,$00ff,$00f0,$000f,$00ff,$0f00,$0f0f,$0ff0
        dw $0555,$0aaa,$0007,$0070,$0077,$0700,$0707,$0770
PALBYTES equ 64
"""


def conditional(source, gg, quick):
    """blocks between if_NAME_start and if_NAME_end (not nested)"""
    wanted = {"gg": gg, "sms": not gg, "quick": quick, "full": not quick}
    out, skipping = [], False
    for line in source.splitlines():
        word = line.strip()
        mark = re.match(r"^if_(\w+?)_(start|end)$", word)
        if mark:
            skipping = mark.group(2) == "start" and not wanted[mark.group(1)]
        elif not skipping:
            out.append(line)
    return "\n".join(out) + "\n"


def positions():
    """name table offsets: 20 x 18 characters inside the Game Gear window"""
    col, row = 6, 3
    place = lambda r, c=0: ((row + r) * 64) + (col + c) * 2
    return {
        "POS_TITLE": place(0), "POS_RAM": place(2), "POS_MAP": place(3),
        "POS_SRAM": place(4), "POS_PAGE": place(5), "POS_BOOT": place(6),
        "POS_FM": place(7), "POS_PAD1": place(9), "POS_PAD2": place(10),
        "POS_PAUSE": place(11), "POS_FRAME": place(12), "POS_HELP": place(14),
        "POS_BARS": place(16, 2),
    }


def header(rom, region, size_code):
    rom[0x7FF0:0x7FF8] = b"TMR SEGA"
    rom[0x7FF8:0x7FFA] = b"  "
    rom[0x7FFA:0x7FFF] = bytes(5)
    rom[0x7FFF] = region << 4 | size_code      # 0: 256 KB, E: 64 KB
    total = sum(rom[:0x7FF0]) + sum(rom[0x8000:])
    rom[0x7FFA:0x7FFC] = bytes([total & 0xFF, total >> 8 & 0xFF])


def signatures(rom, bank_size, count):
    for b in range(count):
        at = b * bank_size + bank_size - 0x20
        rom[at:at + 4] = bytes([ord("B"), ord("K"), b, b ^ 0xFF])


def place(rom, image, limit):
    for address, value in image.items():
        if not 0 <= address < limit:
            raise SystemExit(f"code at {address:#x} beyond {limit:#x}")
        rom[address] = value


def diag(gg, quick=False):
    """quick: the shorter variant the full-machine simulation runs (4 banks,
    small RAM test, one font, no jingle)"""
    banks = 4 if quick else BANKS
    source = conditional(DIAG, gg, quick) + (GG_TAIL if gg else SMS_TAIL)
    source += "font:\n" + db_lines(font_data()) + "\n"
    symbols = dict(positions(), BANKS=banks,
                   RAMLEN=0x100 if quick else 0x1B00)
    image, found = assemble(source, symbols)
    # nothing may run into the first signature
    rom = bytearray([0xFF]) * (banks * BANK)
    place(rom, image, BANK - 0x20)
    signatures(rom, BANK, banks)
    header(rom, 0x7 if gg else 0x4, 0x0 if banks == 16 else 0xE)
    return bytes(rom), found


# ------------------------------------------------------------- mappers -----
MAPPER = r"""
VDPC    equ $bf
VDPD    equ $be
RES     equ $c100          ; done, result

        org 0
        PREFIX
        di
        im 1
        ld sp,$dff0
        jp start

        org $38
        reti
        org $66
        retn

        org $100
start:
        ld a,'P'
        ld (RES+1),a
        ld b,FIRSTBANK
next:
        ld a,b
        ld (SELECT),a
        ld hl,SIGNATURE
        ld a,(hl)
        cp 'B'
        jr nz,bad
        inc hl
        ld a,(hl)
        cp 'K'
        jr nz,bad
        inc hl
        ld a,(hl)
        cp b
        jr nz,bad
        jr good
bad:
        ld a,'F'
        ld (RES+1),a
good:
        inc b
        ld a,b
        cp COUNT
        jr nz,next

        ld hl,regs         ; show PASS or FAIL
        ld b,0
vi1:
        ld a,(hl)
        out (VDPC),a
        ld a,b
        or $80
        out (VDPC),a
        inc hl
        inc b
        ld a,b
        cp 11
        jr nz,vi1
        xor a
        out (VDPC),a
        ld a,$40
        out (VDPC),a
        ld bc,$4000
vi2:
        xor a
        out (VDPD),a
        dec bc
        ld a,b
        or c
        jr nz,vi2
        xor a
        out (VDPC),a
        ld a,$c0
        out (VDPC),a
        ld a,$10
        out (VDPD),a
        ld a,$3f
        out (VDPD),a
        xor a              ; font at tile 32
        out (VDPC),a
        ld a,$44
        out (VDPC),a
        ld hl,font
        ld de,512
lf1:
        ld a,(hl)
        out (VDPD),a
        xor a
        out (VDPD),a
        out (VDPD),a
        out (VDPD),a
        inc hl
        dec de
        ld a,d
        or e
        jr nz,lf1
        ld hl,$3800+10*64+12
        ld de,name
        call text
        ld hl,$3800+12*64+24
        ld a,(RES+1)
        cp 'P'
        ld de,t_pass
        jr z,show
        ld de,t_fail
show:
        call text
        ld a,$c0
        out (VDPC),a
        ld a,$81
        out (VDPC),a
        ld a,$a5
        ld (RES),a
stop:
        jr stop

text:
        ld a,l
        out (VDPC),a
        ld a,h
        or $40
        out (VDPC),a
tx1:
        ld a,(de)
        or a
        ret z
        out (VDPD),a
        xor a
        nop
        out (VDPD),a
        inc de
        jr tx1

t_pass: db "PASS",0
t_fail: db "FAIL",0
regs:   db $04,$80,$ff,$ff,$ff,$ff,$fb,$00,$00,$00,$ff
"""


def mapper_rom(title, select, signature, bank_size, count, first, prefix=""):
    source = MAPPER.replace("PREFIX", prefix)
    source += f'name:   db "{title}",0\nfont:\n' + db_lines(font_data()) + "\n"
    image, found = assemble(source, {
        "SELECT": select, "SIGNATURE": signature,
        "COUNT": count, "FIRSTBANK": first})
    rom = bytearray([0xFF]) * (128 * 1024)
    place(rom, image, bank_size - 0x20)
    signatures(rom, bank_size, count)
    return bytes(rom), found


# -------------------------------------------------------------- sound ------
SOUND = r"""
RES     equ $c100          ; 1: PSG tone, 2: FM note, 3: silence, finished

        org 0
        di
        ld sp,$dff0
        ld a,$9f           ; PSG silent
        out ($7f),a
        ld a,$bf
        out ($7f),a
        ld a,$df
        out ($7f),a
        ld a,$ff
        out ($7f),a
        ld a,3             ; FM unit and PSG both on
        out ($f2),a
        ld a,$8e           ; channel 0: period $0fe, 440 Hz
        out ($7f),a
        ld a,$0f
        out ($7f),a
        ld a,$90
        out ($7f),a
        ld a,1
        ld (RES),a
        call wait
        ld a,$9f
        out ($7f),a
        ld a,$30           ; instrument 3 (a plain sustained voice), loudest
        ld b,$30
        call fmw
        ld a,$10
        ld b,$22           ; F number $122, block 4: 440 Hz
        call fmw
        ld a,$20
        ld b,$19
        call fmw
        ld a,2
        ld (RES),a
        call wait
        ld a,$20
        ld b,$09
        call fmw
        ld a,3
        ld (RES),a
stop:
        jr stop

fmw:
        out ($f0),a
        call delay
        ld a,b
        out ($f1),a
        call delay
        ret
delay:
        push bc
        ld b,20
d1:
        djnz d1
        pop bc
        ret
wait:                      ; about 6 frames
        ld bc,$3800
w1:
        dec bc
        ld a,b
        or c
        jr nz,w1
        ret
"""


def sound_rom():
    image, found = assemble(SOUND)
    rom = bytearray([0xFF]) * 32768
    place(rom, image, 32768)
    return bytes(rom), found


def build():
    return {
        "smsdiag.sms": diag(False)[0],
        "ggdiag.gg": diag(True)[0],
        "smsquick.sms": diag(False, True)[0],
        "ggquick.gg": diag(True, True)[0],
        "sound.sms": sound_rom()[0],
        # Codemasters: a write to $8000 selects the 16 KB bank seen there
        "codemasters.sms": mapper_rom("CODEMASTERS MAPPER", 0x8000, 0xBFE0,
                                      BANK, 8, 0)[0],
        # Korean: $A000 selects the 16 KB bank at $8000
        "korean.sms": mapper_rom("KOREAN A000 MAPPER", 0xA000, 0xBFE0,
                                 BANK, 8, 0)[0],
        # MSX style: the cartridge starts "AB"; $0000 selects the 8 KB bank
        # at $8000. ($41 $42 are harmless instructions.)
        "msx.sms": mapper_rom("KOREAN MSX MAPPER", 0x0000, 0x9FE0,
                              0x2000, 16, 0, prefix="db $41,$42")[0],
    }


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    out = pathlib.Path(sys.argv[1])
    out.mkdir(parents=True, exist_ok=True)
    for name, data in build().items():
        (out / name).write_bytes(data)
        print(f"{out / name}: {len(data)} bytes")
