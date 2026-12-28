# Disk images for ZX386

- `newdisk.asm` builds `NEWDISK.COM`, the DOS tool on the setup disk that makes
  a new disk image straight onto the SD card, always in one piece. It needs
  the ZX386 disk ROM v2 (`sw/sdrom`), whose INT 13h functions E0h-E2h give it
  raw access to the card. `nasm -f bin mbr.asm -o mbr.bin`,
  `nasm -f bin nosys.asm -o nosys.bin`, then
  `nasm -f bin newdisk.asm -o NEWDISK.COM`.
- `mbr.asm`: the master boot record written to new hard disks (mkhdd.py and
  NEWDISK). `nosys.asm`: the boot sector of a formatted disk with no DOS yet.
- `mkhdd.py` makes images on a computer: `--setup` for the setup disk
  (`python3 mkhdd.py setup.img --size 16 --setup`), `--freedos` for a bootable
  FreeDOS disk, or a plain formatted disk.
- `freedos/`: FreeDOS kernel 2042, FreeCOM 0.82pl3, SYS.COM and the kernel's
  FAT16 boot sector (GPL; see `freedos/COPYING`), from the FreeDOS project on
  SourceForge.
