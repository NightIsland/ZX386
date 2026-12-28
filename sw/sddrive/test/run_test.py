#!/usr/bin/env python3
"""Test SDDRIVE under QEMU with FreeDOS (needs qemu-system-i386, nasm,
mkfs.fat, mtools, fsck.fat).

usage: run_test.py [--fat16] [--spc=N] [workdir]

C: is a FreeDOS disk from sw/hdd/mkhdd.py with SHIM.COM (stands in for the
disk ROM's card functions, using BIOS disk 81h), SDDRIVE.COM and TEST.BAT.
The "card" is BIOS disk 81h: an MBR with one hidden-type partition (so
FreeDOS does not mount it itself) formatted FAT32 (or FAT16). After the run
the card is checked with fsck.fat and its files compared with what the
test should have left there.
"""
import os, random, shutil, struct, subprocess, sys, time

here = os.path.dirname(os.path.abspath(__file__))
top = os.path.abspath(os.path.join(here, '../../..'))
fat16 = '--fat16' in sys.argv
spc = next((int(a[6:]) for a in sys.argv if a.startswith('--spc=')), 8)
TIMEOUT = next((int(a[10:]) for a in sys.argv if a.startswith('--timeout=')), 600)
work = next((a for a in sys.argv[1:] if not a.startswith('--')), '/tmp/sddtest')
shutil.rmtree(work, ignore_errors=True)
os.makedirs(work)
env = dict(os.environ, MTOOLS_SKIP_CHECK='1')

def run(*a, **k):
    return subprocess.run(list(a), check=True, env=env, **k)

# programs
run('nasm', '-f', 'bin', '-DDEBUG', os.path.join(here, '../sddrive.asm'), '-o', os.path.join(work, 'SDDRIVE.COM'))
run('nasm', '-f', 'bin', os.path.join(here, 'shim.asm'), '-o', os.path.join(work, 'SHIM.COM'))
run('nasm', '-f', 'bin', os.path.join(here, 't56.asm'), '-o', os.path.join(work, 'T56.COM'))

# the card
CARD_MB = 128
PSTART = 2048
card = os.path.join(work, 'card.img')
part = os.path.join(work, 'part.img')
psize = CARD_MB * 2048 - PSTART
with open(part, 'wb') as f:
    f.truncate(psize * 512)
if fat16:
    run('mkfs.fat', '-F', '16', '-s', str(spc), '-n', 'CARD', part, stdout=subprocess.DEVNULL)
else:
    run('mkfs.fat', '-F', '32', '-s', str(spc), '-n', 'CARD', part, stdout=subprocess.DEVNULL)
rnd = random.Random(386)
big = bytes(rnd.getrandbits(8) for _ in range(3 * 1024 * 1024 + 1234))
files = {
    'README.TXT': b'Hello from the SD card.\r\nSecond line.\r\n',
    'BIG.BIN': big,
    'Long File Name.txt': b'a file with a long name\r\n',
    'DIR1/SUB/A.DAT': b'A' * 5000,
    'DIR1/SUB/B.DAT': b'B' * 100,
    'DIR1/SUB/C.TXT': b'C' * 70000,
    'MACHINES/ZX386/HDD.IMG': bytes(65536),
}
for name, data in files.items():
    p = os.path.join(work, 'src_' + name.replace('/', '_'))
    open(p, 'wb').write(data)
    d = ''
    for comp in name.split('/')[:-1]:
        d += '/' + comp
        subprocess.run(['mmd', '-i', part, '::' + d], env=env, stderr=subprocess.DEVNULL)
    run('mcopy', '-i', part, p, '::/' + name)

def fat_info(img):
    b = open(img, 'rb').read(512)
    bps, spc_, res, nf = struct.unpack_from('<HBHB', b, 11)
    rootents = struct.unpack_from('<H', b, 17)[0]
    fsz = struct.unpack_from('<H', b, 22)[0] or struct.unpack_from('<I', b, 36)[0]
    rootclus = struct.unpack_from('<I', b, 44)[0] if struct.unpack_from('<H', b, 22)[0] == 0 else 0
    rootlba = res + nf * fsz
    data = rootlba + (rootents * 32 + 511) // 512
    return spc_, res, fsz, rootclus, rootlba, data

def find_dir_clus(img, path):
    """cluster of a directory (FAT32 or FAT16), following short names"""
    spc_, res, fsz, rootclus, rootlba, data = fat_info(img)
    f = open(img, 'rb')
    def read_dir(clus):
        if clus == 0:
            f.seek(rootlba * 512)
            return f.read(data * 512 - rootlba * 512)
        out = b''
        while 2 <= clus < 0x0FFFFFF8:
            f.seek((data + (clus - 2) * spc_) * 512)
            out += f.read(spc_ * 512)
            f.seek(res * 512 + clus * (4 if rootclus else 2))
            clus = struct.unpack('<I' if rootclus else '<H', f.read(4 if rootclus else 2))[0]
            if not rootclus and clus >= 0xFFF8:
                break
            clus &= 0x0FFFFFFF
        return out
    clus = rootclus
    for comp in path.split('/'):
        d = read_dir(clus)
        name = comp.upper().ljust(11).encode()
        for i in range(0, len(d), 32):
            e = d[i:i + 32]
            if e[0] == 0:
                break
            if e[:11] == name and e[11] & 0x10:
                clus = struct.unpack_from('<H', e, 20)[0] << 16 | struct.unpack_from('<H', e, 26)[0]
                break
        else:
            raise SystemExit('no ' + path)
    return clus

zx = find_dir_clus(part, 'MACHINES/ZX386')
shim = bytearray(open(os.path.join(work, 'SHIM.COM'), 'rb').read())
i = 3 + 4 + 20                      # ci_zx: after the jmp, old13 and 5 dwords
shim[i:i + 4] = struct.pack('<I', zx)
open(os.path.join(work, 'SHIM.COM'), 'wb').write(shim)

mbr = bytearray(512)
mbr[446:462] = bytes([0, 0, 0, 0, 0x1C if not fat16 else 0x1E, 0, 0, 0]) + struct.pack('<II', PSTART, psize)
mbr[510:512] = b'\x55\xaa'
with open(card, 'wb') as f:
    f.write(mbr)
    f.write(bytes((PSTART - 1) * 512))
    f.write(open(part, 'rb').read())

# C:
cimg = os.path.join(work, 'c.img')
run(sys.executable, os.path.join(top, 'sw/hdd/mkhdd.py'), '--freedos', '--size', '32', cimg, stdout=subprocess.DEVNULL)
cstart = struct.unpack_from('<I', open(cimg, 'rb').read(512), 454)[0]
C = cimg + '@@' + str(cstart * 512)
many = '\n'.join('FOR %%%%i IN (%s) DO COPY C:\\CONFIG.SYS E:\\MANY\\F%%%%i.TXT > NUL'
                 % ' '.join(str(n) for n in range(a, a + 20)) for a in range(1, 201, 20))
test = r"""@ECHO OFF
C:\SHIM
C:\SDDRIVE > C:\OUT\LOAD.TXT
DIR E:\ > C:\OUT\DIR1.TXT
TYPE E:\README.TXT > C:\OUT\TYPE.TXT
COPY E:\BIG.BIN C:\BIG.BIN > C:\OUT\CP1.TXT
COPY C:\BIG.BIN E:\BIG2.BIN > C:\OUT\CP2.TXT
MD E:\NEWDIR
MD E:\NEWDIR\DEEP
COPY C:\KERNEL.SYS E:\NEWDIR\DEEP\K.SYS > NUL
E:
CD \NEWDIR
ECHO hello> E:\NEWDIR\ECHO.TXT
ECHO world>> E:\NEWDIR\ECHO.TXT
REN E:\NEWDIR\ECHO.TXT E2.TXT
DIR E:\NEWDIR > C:\OUT\DIR2.TXT
CD \
C:
DEL E:\LONGFI~1.TXT
COPY E:\DIR1\SUB\*.* E:\NEWDIR > C:\OUT\CP3.TXT
DEL E:\NEWDIR\*.DAT
MD E:\GONE
RD E:\GONE
DEL E:\MACHINES\ZX386\HDD.IMG > C:\OUT\PROT1.TXT
DIR E:\MACHINES\ZX386 > C:\OUT\DIR3.TXT
MD E:\MANY
""" + many + r"""
DIR E:\MANY /W > C:\OUT\DIR4.TXT
DEL E:\MANY\F1??.TXT
C:\T56 > C:\OUT\T56.TXT
DIR E:\ /S > C:\OUT\DIR5.TXT
ECHO DONE > C:\OUT\DONE.TXT
"""
open(os.path.join(work, 'TEST.BAT'), 'w', newline='\r\n').write(test)
open(os.path.join(work, 'AUTOEXEC.BAT'), 'w', newline='\r\n').write(
    '@ECHO OFF\nPATH C:\\\nCALL C:\\TEST.BAT\n')
run('mmd', '-i', C, '::/OUT')
for n in ('SHIM.COM', 'SDDRIVE.COM', 'T56.COM', 'TEST.BAT', 'AUTOEXEC.BAT'):
    run('mcopy', '-o', '-i', C, os.path.join(work, n), '::/' + n)

# run
q = subprocess.Popen(['qemu-system-i386', '-m', '16', '-display', 'none', '-monitor', 'none',
                      '-debugcon', 'file:' + os.path.join(work, 'debug.log'),
                      '-drive', 'file=%s,format=raw,if=ide,index=0' % cimg,
                      '-drive', 'file=%s,format=raw,if=ide,index=1' % card,
                      '-boot', 'c'], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
t0 = time.time()
done = False
while time.time() - t0 < TIMEOUT:
    time.sleep(3)
    r = subprocess.run(['mtype', '-i', C, '::/OUT/DONE.TXT'], env=env, capture_output=True)
    if r.returncode == 0 and b'DONE' in r.stdout:
        done = True
        break
time.sleep(2)
q.kill()
print('QEMU run %s after %.0f s' % ('finished' if done else 'TIMED OUT', time.time() - t0))

# results
for n in ('LOAD', 'DIR1', 'TYPE', 'CP1', 'CP2', 'DIR2', 'CP3', 'PROT1', 'DIR3', 'DIR4', 'T56', 'DIR5'):
    r = subprocess.run(['mtype', '-i', C, '::/OUT/%s.TXT' % n], env=env, capture_output=True)
    print('==== %s' % n)
    print(r.stdout.decode('latin-1').replace('\r', ''))

with open(card, 'rb') as f:
    f.seek(PSTART * 512)
    open(part, 'wb').write(f.read())
fails = 0
def check(cond, what):
    global fails
    print(('ok   ' if cond else 'FAIL ') + what)
    if not cond:
        fails += 1
r = subprocess.run(['fsck.fat', '-n', '-v', part], capture_output=True)
out = r.stdout.decode('latin-1')
check(r.returncode == 0, 'fsck.fat: no errors (exit %d)' % r.returncode)
if r.returncode != 0:
    print(out[-3000:])
def card_file(name):
    r = subprocess.run(['mtype', '-i', part, '::/' + name], env=env, capture_output=True)
    return r.stdout if r.returncode == 0 else None
def c_file(name):
    r = subprocess.run(['mtype', '-i', C, '::/' + name], env=env, capture_output=True)
    return r.stdout if r.returncode == 0 else None
check(c_file('BIG.BIN') == big, 'BIG.BIN copied card -> C: intact')
check(card_file('BIG2.BIN') == big, 'BIG2.BIN copied C: -> card intact')
check(card_file('KMOVED.SYS') == c_file('KERNEL.SYS'), 'KERNEL.SYS -> NEWDIR/DEEP/K.SYS -> renamed to /KMOVED.SYS')
check(card_file('NEWDIR/E2.TXT') == b'hello\r\nworld\r\n', 'ECHO > and >> then REN')
check(card_file('NEWDIR/C.TXT') == files['DIR1/SUB/C.TXT'], 'COPY *.* into NEWDIR')
check(card_file('NEWDIR/A.DAT') is None, 'DEL *.DAT')
check(card_file('Long File Name.txt') is None, 'DEL of a long-named file by its short name')
check(card_file('MACHINES/ZX386/HDD.IMG') == files['MACHINES/ZX386/HDD.IMG'], 'disk image protected')
check(card_file('SUBMOVED/A.DAT') == files['DIR1/SUB/A.DAT'], 'directory moved')
check(card_file('EXT.TXT') == b'abc', 'extended open, write, truncate')
check(card_file('MANY/F200.TXT') == c_file('CONFIG.SYS') and card_file('MANY/F150.TXT') is None
      and card_file('MANY/F99.TXT') is not None, '200 files, then DEL F1??.TXT')
r = subprocess.run(['mdir', '-i', part, '::/GONE'], env=env, capture_output=True)
check(r.returncode != 0, 'MD then RD')
print('%d failures' % fails)
sys.exit(1 if fails else 0)
