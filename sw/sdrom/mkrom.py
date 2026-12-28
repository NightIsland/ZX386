#!/usr/bin/env python3
"""Pad an option ROM to a 512-byte multiple, set its size byte and checksum.

usage: mkrom.py in.bin out.rom
The last byte of the padded image is set so that all bytes add up to 0 mod 256.
"""
import sys

data = bytearray(open(sys.argv[1], 'rb').read())
if data[:2] != b'\x55\xaa':
    sys.exit('no 55 AA signature')
size = (len(data) + 511) // 512 * 512
data += bytes(size - len(data))
if size > 16384:
    sys.exit('ROM is %d bytes: over the 16 KB page it is loaded into' % size)
data[2] = size // 512
data[-1] = 0
data[-1] = (-sum(data)) & 0xFF
open(sys.argv[2], 'wb').write(data)
print('%s: %d bytes, checksum %02X' % (sys.argv[2], size, data[-1]))
