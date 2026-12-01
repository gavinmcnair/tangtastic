#!/usr/bin/env python3
"""bin2hex16.py IN OUT: a binary as one 16-bit little-endian word per line, for $readmemh."""
import sys
b = open(sys.argv[1], 'rb').read()
b += b'\0' * (len(b) & 1)
open(sys.argv[2], 'w').write(''.join('%04x\n' % (b[i] | b[i + 1] << 8) for i in range(0, len(b), 2)))
