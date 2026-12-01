; Test cartridge for this NES core. Written for this project; public domain
; (CC0). Shows both gamepads, plays a note while A is held (noise while B is
; held), checks the cartridge's bank switching and keeps a start counter in
; battery backed cartridge RAM.
;
; Built three times by build.py: MAPPER = 0 (NROM, 32 KB), 1 (MMC1) or
; 4 (MMC3). For the banked ones every bank carries its number at its start.
;
; What a simulation reads, in console RAM:
;   $0300 $A5 once running      $0301 pad 1       $0302 pad 2
;   $0303 starts, low (BCD)     $0304 starts, high
;   $0305 save RAM: 1 new, 2 kept and intact, 3 kept but damaged, 0 none
;   $0306 banks: 1 good, 2 bad  $0307 frames (low)  $0308 frames (high)

ptr     = $00           ; 2 bytes
pad1    = $02
pad2    = $03
nmiflag = $04
frames  = $05           ; 2 bytes
count   = $07           ; 2 bytes, BCD
savest  = $09
bankst  = $0A
tmp     = $0B
page    = $0C
paused  = $0E
irqs    = $0F

report  = $0300

PPUCTRL   = $2000
PPUMASK   = $2001
PPUSTATUS = $2002
PPUSCROLL = $2005
PPUADDR   = $2006
PPUDATA   = $2007

SAVE      = $6000       ; "SAV1", count (2), check (2)
PATTERN   = $6100       ; 32 bytes of every page up to $7FFF, each its
                        ; address folded: every sector of the save has some

.org $C000

reset:
        SEI
        CLD
        LDX #$40
        STX $4017
        LDX #$FF
        TXS
        INX
        STX PPUCTRL
        STX PPUMASK
        STX $4010
        BIT PPUSTATUS
wait1:  BIT PPUSTATUS
        BPL wait1
        LDA #0
        TAX
clear:  STA $00,X
        STA $0200,X
        STA $0300,X
        INX
        BNE clear
wait2:  BIT PPUSTATUS
        BPL wait2

        JSR mapper_init
        JSR save_check
        JSR bank_check

        ; palette
        LDA #$3F
        STA PPUADDR
        LDA #$00
        STA PPUADDR
        LDX #0
pal:    LDA palette,X
        STA PPUDATA
        INX
        CPX #32
        BNE pal

        ; empty the first nametable and its attributes
        LDA #$20
        STA PPUADDR
        LDA #$00
        STA PPUADDR
        LDX #4
        LDY #0
        LDA #0
nt:     STA PPUDATA
        INY
        BNE nt
        DEX
        BNE nt

        ; attribute bytes: three colour sets for the bars at the bottom
        LDA #$23
        STA PPUADDR
        LDA #$F0
        STA PPUADDR
        LDX #0
attr:   LDA attributes,X
        STA PPUDATA
        INX
        CPX #8
        BNE attr

        ; the texts
        LDX #0
texts:  LDA textlist,X
        STA ptr
        LDA textlist+1,X
        STA ptr+1
        ORA ptr
        BEQ texts_done
        TXA
        PHA
        JSR draw
        PLA
        TAX
        INX
        INX
        JMP texts
texts_done:

        ; colour bars: three rows of solid tiles
        LDA #$23
        STA PPUADDR
        LDA #$40
        STA PPUADDR
        LDX #0
bars:   TXA
        LSR
        LSR
        LSR
        AND #3
        CLC
        ADC #1              ; tiles 1..4: solid in colour 1, 2, 3
        CMP #4
        BNE bar_ok
        LDA #1
bar_ok: STA PPUDATA
        INX
        CPX #96
        BNE bars

        JSR draw_results

        ; sound: square 1 and noise ready, silent
        LDA #$09
        STA $4015
        LDA #$30
        STA $4000
        STA $400C
        LDA #$08
        STA $4001

        BIT PPUSTATUS
        LDA #0
        STA PPUSCROLL
        STA PPUSCROLL
        LDA #CTRL
        STA PPUCTRL
        LDA #$0A            ; background on, left column too
        STA PPUMASK
        LDA #$A5
        STA report

mainloop:
        LDA nmiflag
        BEQ mainloop
        LDA #0
        STA nmiflag
        JSR read_pads
        JSR make_sound
        LDA pad1
        STA report+1
        LDA pad2
        STA report+2
        LDA frames
        STA report+7
        LDA frames+1
        STA report+8
        JMP mainloop

; ---- picture updates happen in the blanking interval -----------------------
nmi:
        PHA
        TXA
        PHA
        TYA
        PHA
        INC frames
        BNE nmi1
        INC frames+1
nmi1:
        ; pad 1 on row 10, pad 2 on row 12: a mark under each held button
        LDA #$21
        STA PPUADDR
        LDA #$4B
        STA PPUADDR
        LDA pad1
        JSR draw_pad
        LDA #$21
        STA PPUADDR
        LDA #$8B
        STA PPUADDR
        LDA pad2
        JSR draw_pad
        ; frame counter, row 14
        LDA #$21
        STA PPUADDR
        LDA #$CB
        STA PPUADDR
        LDA frames+1
        JSR hex
        LDA frames
        JSR hex
        JSR mapper_frame
        BIT PPUSTATUS
        LDA #0
        STA PPUSCROLL
        STA PPUSCROLL
        LDA #CTRL
        STA PPUCTRL
        LDA #1
        STA nmiflag
        PLA
        TAY
        PLA
        TAX
        PLA
        RTI

; A: eight buttons, bit 0 first: A B Select Start Up Down Left Right
draw_pad:
        STA tmp
        LDX #0
dp1:    LSR tmp
        BCC dp_off
        LDA buttons,X
        BNE dp_put
dp_off: LDA #'-'
dp_put: STA PPUDATA
        LDA #' '
        STA PPUDATA
        INX
        CPX #8
        BNE dp1
        RTS

hex:    PHA
        LSR
        LSR
        LSR
        LSR
        JSR nibble
        PLA
        AND #15
nibble: CMP #10
        BCC digit
        ADC #6              ; carry is set: 7 more
digit:  ADC #'0'
        STA PPUDATA
        RTS

; ptr: two bytes of nametable address, text, 0
draw:   LDY #0
        LDA (ptr),Y
        STA PPUADDR
        INY
        LDA (ptr),Y
        STA PPUADDR
        INY
draw1:  LDA (ptr),Y
        BEQ draw2
        STA PPUDATA
        INY
        BNE draw1
draw2:  RTS

draw_results:
        ; starts, row 17
        LDA #$22
        STA PPUADDR
        LDA #$2B
        STA PPUADDR
        LDA count+1
        JSR hex
        LDA count
        JSR hex
        ; save RAM state, row 19
        LDA savest
        ASL
        TAX
        LDA savetexts,X
        STA ptr
        LDA savetexts+1,X
        STA ptr+1
        JSR draw
        ; banks, row 21
        LDA bankst
        ASL
        TAX
        LDA banktexts,X
        STA ptr
        LDA banktexts+1,X
        STA ptr+1
        JSR draw
        RTS

read_pads:
        LDA #1
        STA $4016
        LDA #0
        STA $4016
        LDX #8
rp:     LDA $4016
        LSR
        ROR pad1
        LDA $4017
        LSR
        ROR pad2
        DEX
        BNE rp
        RTS

make_sound:
        LDA pad1
        AND #1
        BEQ no_a
        LDA #$BF            ; half duty, full volume
        STA $4000
        LDA paused
        AND #1
        BNE b_test
        LDA #$FD            ; about 440 Hz
        STA $4002
        LDA #$00
        STA $4003
        LDA #1
        STA paused
        JMP b_test
no_a:   LDA #$30
        STA $4000
        LDA paused
        AND #$FE
        STA paused
b_test: LDA pad1
        AND #2
        BEQ no_b
        LDA #$3A
        STA $400C
        LDA #$06
        STA $400E
        LDA #$08
        STA $400F
        RTS
no_b:   LDA #$30
        STA $400C
        RTS

; ---- battery RAM -----------------------------------------------------------
save_check:
        ; is there RAM at all?
        LDA #$5A
        STA $6008
        LDA #0
        STA tmp
        LDA $6008
        CMP #$5A
        BNE ram_missing
        LDA #$A7
        STA $6008
        LDA $6008
        CMP #$A7
        BEQ ram_there
ram_missing:
        JMP no_ram
ram_there:

        ; a record from last time?
        LDX #0
magic:  LDA SAVE,X
        CMP magictext,X
        BNE fresh
        INX
        CPX #4
        BNE magic
        LDA SAVE+4
        EOR #$FF
        CMP SAVE+6
        BNE fresh
        LDA SAVE+5
        EOR #$FF
        CMP SAVE+7
        BNE fresh
        LDA SAVE+4
        STA count
        LDA SAVE+5
        STA count+1
        JSR pattern_check   ; sets savest 2 or 3
        JMP count_up
fresh:  LDA #0
        STA count
        STA count+1
        LDA #1
        STA savest
        JSR pattern_write
        LDX #0
fm:     LDA magictext,X
        STA SAVE,X
        INX
        CPX #4
        BNE fm
count_up:                   ; the 2A03 has no decimal mode: by hand
        LDA count
        JSR bcd_inc
        STA count
        BCC counted
        LDA count+1
        JSR bcd_inc
        STA count+1
counted:
        LDA count
        STA SAVE+4
        EOR #$FF
        STA SAVE+6
        LDA count+1
        STA SAVE+5
        EOR #$FF
        STA SAVE+7
        JMP save_done
no_ram: LDA #0
        STA savest
save_done:
        LDA count
        STA report+3
        LDA count+1
        STA report+4
        LDA savest
        STA report+5
        RTS

; A: two decimal digits, plus one; carry set when it wraps to 00
bcd_inc:
        CLC
        ADC #1
        STA tmp
        AND #$0F
        CMP #$0A
        BNE bcd_low_ok
        LDA tmp
        CLC
        ADC #6
        STA tmp
bcd_low_ok:
        LDA tmp
        CMP #$A0
        BCC bcd_done        ; carry clear
        LDA #0              ; carry stays set
bcd_done:
        RTS

pattern_write:
        LDA #<PATTERN
        STA ptr
        LDA #>PATTERN
        STA ptr+1
        LDY #0
pw:     TYA
        EOR ptr+1
        STA (ptr),Y
        INY
        CPY #32
        BNE pw
        LDY #0
        INC ptr+1
        LDA ptr+1
        CMP #$80
        BNE pw
        RTS

pattern_check:
        LDA #2
        STA savest
        LDA #<PATTERN
        STA ptr
        LDA #>PATTERN
        STA ptr+1
        LDY #0
pc:     TYA
        EOR ptr+1
        CMP (ptr),Y
        BEQ pc_ok
        LDA #3
        STA savest
        RTS
pc_ok:  INY
        CPY #32
        BNE pc
        LDY #0
        INC ptr+1
        LDA ptr+1
        CMP #$80
        BNE pc
        RTS

; ---- bank switching ----------------------------------------------------------
; mapper_init, bank_check, mapper_frame (called every vertical blank), irq and
; the value CTRL for the picture chip are provided per mapper (build.py)

magictext:  .text "SAV1"
buttons:    .text "ABSTUDLR"

palette:
        .byte $0F,$30,$16,$12, $0F,$27,$2A,$12, $0F,$14,$1C,$38, $0F,$30,$30,$30
        .byte $0F,$30,$16,$12, $0F,$27,$2A,$12, $0F,$14,$1C,$38, $0F,$30,$30,$30
attributes:
        .byte $00,$00,$55,$55,$AA,$AA,$00,$00

textlist:
        .word t_title, t_cart, t_pad1, t_pad2, t_frames, t_starts, t_help, 0
t_title:  .byte $20,$8B
          .text "NES CHECK"
          .byte 0
t_cart:   .byte $20,$C8
          .text CARTNAME
          .byte 0
t_pad1:   .byte $21,$44
          .text "PAD 1"
          .byte 0
t_pad2:   .byte $21,$84
          .text "PAD 2"
          .byte 0
t_frames: .byte $21,$C4
          .text "FRAME"
          .byte 0
t_starts: .byte $22,$24
          .text "STARTS"
          .byte 0
t_help:   .byte $22,$E4
          .text "HOLD A: TONE  B: NOISE"
          .byte 0

savetexts: .word s_none, s_new, s_kept, s_bad
s_none:   .byte $22,$64
          .text "NO CARTRIDGE RAM      "
          .byte 0
s_new:    .byte $22,$64
          .text "SAVE RAM: NEW RECORD  "
          .byte 0
s_kept:   .byte $22,$64
          .text "SAVE RAM: KEPT, INTACT"
          .byte 0
s_bad:    .byte $22,$64
          .text "SAVE RAM: DAMAGED     "
          .byte 0
banktexts: .word b_none, b_good, b_bad
b_none:   .byte $22,$A4
          .text "BANKS: NOT TESTED"
          .byte 0
b_good:   .byte $22,$A4
          .text "BANKS: GOOD      "
          .byte 0
b_bad:    .byte $22,$A4
          .text "BANKS: BAD       "
          .byte 0
