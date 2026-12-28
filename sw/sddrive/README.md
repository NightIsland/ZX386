# SDDRIVE: the SD card as a DOS drive

`SDDRIVE.COM` is a DOS network redirector (INT 2Fh, AH=11h) that makes the
ZX386's SD card file system (FAT32 or FAT16, the partition the disk ROM
found) a drive letter. It does the FAT work itself and reaches the card
through the disk ROM v2's raw card functions (INT 13h, DL=80h, AH=E0h card
information, E1h read, E2h write), the same ones NEWDISK uses.

    nasm -f bin sddrive.asm -o SDDRIVE.COM

Usage and limits are in `boards/zxnext/README.md` ("The SD card as a DOS
drive"). Inside: the open file's first cluster and directory entry position
live in the redirector-owned fields of DOS's SFT, so there is no file table;
the search position for FIND NEXT lives in the DTA's search block. Writes go
straight to the card (FAT, directory and FSInfo at the end of each call),
and the disk ROM's FAT block cache is invalidated after any FAT change.
Cached FAT and directory blocks are dropped at the start of each open, find,
create, delete, rename and directory call, in case another program (NEWDISK)
changed the card.

## Test

`test/run_test.py` runs FreeDOS in QEMU with `test/shim.asm` standing in for
the disk ROM (the "card" is BIOS disk 81h, a hidden-type partition so
FreeDOS does not mount it itself) and a batch file that exercises the drive:
DIR, TYPE, COPY both ways (a 3 MB file), MD/RD, REN, DEL with wildcards and
of a long-named file, 200 files in one directory (the directory grows), the
disk image protection, and `test/t56.asm` (renames across directories,
extended open, seek from the end, truncate). Then it checks the card with
`fsck.fat` and compares the files.

    python3 test/run_test.py [--fat16] [--spc=N] [workdir]

Needs qemu-system-i386, nasm, mtools and dosfstools. Results on 19 Dec 2026:
0 failures for FAT32 with 1, 8 and 64 blocks per cluster, and FAT16 (about
40 s each). The test build has `-DDEBUG`, which traces every call to port
E9h (QEMU's `-debugcon`, kept in the work folder as `debug.log`).
