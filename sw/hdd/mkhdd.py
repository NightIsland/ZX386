#!/usr/bin/env python3
"""Make a hard disk image (hdd.img) for ZX386: a partition table with one
active FAT16 partition, formatted, and optionally bootable FreeDOS.

usage: mkhdd.py [--size MB] [--freedos] [--label NAME] out.img

  --size MB    image size (default 500; 16 to 2000). Up to 504 MB the disk has
               16 heads and 63 sectors per track, above that 255 heads.
  --freedos    install FreeDOS (sw/hdd/freedos: kernel 2042, FreeCOM 0.82pl3,
               the kernel's FAT16 boot sector) with CONFIG.SYS and
               AUTOEXEC.BAT, and make a C:\\GAMES folder. C:\\DOS gets
               SDDRIVE.COM (sw/sddrive: the SD card as a drive letter) and
               CuteMouse 2.0 (CTMOUSE.EXE), both loaded by AUTOEXEC.BAT,
               and JEMMEX.EXE (XMS/EMS/upper memory; CONFIG.SYS start-up menu).
  --setup      the setup disk: FreeDOS plus NEWDISK.COM (from newdisk.asm) and
               FreeDOS SYS.COM in C:\\DOS, with a start-up message on using them.

Needs nasm (for mbr.asm), mkfs.fat (dosfstools) and mtools.
"""
import argparse, os, struct, subprocess, sys, tempfile

here = os.path.dirname(os.path.abspath(__file__))
ap = argparse.ArgumentParser()
ap.add_argument('out')
ap.add_argument('--size', type=int, default=500)
ap.add_argument('--freedos', action='store_true')
ap.add_argument('--setup', action='store_true')
ap.add_argument('--label', default=None)
a = ap.parse_args()
if a.setup:
    a.freedos = True
if not 16 <= a.size <= 2000:
    sys.exit('size must be 16 to 2000 MB (FAT16)')

spt = 63
heads = 16 if a.size * 2048 <= 1024 * 16 * 63 else 255
cyls = min(1024, a.size * 2048 // (heads * spt))
total = cyls * heads * spt
start = spt                                     # partition at cylinder 0, head 1
psize = total - start
tmp = tempfile.mkdtemp()

def chs(lba):
    c, r = divmod(lba, heads * spt)
    h, s = divmod(r, spt)
    c = min(c, 1023)
    return bytes([h, ((c >> 2) & 0xC0) | (s + 1), c & 0xFF])

# the partition, formatted FAT16
part = os.path.join(tmp, 'part.img')
with open(part, 'wb') as f:
    f.truncate(psize * 512)
label = a.label or ('ZX386SETUP' if a.setup else 'FREEDOS' if a.freedos else 'ZX386')
subprocess.check_call(['mkfs.fat', '-F', '16', '-h', str(start), '-g', '%d/%d' % (heads, spt),
                       '-D', '0x80', '-n', label, '-i', '2D386386', part], stdout=subprocess.DEVNULL)

env = dict(os.environ, MTOOLS_SKIP_CHECK='1')
def m(*args):
    subprocess.check_call(list(args), env=env)

if a.freedos:
    fd = os.path.join(here, 'freedos')
    bs = bytearray(open(part, 'rb').read(512))
    boot = open(os.path.join(fd, 'fat16com.bin'), 'rb').read()
    # the FreeDOS boot code around this partition's BPB (bytes 3..3Dh), as SYS does
    nb = bytearray(boot)
    nb[3:0x3E] = bs[3:0x3E]
    with open(part, 'r+b') as f:
        f.write(nb)
    m('mcopy', '-i', part, os.path.join(fd, 'KERNEL.SYS'), '::/KERNEL.SYS')
    m('mcopy', '-i', part, os.path.join(fd, 'COMMAND.COM'), '::/COMMAND.COM')
    cfg = os.path.join(tmp, 'CONFIG.SYS')
    # Start-up menu: 1 = JEMMEX (XMS, EMS page frame at E000, upper memory at
    # D000-DFFF, DOS in the HMA); 2 = JEMMEX without upper memory; 3 = no
    # memory manager. C800-CFFF holds the disk ROM and its variables.
    jemm = 'DEVICE=C:\\DOS\\JEMMEX.EXE FRAME=E000 NOINVLPG'
    open(cfg, 'w', newline='\r\n').write(
        'MENUDEFAULT=1,5\n'
        'MENU 1 - FreeDOS with EMS and upper memory (JEMMEX)\n'
        'MENU 2 - FreeDOS with EMS, no upper memory\n'
        'MENU 3 - FreeDOS without a memory manager\n'
        '1?' + jemm + ' X=C800-CFFF I=D000-DFFF\n'
        '2?' + jemm + ' X=C800-DFFF NOHI\n'
        '1?DOS=HIGH,UMB\n'
        '2?DOS=HIGH\n'
        'FILES=40\nBUFFERS=20\nLASTDRIVE=Z\n'
        # with XMS: FreeCOM's XMS-swapping build (3 KB resident instead of ~70)
        '12?SHELL=C:\\FREECOM\\COMMAND.COM C:\\FREECOM\\ /E:1024 /P\n'
        '3?SHELL=C:\\COMMAND.COM C:\\ /E:1024 /P\n')
    aut = os.path.join(tmp, 'AUTOEXEC.BAT')
    msg = 'ECHO ZX386 - FreeDOS. Games go in C:\\GAMES.\n'
    if a.setup:
        msg = ('ECHO ZX386 setup disk (FreeDOS)\nECHO.\n'
               'ECHO   NEWDISK name size   make a new disk image on the SD card\n'
               'ECHO                       (NEWDISK on its own for help)\n'
               'ECHO   SYS D:              put FreeDOS on drive D:\n')
    if a.setup:
        msg += 'ECHO   The SD card itself is the drive SDDRIVE named above.\n'
    open(aut, 'w', newline='\r\n').write(
        '@ECHO OFF\nPROMPT $P$G\nPATH C:\\;C:\\DOS\nSET BLASTER=A220 I7 D1 T3\n'
        'LH C:\\DOS\\SDDRIVE\nLH C:\\DOS\\CTMOUSE\nECHO.\n' + msg + 'ECHO.\n')
    m('mcopy', '-i', part, cfg, '::/CONFIG.SYS')
    m('mcopy', '-i', part, aut, '::/AUTOEXEC.BAT')
    m('mmd', '-i', part, '::/GAMES')
    m('mmd', '-i', part, '::/DOS')
    # SDDRIVE (the SD card as a drive letter) and CuteMouse (GPL, mouse driver)
    sdd = os.path.join(tmp, 'SDDRIVE.COM')
    subprocess.check_call(['nasm', '-f', 'bin', os.path.join(here, '../sddrive/sddrive.asm'), '-o', sdd])
    m('mcopy', '-i', part, sdd, '::/DOS/SDDRIVE.COM')
    m('mcopy', '-i', part, os.path.join(fd, 'CTMOUSE.EXE'), '::/DOS/CTMOUSE.EXE')
    # JEMMEX 5.87 (Japheth, Artistic licence): XMS, EMS and upper memory
    m('mcopy', '-i', part, os.path.join(fd, 'JEMMEX.EXE'), '::/DOS/JEMMEX.EXE')
    # FreeCOM 0.82pl3 XMS-swap build (sourceforge freedos FreeCOM/082pl3)
    # (it must be called COMMAND.COM: it reopens itself by that name)
    m('mmd', '-i', part, '::/FREECOM')
    m('mcopy', '-i', part, os.path.join(fd, 'FCX.COM'), '::/FREECOM/COMMAND.COM')
    if a.setup:
        for f in ('mbr', 'nosys'):
            subprocess.check_call(['nasm', '-f', 'bin', os.path.join(here, f + '.asm'),
                                   '-o', os.path.join(here, f + '.bin')])
        nd = os.path.join(tmp, 'NEWDISK.COM')
        subprocess.check_call(['nasm', '-f', 'bin', '-i', here + '/',
                               os.path.join(here, 'newdisk.asm'), '-o', nd])
        m('mcopy', '-i', part, nd, '::/DOS/NEWDISK.COM')
        m('mcopy', '-i', part, os.path.join(fd, 'SYS.COM'), '::/DOS/SYS.COM')

# the MBR: our boot code and one active partition
mbrbin = os.path.join(tmp, 'mbr.bin')
subprocess.check_call(['nasm', '-f', 'bin', os.path.join(here, 'mbr.asm'), '-o', mbrbin])
mbr = bytearray(open(mbrbin, 'rb').read())
ptype = 0x04 if psize < 65536 else 0x06
mbr[446:462] = (bytes([0x80]) + chs(start) + bytes([ptype]) + chs(total - 1)
                + struct.pack('<II', start, psize))
mbr[440:444] = struct.pack('<I', 0x2D386386)    # disk signature

with open(a.out, 'wb') as f:
    f.write(mbr)
    f.write(bytes((start - 1) * 512))
    with open(part, 'rb') as p:
        while True:
            chunk = p.read(1 << 20)
            if not chunk:
                break
            f.write(chunk)
print('%s: %d MB, CHS %d/%d/%d, FAT16%s' % (a.out, total * 512 // 1048576, cyls, heads, spt,
                                            ', FreeDOS setup disk' if a.setup else ', FreeDOS' if a.freedos else ''))
