#!/usr/bin/env python3
"""The Z80 routine that stands in for the ROM's LD-BYTES while "Loading: Fast"
takes a block straight from the tape file. It reads the block from two ports
and leaves the registers the way the ROM does. Writes rtl/trap_rom.vh.

Entry (the ROM's own, at 0x0556): A = wanted flag byte, carry = load (set) or
verify (clear), IX = address, DE = length. Exit through the ROM's SA/LD-RET
(0x053F): carry set if the block was right.
"""
import os
import sys

BASE = 0x3900          # where it appears, only while it runs
DATA = 0xF5            # port: next byte of the block
STAT = 0xF7            # port: bit 0 a byte is ready, bit 1 the block is over

# (label, bytes) ; ('rel', name) is a relative jump, ('abs', name) an address
PROG = [
    (None, [0x14]),                      # INC D
    (None, [0x08]),                      # EX AF,AF'
    (None, [0x15]),                      # DEC D
    (None, [0xF3]),                      # DI
    (None, [0x3E, 0x0F]),                # LD A,0x0F      white border, as the ROM
    (None, [0xD3, 0xFE]),                # OUT (0xFE),A
    (None, [0x21, 0x3F, 0x05]),          # LD HL,0x053F   SA/LD-RET
    (None, [0xE5]),                      # PUSH HL
    ('flag', [0xCD, ('abs', 'getb')]),   # CALL getb      the flag byte
    (None, [0x65]),                      # LD H,L         parity
    (None, [0x08]),                      # EX AF,AF'      A wanted, carry load
    (None, [0xCB, 0x11]),                # RL C           keep the carry
    (None, [0xAD]),                      # XOR L
    (None, [0xC0]),                      # RET NZ         another kind of block
    (None, [0x79]),                      # LD A,C
    (None, [0x1F]),                      # RRA            carry back
    (None, [0x08]),                      # EX AF,AF'
    ('loop', [0x7A]),                    # LD A,D
    (None, [0xB3]),                      # OR E
    (None, [0x28, ('rel', 'last')]),     # JR Z,last
    (None, [0xCD, ('abs', 'getb')]),     # CALL getb
    (None, [0x7C]),                      # LD A,H
    (None, [0xAD]),                      # XOR L
    (None, [0x67]),                      # LD H,A
    (None, [0x08]),                      # EX AF,AF'
    (None, [0x30, ('rel', 'verify')]),   # JR NC,verify
    (None, [0xDD, 0x75, 0x00]),          # LD (IX+0),L
    (None, [0x18, ('rel', 'next')]),     # JR next
    ('verify', [0xDD, 0x7E, 0x00]),      # LD A,(IX+0)
    (None, [0xAD]),                      # XOR L          (clears carry)
    (None, [0xC0]),                      # RET NZ         differs
    ('next', [0xDD, 0x23]),              # INC IX
    (None, [0x1B]),                      # DEC DE
    (None, [0x08]),                      # EX AF,AF'
    (None, [0x18, ('rel', 'loop')]),     # JR loop
    ('last', [0xCD, ('abs', 'getb')]),   # CALL getb      the checksum
    (None, [0x7C]),                      # LD A,H
    (None, [0xAD]),                      # XOR L
    (None, [0xFE, 0x01]),                # CP 1           carry if parity is 0
    (None, [0xC9]),                      # RET
    ('getb', [0xDB, STAT]),              # IN A,(STAT)
    (None, [0x1F]),                      # RRA
    (None, [0x38, ('rel', 'got')]),      # JR C,got
    (None, [0x1F]),                      # RRA
    (None, [0x30, ('rel', 'getb')]),     # JR NC,getb
    (None, [0xC1]),                      # POP BC         block too short:
    (None, [0xAF]),                      # XOR A          no carry, zero,
    (None, [0xC9]),                      # RET            as a ROM time-out
    ('got', [0xDB, DATA]),               # IN A,(DATA)
    (None, [0x6F]),                      # LD L,A
    (None, [0xC9]),                      # RET
]


def assemble():
    labels, pc = {}, BASE
    for label, code in PROG:
        if label:
            labels[label] = pc
        pc += sum(2 if isinstance(b, tuple) and b[0] == 'abs' else 1
                  for b in code)
    out, pc = [], BASE
    for _, code in PROG:
        for b in code:
            if not isinstance(b, tuple):
                out.append(b)
                pc += 1
            elif b[0] == 'abs':
                out += [labels[b[1]] & 255, labels[b[1]] >> 8]
                pc += 2
            else:
                d = labels[b[1]] - (pc + 1)
                assert -128 <= d <= 127
                out.append(d & 255)
                pc += 1
    return out, labels


def main():
    code, labels = assemble()
    assert len(code) <= 128
    here = os.path.dirname(os.path.abspath(__file__))
    lines = ['// made by tools/trap_rom.py: do not edit',
             "localparam [7:0] TRAP_FLAG = 8'h%02x;   // low byte of 'flag'"
             % (labels['flag'] & 255),
             'function [7:0] trap_rom(input [6:0] a);', '   case(a)']
    lines += ["      7'd%d: trap_rom = 8'h%02x;" % (i, b)
              for i, b in enumerate(code)]
    lines += ["      default: trap_rom = 8'hc9;", '   endcase', 'endfunction']
    open(os.path.join(here, '..', 'rtl', 'trap_rom.vh'), 'w').write(
        '\n'.join(lines) + '\n')
    print('trap routine: %d bytes' % len(code), file=sys.stderr)


if __name__ == '__main__':
    main()
