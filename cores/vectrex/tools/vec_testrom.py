#!/usr/bin/env python3
"""A stand-in system ROM for the Vectrex core's simulation, written for this
project (none of the console's ROM). 6809 machine code made by a small
assembler below. It does what the real system ROM does to the hardware: sets
up the VIA, zeroes the beam, sets brightness and velocities through the DAC,
times lines with timer 1, blanks with the shift register, waits for a frame
with timer 2, plays a tone on the sound chip, reads the joystick through the
comparator and the buttons through the sound chip's port, and reads a byte
from the cartridge.

  vec_testrom.py out_dir      writes testbios.bin (8192 bytes) and testcart.bin

The picture: a square (start shifted sideways by joystick X, which is read
by successive approximation through the comparator), a diagonal whose
brightness is cartridge byte 0x0010, and a short dot. Button 1 makes the
square bright, otherwise it is dim."""
import sys, os

VIA = 0xD000
ORB, ORA, DDRB, DDRA, T1CL, T1CH, T1LL, T1LH, T2CL, T2CH, SR, ACR, PCR, IFR, IER = \
    [VIA + i for i in range(15)]
CAND = 0xC800      # RAM variables
POTX = 0xC801
BTN = 0xC802
CARTB = 0xC803

class Asm:
    def __init__(self, org):
        self.org = org
        self.b = bytearray()
        self.labels = {}
        self.fix = []
    def pc(self): return self.org + len(self.b)
    def label(self, n): self.labels[n] = self.pc()
    def emit(self, *bs): self.b.extend(bs)
    def ext(self, op, addr):
        if op > 255: self.emit(op >> 8, op & 255)
        else: self.emit(op)
        self.emit(addr >> 8, addr & 255)
    def imm(self, op, v): self.emit(op, v & 255)
    def br(self, op, name):
        self.emit(op, 0)
        self.fix.append((len(self.b) - 1, name))
    def resolve(self):
        for pos, name in self.fix:
            off = self.labels[name] - (self.org + pos + 1)
            assert -128 <= off <= 127, (name, off)
            self.b[pos] = off & 255
    # 6809 opcodes used
    def lds(self, v): self.emit(0x10, 0xCE, v >> 8, v & 255)
    def lda(self, v): self.imm(0x86, v)
    def ldb(self, v): self.imm(0xC6, v)
    def lda_m(self, a): self.ext(0xB6, a)
    def ldb_m(self, a): self.ext(0xF6, a)
    def sta(self, a): self.ext(0xB7, a)
    def stb(self, a): self.ext(0xF7, a)
    def clr(self, a): self.ext(0x7F, a)
    def anda(self, v): self.imm(0x84, v)
    def andb(self, v): self.imm(0xC4, v)
    def ora_i(self, v): self.imm(0x8A, v)
    def eora(self, v): self.imm(0x88, v)
    def bitb(self, v): self.imm(0xC5, v)
    def bita(self, v): self.imm(0x85, v)
    def nop(self, n=1): self.emit(*([0x12] * n))
    def jmp(self, name):
        self.emit(0x7E, 0, 0); self.fix16 = getattr(self, 'fix16', []); self.fix16.append((len(self.b) - 2, name))
    def jsr(self, name):
        self.emit(0xBD, 0, 0); self.fix16 = getattr(self, 'fix16', []); self.fix16.append((len(self.b) - 2, name))
    def rts(self): self.emit(0x39)
    def resolve16(self):
        for pos, name in getattr(self, 'fix16', []):
            a = self.labels[name]
            self.b[pos] = a >> 8; self.b[pos + 1] = a & 255

def build():
    a = Asm(0xE000)
    # ---------------- reset ----------------
    a.label('start')
    a.lds(0xCBFF)
    a.lda(0x98); a.sta(ACR)           # timer 1 one shot with PB7, shift out under phi2
    a.lda(0xCC); a.sta(PCR)           # CA2 low (zero), CB2 low (blank)
    a.lda(0xFF); a.sta(DDRA)
    a.lda(0x9F); a.sta(DDRB)
    a.clr(ORB)
    # read cartridge byte 0x0010 into RAM
    a.lda_m(0x0010); a.sta(CARTB)
    # sound: tone A, mixer, volume
    for reg, val in ((0, 0x40), (1, 0x00), (7, 0x3E), (8, 0x0F)):
        a.lda(reg); a.sta(ORA); a.lda(0x18); a.sta(ORB); a.clr(ORB)
        a.lda(val); a.sta(ORA); a.lda(0x10); a.sta(ORB); a.clr(ORB)
    # reference (offset) = 0: mux 1, sample, then hold
    a.clr(ORA); a.lda(0x02); a.sta(ORB); a.lda(0x03); a.sta(ORB); a.clr(ORB); a.lda(0x01); a.sta(ORB)

    # ---------------- one frame ----------------
    a.label('frame')
    # zero the beam
    a.lda(0xCC); a.sta(PCR); a.nop(16)
    a.lda(0xCE); a.sta(PCR)
    a.lda(0xFF); a.sta(ORA)           # (dac value kept)
    # joystick X by successive approximation: PB2:1 = 0 selects pot X
    a.clr(CAND)
    a.clr(ORB)
    for bit in (0x80, 0x40, 0x20, 0x10, 8, 4, 2, 1):
        a.lda_m(CAND); a.ora_i(bit); a.sta(CAND); a.eora(0x80); a.sta(ORA)
        a.nop(4)
        a.ldb_m(ORB); a.bitb(0x20)
        a.br(0x26, 'k%d' % bit)         # BNE: pot > dac, keep the bit
        a.lda_m(CAND); a.anda(~bit & 255); a.sta(CAND)
        a.label('k%d' % bit)
    a.lda_m(CAND); a.eora(0x80); a.sta(POTX)
    # buttons: the sound chip's port A (register 14), buttons are low
    a.lda(0x0E); a.sta(ORA); a.lda(0x18); a.sta(ORB); a.clr(ORB)
    a.clr(DDRA)
    a.lda(0x08); a.sta(ORB)
    a.nop(2)
    a.lda_m(ORA); a.sta(BTN)
    a.clr(ORB)
    a.lda(0xFF); a.sta(DDRA)
    # brightness for the square: bright when button 1 (bit 0) is low
    a.lda_m(BTN); a.anda(1)
    a.br(0x26, 'dim')                  # BNE: bit 0 set = not pressed
    a.lda(0x7F)
    a.br(0x20, 'setz')
    a.label('dim'); a.lda(0x30)
    a.label('setz')
    a.jsr('set_z')
    # move (blank) sideways by the joystick, then draw the square
    a.lda_m(POTX)
    a.sta(CAND)                        # dx for the move
    a.clr(ORB)                         # (mux 0)
    a.lda(0x00); a.sta(ORA); a.clr(ORB); a.lda(1); a.sta(ORB)      # y velocity 0
    a.lda_m(CAND); a.sta(ORA)          # x velocity = joystick
    a.lda(0x00); a.sta(SR); a.nop(10)  # blank
    a.lda(40); a.sta(T1CL); a.clr(T1CH)
    a.jsr('wait_t1')
    # square: right, up, left, down with beam on; first move to the lower left
    for (dy, dx, scale, on) in ((0xC4, 0xC4, 30, 0),     # to the lower left (-60,-60)
                                (0x00, 0x3C, 60, 1),
                                (0x3C, 0x00, 60, 1),
                                (0x00, 0xC4, 60, 1),
                                (0xC4, 0x00, 60, 1)):
        a.lda(dy); a.sta(ORA); a.clr(ORB); a.lda(1); a.sta(ORB)
        a.lda(dx); a.sta(ORA)
        a.lda(0xFF if on else 0x00); a.sta(SR); a.nop(10)
        a.lda(scale); a.sta(T1CL); a.clr(T1CH)
        a.jsr('wait_t1')
    # diagonal, brightness from the cartridge
    a.lda(0x00); a.sta(SR); a.nop(2)
    a.lda_m(CARTB); a.jsr('set_z')
    for (dy, dx, scale, on) in ((0xE0, 0x20, 40, 0), (0x30, 0x30, 70, 1)):
        a.lda(dy); a.sta(ORA); a.clr(ORB); a.lda(1); a.sta(ORB)
        a.lda(dx); a.sta(ORA)
        a.lda(0xFF if on else 0x00); a.sta(SR); a.nop(10)
        a.lda(scale); a.sta(T1CL); a.clr(T1CH)
        a.jsr('wait_t1')
    a.lda(0x00); a.sta(SR); a.nop(2)
    a.clr(ORA)
    # wait for the frame: timer 2, 30000 cycles
    a.lda(0x30); a.sta(T2CL); a.lda(0x75); a.sta(T2CH)
    a.label('w2')
    a.lda_m(IFR); a.anda(0x20)
    a.br(0x27, 'w2')                   # BEQ
    a.jmp('frame')

    a.label('wait_t1')
    a.lda_m(IFR); a.anda(0x40)
    a.br(0x27, 'wait_t1')
    a.clr(ORA)                         # velocity off
    a.rts()

    a.label('set_z')                   # A = brightness: mux 2, sample, hold
    a.sta(ORA); a.lda(0x04); a.sta(ORB); a.lda(0x05); a.sta(ORB); a.clr(ORB); a.lda(1); a.sta(ORB)
    a.rts()

    a.resolve(); a.resolve16()
    rom = bytearray([0xFF] * 8192)
    code = bytes(a.b)
    assert len(code) < 8000
    rom[0:len(code)] = code
    rom[0x1FFE] = a.labels['start'] >> 8
    rom[0x1FFF] = a.labels['start'] & 255
    return bytes(rom), a.labels

if __name__ == '__main__':
    out = sys.argv[1]
    os.makedirs(out, exist_ok=True)
    rom, labels = build()
    open(out + '/testbios.bin', 'wb').write(rom)
    cart = bytearray(4096)
    for i in range(4096): cart[i] = (i * 7 + 3) & 255
    cart[0x0010] = 0x7F
    open(out + '/testcart.bin', 'wb').write(cart)
    print('testbios.bin 8192 bytes, code', max(labels.values()) - 0xE000, 'bytes; labels',
          {k: hex(v) for k, v in labels.items() if k in ('start', 'frame')})
