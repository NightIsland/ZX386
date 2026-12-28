#!/usr/bin/env python3
"""Build sd.img for the system simulation: a 64 MB card with an MBR, one FAT32
partition, and /MACHINES/ZX386/HDD.IMG = a 4 MB test disk whose boot sector is
sw/sdrom/hddtest.asm (needs nasm, mkfs.fat and mtools).

usage: mksd.py [out.img] [--frag] [--scatter=N] [--hdd=FILE]
--frag moves the image's last cluster away so that it is fragmented.
--scatter=N moves every Nth cluster of each image (HDD.IMG and FD.IMG) to
free clusters near the end of the card, so each is in many pieces.
--hdd=FILE uses FILE (e.g. from sw/hdd/mkhdd.py) as HDD.IMG instead of the test disk.
--floppy adds FD.IMG (1.44 MB, boot sector sw/sdrom/fdtest.asm) and a ZX386.CFG
that puts it in A: and boots from it. --ima names it FD.IMA instead.
For the disk ROM's choice between two cards (sdcards.sh): --nofolder leaves
/MACHINES/ZX386 out, --oldrom changes a byte of its SDDISK.ROM, and --fw adds a
TBBLUE.FW to the root. --noimg
leaves HDD.IMG out. --cfg=TEXT writes a ZX386.CFG (/ = new line).
"""
import os, subprocess, sys, tempfile

out = next((a for a in sys.argv[1:] if not a.startswith('--')), 'sd.img')
frag = '--frag' in sys.argv
scatter = next((int(a[10:]) for a in sys.argv if a.startswith('--scatter=')), 0)
here = os.path.dirname(os.path.abspath(__file__))
tmp = tempfile.mkdtemp()

# the test disk: boot sector + SECTORnnn markers at 100-102
mbr = os.path.join(tmp, 'mbr.bin')
subprocess.check_call(['nasm', '-f', 'bin', os.path.join(here, '../../sw/sdrom/hddtest.asm'), '-o', mbr])
hdd = bytearray(8 * 16 * 63 * 512)
b = open(mbr, 'rb').read()
hdd[:len(b)] = b
for n in (100, 101, 102):
    hdd[n * 512:n * 512 + 9] = b'SECTOR%d' % n
hddf = os.path.join(tmp, 'HDD.IMG')
open(hddf, 'wb').write(hdd)
for arg in sys.argv[1:]:
    if arg.startswith('--hdd='):
        hddf = arg[6:]
        hdd = open(hddf, 'rb').read()

def fragment(img, path, every=0):
    """Move the file's last cluster to a free cluster further on (FAT32), or
    with every=N, every Nth cluster to free clusters counting down from the
    end of the FAT."""
    import struct
    b = bytearray(open(img, 'rb').read())
    spc, res, nf = b[13], struct.unpack_from('<H', b, 14)[0], b[16]
    fsz, root = struct.unpack_from('<I', b, 36)[0], struct.unpack_from('<I', b, 44)[0]
    fat, data, cb = res * 512, (res + nf * fsz) * 512, spc * 512
    nxt = lambda c: struct.unpack_from('<I', b, fat + c * 4)[0] & 0x0FFFFFFF
    def setf(c, v):
        for k in range(nf):
            struct.pack_into('<I', b, fat + k * fsz * 512 + c * 4, v)
    def find(c, name):
        while c < 0x0FFFFFF8:
            for i in range(data + (c - 2) * cb, data + (c - 1) * cb, 32):
                if b[i:i + 11] == name:
                    return (struct.unpack_from('<H', b, i + 20)[0] << 16) | struct.unpack_from('<H', b, i + 26)[0]
            c = nxt(c)
    c = root
    for n in path:
        c = find(c, n)
    chain = [c]
    while nxt(chain[-1]) < 0x0FFFFFF8:
        chain.append(nxt(chain[-1]))
    def move(i, new):
        assert nxt(new) == 0
        src, dst = data + (chain[i] - 2) * cb, data + (new - 2) * cb
        b[dst:dst + cb] = b[src:src + cb]
        setf(chain[i - 1], new)
        setf(new, chain[i + 1] if i + 1 < len(chain) else 0x0FFFFFFF)
        setf(chain[i], 0)
        chain[i] = new
    if not every:
        move(len(chain) - 1, chain[-1] + 100)
    else:
        free = (fsz * 512 // 4) - 1
        while free * cb + data > len(b):
            free -= 1
        for i in range(every - 1, len(chain), every):
            while nxt(free) != 0:
                free -= 1
            move(i, free)
            free -= 1
    open(img, 'wb').write(b)

# the card: MBR with one FAT32 (LBA) partition from block 2048
size = 64 * 1024 * 1024
part = os.path.join(tmp, 'part.img')
with open(part, 'wb') as f:
    f.truncate(size - 2048 * 512)
subprocess.check_call(['mkfs.fat', '-F', '32', '-n', 'ZX386TEST', part], stdout=subprocess.DEVNULL)
env = dict(os.environ, MTOOLS_SKIP_CHECK='1')
def m(*a): subprocess.check_call(list(a), env=env)
m('mmd', '-i', part, '::/MACHINES')
if '--fw' in sys.argv:
    fw = os.path.join(tmp, 'TBBLUE.FW'); open(fw, 'wb').write(b'firmware')
    m('mcopy', '-i', part, fw, '::/TBBLUE.FW')
folder = '--nofolder' not in sys.argv
if not folder:
    m('mmd', '-i', part, '::/OTHER')
    sys.argv = [a for a in sys.argv if a not in ('--floppy', '--frag')]
    frag, scatter = False, 0
else:
    m('mmd', '-i', part, '::/MACHINES/ZX386')
    rom = bytearray(open(os.path.join(here, '../../roms/sddisk.rom'), 'rb').read())
    if '--oldrom' in sys.argv:
        rom[-2] ^= 0xFF
    romf = os.path.join(tmp, 'SDDISK.ROM'); open(romf, 'wb').write(rom)
    m('mcopy', '-i', part, romf, '::/MACHINES/ZX386/SDDISK.ROM')
    m('mcopy', '-i', part, os.path.join(here, '../../roms/bios.rom'), '::/MACHINES/ZX386/BIOS.ROM')
    if '--noimg' not in sys.argv:
        m('mcopy', '-i', part, hddf, '::/MACHINES/ZX386/HDD.IMG')
if '--floppy' in sys.argv:
    fdb = os.path.join(tmp, 'fd.bin')
    subprocess.check_call(['nasm', '-f', 'bin', os.path.join(here, '../../sw/sdrom/fdtest.asm'), '-o', fdb])
    fd = bytearray(2880 * 512)
    fd[:512] = open(fdb, 'rb').read()
    fd[19 * 512:19 * 512 + 4] = b'FD19'
    ext = 'IMA' if '--ima' in sys.argv else 'IMG'
    fdf = os.path.join(tmp, 'FD.' + ext); open(fdf, 'wb').write(fd)
    m('mcopy', '-i', part, fdf, '::/MACHINES/ZX386/FD.' + ext)
    cfg = os.path.join(tmp, 'ZX386.CFG')
    txt = b'C=hdd.img\r\nD=\r\nA=fd.%s\r\nBOOT=A\r\n' % ext.lower().encode()
    open(cfg, 'wb').write(txt + b' ' * (510 - len(txt)) + b'\r\n')
    m('mcopy', '-i', part, cfg, '::/MACHINES/ZX386/ZX386.CFG')
for arg in sys.argv[1:]:
    if arg.startswith('--cfg=') and folder:
        cfg = os.path.join(tmp, 'ZX386.CFG')
        txt = arg[6:].replace('/', '\r\n').encode()
        open(cfg, 'wb').write(txt + b' ' * (510 - len(txt)) + b'\r\n')
        m('mcopy', '-o', '-i', part, cfg, '::/MACHINES/ZX386/ZX386.CFG')
if frag:
    fragment(part, (b'MACHINES   ', b'ZX386      ', b'HDD     IMG'))
if scatter:
    fragment(part, (b'MACHINES   ', b'ZX386      ', b'HDD     IMG'), scatter)
    if '--floppy' in sys.argv:
        fragment(part, (b'MACHINES   ', b'ZX386      ', ('FD      ' + ext).encode()), scatter)

card = bytearray(2048 * 512)
pe = bytes([0x00, 0, 0, 0, 0x0C, 0, 0, 0]) + (2048).to_bytes(4, 'little') + ((size // 512) - 2048).to_bytes(4, 'little')
card[446:462] = pe
card[510:512] = b'\x55\xaa'
with open(out, 'wb') as f:
    f.write(card)
    f.write(open(part, 'rb').read())
print('%s: %d MB card, HDD.IMG %d KB%s' % (out, size >> 20, len(hdd) >> 10, ' (fragmented)' if frag else ''))
