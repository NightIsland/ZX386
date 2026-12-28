# Installing ZX386 on a ZX Spectrum Next (KS3 / issue 5)

The Next firmware (System/Next 26.11) loads `core3.bit` on an issue 5 board,
and loads the files listed in `core.cfg` into SRAM before it starts the core.
Each `resource=FILE,PAGE` line copies FILE to 16 KiB page PAGE, which is SRAM
byte address PAGE x 0x4000:

| File | Page | SRAM address | Copied by the loader to |
|---|---|---|---|
| `bios.rom` (64 KB) | 0 | 0x00000 | F0000 |
| `vgabios.rom` (32 KB) | 4 | 0x10000 | C0000 |
| `sddisk.rom` (7 KB) | 6 | 0x18000 | C8000 |

At power-on `rtl/zx386/zx386_boot.sv` holds the CPU in reset, checks for the
55 AA signature of the VGA BIOS at 0x10000, copies both ROMs to where a PC
expects them, then lets the CPU start. If there is no signature there it tries
0x50000 (pages counted from 0x40000). If neither has one, the CPU still starts
without a BIOS, so the screen stays blank.

## The bitstream header

Vivado 2026.1 writes a long `.bit` header (field a holds the design name plus
version and checksum strings), which puts the sync word at byte ~502. The Next
firmware won't take that, and it files a flashed core under the name in field a.
`vivado/zx386_core3.tcl` rewrites field a to `zx386;UserID=00010000` and keeps
everything else byte for byte (the same fix as D32Next's `package.sh`). Don't
change the name once the core is flashed.

### Core version (TBBLUE.FW 1.48 and later)

From TBBLUE.FW 1.48 the firmware reads the core's version from the UserID in
field a and uses it to decide whether `core3.bit` on the card is an update for
the core in Flash. The version is set in one place, `vivado/zx386_version.tcl`
(`set zx386_version 0.05.00`, which is UserID `00050000`); the build sets
Vivado's `BITSTREAM.CONFIG.USERID` from it and writes it into `core3.bit`.
**Raise it for every release** (e.g. `0.02.00`, or `0.01.00.01` for a quick
fix): two different builds with the same version can't be ordered, so the
firmware won't offer the update. Changing only the version needs a new
bitstream, not a new implementation run; or re-header the last build in the
Tcl Console:

    source vivado/zx386_version.tcl
    source vivado/zx386_core3.tcl
    zx386_core3 build/system/zx386.bit build/system/core3.bit zx386 [zx386_userid $zx386_version]

Phoebus's `corever` tool (`corever core3.bit`, or `.corever` on the Next)
shows the design name, build date and version of a file.

With 1.48 the core runs from Flash once it is flashed, so `core3.bit` need
not stay in `/machines/zx386/`; keep it there only to flash or update the
core. The ROMs, `core.cfg` and the disk images are still needed. No `core.bit` or `core2.bit` is made,
so an older board is never offered this bitstream.

## Steps

1. Build with a bitstream, in Vivado's Tcl Console:

       cd Z:/Desktop/Projects/ZX386
       set argv {1}
       source vivado/zx386_build.tcl

   It writes `build/system/zx386.bit` and `build/system/core3.bit`.
2. On the Next's boot card, make the folder `/machines/zx386/` and copy into it:
   - `build/system/core3.bit` (with TBBLUE.FW 1.48 or later, only needed
     to flash or update the core)
   - `roms/bios.rom`, `roms/vgabios.rom` and `roms/sddisk.rom`
   - `setup.img` renamed to `hdd.img`, and `boards/zxnext/zx386.cfg`
     (optional; see below)
   - `boards/zxnext/core.cfg`
3. Hold **C** during a hard reset to open the extra cores menu. Pick a slot
   (8-31), press SPACE to choose ZX386 and flash it, then ENTER to run.

The picture goes to both HDMI and VGA: always a 640x480 frame at 60 Hz
(25 MHz pixel clock), with 400-line modes such as text and mode 13h centred
between black bars. Programs that wait for the vertical retrace see these
60 frames a second too, also in modes that ran at 70 Hz on a real VGA. HDMI carries the sound too (see Sound). Colours are
6 bits per channel, as on a real VGA card. Without `hdd.img` the
expected result is the BIOS banner followed by "No bootable device".

## Buttons

- **RESET**: a short press restarts the PC (like a PC's reset button; the
  ROMs loaded at start-up are kept). Held for a second, it reboots into the
  Next's own core (flash slot 1), as other Next cores do.
- **NMI**: opens the disk menu over the picture (it is drawn on an overlay,
  so it works in graphics modes and in games too). The PC is paused while it
  is open. Up/Down picks a disk image, then:
  - **A**: put it in A: now (choosing the image already in A: empties A:);
  - **C** / **D**: use it as C: or D: from the next restart;
  - **B**: change the boot drive for the next restart;
  - **K**: show the other SD card's images, to use that card from the next
    restart (S to save, then R); K again goes back;
  - **S**: save these choices to `ZX386.CFG` (refused while the PC is using
    the disk);
  - **R**: restart the PC; **X**: go back to the Next;
  - **Esc**, **Enter** or NMI again: close the menu and carry on.

## Keyboard

The Next's own keyboard works as a PC keyboard (`rtl/zx386/zx386_membrane.sv`
scans it, `rtl/soc/zx386_keys.sv` turns it into PS/2 scan codes for the
keyboard controller, with key repeat). A PS/2 keyboard in the PS/2 socket
works too (see Mouse).

| Next key | PC key |
|---|---|
| letters, digits, SPACE, ENTER, `;` `"` `,` `.` | same |
| CAPS SHIFT | Shift |
| SYMBOL SHIFT + key | the key's red symbol: Z `:` X `#` C `?` V `/` B `*` N `,` M `.` A `~` S `\|` D `\` F `{` G `}` H `^` J `-` K `+` L `=` R `<` T `>` Y `[` U `]` O `;` P `"`, 1-0 `! @ # $ % & ' ( ) _` |
| TRUE VIDEO | Ctrl |
| INV VIDEO, GRAPH | Alt |
| BREAK | Esc |
| EDIT | Tab |
| DELETE | Backspace |
| CAPS LOCK | Caps Lock |
| cursor keys | arrows |
| EXTEND + 1-9, 0 | F1-F9, F10 |
| EXTEND + Q, W | F11, F12 |
| EXTEND + up / down / left / right | Page Up / Page Down / Home / End |
| EXTEND + DELETE | Del (so TRUE VIDEO + INV VIDEO + EXTEND + DELETE is Ctrl+Alt+Del) |
| EXTEND + EDIT | Insert |

## Mouse

A PS/2 mouse goes in the Next's PS/2 socket. The socket is wired to the PC's
mouse port (the 8042 keyboard controller's second channel) unless something
else is found there: at start-up the disk ROM resets whatever is plugged in
and prints `PS/2 port: mouse` or `PS/2 port: keyboard`. A keyboard is
switched over to the keyboard channel, so a PS/2 keyboard still works (then
there is no mouse). The setup disk loads the CuteMouse driver (`CTMOUSE`,
in `C:\DOS`) for DOS programs and games; Windows 3.x has its own PS/2 mouse
driver. With no mouse found at start-up, the BIOS mouse services report
"no mouse" at once, so CTMOUSE says it found no mouse instead of waiting.

## Sound

Sound comes out of the Next's audio jack and over HDMI (48 kHz), both at once
and mono on both sides. Three sources are mixed:

- PC speaker (PIT channel 2 and port 61h).
- Sound Blaster 2.0 digital sound: port 220h, IRQ 7, DMA channel 1. 8-bit
  playback by DMA (single-cycle, auto-initialise and high-speed modes),
  direct DAC output, speaker on/off, pause. ADPCM-compressed sound plays as silence (rare in games) and
  recording returns silence.
- AdLib / Sound Blaster FM music: an OPL2 (YM3812) at 388h-389h, also at
  228h-229h, from jotego's JTOPL (GPL 3, `rtl/jtopl`).

In games' setup programs pick "Sound Blaster" (or "Sound Blaster 2.0"),
port 220, IRQ 7, DMA 1. The setup disk's AUTOEXEC.BAT sets
`BLASTER=A220 I7 D1 T3`, which many games read.

## MechWarrior (1989)

In a mission the view flickers over the corners of the cockpit frame: the game
redraws the page that is still on the screen, on any PC this fast. `MWFIX.COM`
(`sw/mwfix`) makes it wait for the screen: run it once in the game's directory
(`MWFIX /U` undoes it).

## Memory (EMS, upper memory)

The setup disk's CONFIG.SYS has a start-up menu (option 1 after 5 s):

1. JEMMEX: XMS, EMS (page frame E000, about 2.5 MB) and upper memory at
   D000-DFFF, DOS in the HMA, SDDRIVE and CTMOUSE loaded high. About 619K is
   free for programs, enough for games such as TIE Fighter (560K + EMS).
2. JEMMEX without upper memory (if 1 misbehaves).
3. No memory manager (490K free, no EMS).

JEMMEX runs DOS in the CPU's virtual 8086 mode. C800-CFFF is kept out of
its reach: the disk ROM and its variables live there. With XMS the shell is
FreeCOM's XMS-swapping build (`C:\FREECOM\COMMAND.COM`, 3 KB resident).

## The SD card as a DOS drive (SDDRIVE)

`SDDRIVE.COM` (in `C:\DOS` on the setup disk, source `sw/sddrive`) makes the
SD card's own file system a DOS drive, by default the first free letter from
E:, so files can go between the card and the PC's disks without making a
new image on another computer: put files anywhere on the card from a Mac or
in NextZXOS, then in ZX386 `COPY E:\GAMES\DOOM\*.* D:\DOOM`, or the other
way round. It works like a network drive (a DOS redirector), so DIR, COPY,
XCOPY, MD, RD, DEL, REN and programs that open files all work on it.

- `SDDRIVE` loads it; `SDDRIVE F:` asks for another letter; `SDDRIVE /U`
  removes it. It needs DOS 4 or later (FreeDOS, MS-DOS 5 or 6) and about
  4 KB of memory, and the drive letter must be within `LASTDRIVE` (FreeDOS
  on the setup disk has `LASTDRIVE=Z`; for MS-DOS add `LASTDRIVE=Z` to
  CONFIG.SYS).
- Short (8.3) names only: a file the Mac or Windows gave a long name shows
  under its short name (DIR shows it, e.g. `MYGAME~1.ZIP`), and files made
  from DOS get short names.
- The disk images in `/machines/zx386` can be read (copied) but not changed
  or deleted through it, because the disk ROM may be using them as A:, C:
  or D:.

## Disks on the SD card

`sddisk.rom` (source `sw/sdrom/sdrom.asm`) runs during the BIOS start-up. It
finds the SD card the Next booted from, internal or external, and looks in
`/machines/zx386/` on the card's FAT32 or FAT16 partition for disk images
(`*.img`, or `*.ima` for floppy images). Up to three can be in use at once:

- **C:** and **D:** hard disks: raw hard disk images (partition table, then
  the partitions), as made by most PC emulators or by NEWDISK. The geometry
  comes from the image's own partition table.
- **A:** a floppy: a raw 360K, 720K, 1.2M, 1.44M or 2.88M image.

**Two cards:** the Next doesn't tell the core which card it booted from, so the
ROM looks for the card whose `/machines/zx386/sddisk.rom` is the one that is
running. If that doesn't settle it, a card with `TBBLUE.FW` in its root is
preferred, then the internal card. So if both cards can boot the Next and have
the same version of ZX386, the internal card is used whichever one you booted
from. The start-up line says which card is in use ("internal card ok" or
"external card ok").

To use the other card, press **K** in the disk menu. The menu then lists that
card's images and drive choices: at start-up (M) it changes over at once, in the
NMI menu it is for the next restart, so press S and then R. The other card needs
a `/machines/zx386` folder with at least one disk image in it (and `zx386.cfg`,
to save its drives); if it can't be used the menu says why and stays on the card
in use. **S** saves the card the menu is showing, as a line `CARD=INTERNAL` or
`CARD=EXTERNAL` in `zx386.cfg` on the card the ROM found by itself; switching
back and saving removes the line. Each card has its own images and its own
`zx386.cfg` for the drives, and NEWDISK and SDDRIVE use the same card as the
disks. If the saved card can't be used at a later start, the start-up line says
why and the card found automatically is used. `bios.rom`,
`vgabios.rom` and `sddisk.rom` always come from the card the Next booted from:
the Next loads them before the core starts.

Which image goes where is kept in `/machines/zx386/zx386.cfg`, for example:

    C=games.img
    D=
    A=dos622-1.img
    BOOT=A

Copy `boards/zxnext/zx386.cfg` there too: the menu saves into that file
(it stays 512 bytes, so the ROM can rewrite it in place) and can't make it.
Without it, `hdd.img` is C: and the PC boots from it. At start-up the
ROM prints the drives under the BIOS banner and waits a moment: press **M**
for the disk menu to pick images for A:, C: and D: and the boot drive (the
menu saves `zx386.cfg`). While running, **Ctrl+Alt+F11** (on the Next's keys:
TRUE VIDEO + INV VIDEO + EXTEND + Q) steps A: through the
floppy images, for games and installers that ask for disk 2.

Images need not be stored in one piece on the card: when it mounts an image
the ROM follows the file's cluster chain and keeps a table of its pieces (up
to 160 for a hard disk, 48 for a floppy), so a freshly copied file works.
One with more pieces than that is refused with a message; fix it in NextZXOS
with `.DEFRAG /machines/zx386/name.img`, which comes with NextZXOS. Images
made by NEWDISK are always in one piece, and making big disks with NEWDISK is
much quicker than copying or unzipping them.

### Getting started: setup.img

`setup.img` is a small (16 MB) FreeDOS hard disk with these tools in `C:\DOS`
(its AUTOEXEC.BAT loads SDDRIVE and CTMOUSE):

- `NEWDISK name size [/B]` makes a new disk image straight on the SD card, in
  one piece: a hard disk of 16 to 2047 MB, or a floppy (`360K` to `2880K`).
  It is partitioned and formatted (FAT16, or FAT12 for a floppy) but has no
  DOS; `/B` leaves it blank for a DOS installer to partition and format.
- `SYS D:` puts FreeDOS on drive D:.
- `SDDRIVE` (see above): the SD card is drive E:, to copy games and files in.
- `CTMOUSE`: the mouse driver.

1. Copy `setup.img` to `/machines/zx386/` on the card as `hdd.img` (or name
   it `setup.img` and pick it as C: in the menu).
2. Start ZX386. At `C:\>` run, for example, `NEWDISK GAMES 500`.
3. Restart, press M, set C: = SETUP.IMG, D: = GAMES.IMG, boot C:.
4. Run `SYS D:` and copy what you need onto D: (from the SD card's drive,
   E:, for files you put on the card).
5. Restart, press M, set C: = GAMES.IMG: it now boots on its own.

To install another DOS instead: `NEWDISK MYDOS 500 /B`, then in the menu set
C: = MYDOS.IMG, A: = the DOS's first install floppy image and boot A:. Use
Ctrl+Alt+F11 when it asks for the next floppy.

Images can also be made on a computer (`sw/hdd/mkhdd.py`), and mounted there
to copy games in; on a Mac: `hdiutil attach -imagekey
diskimage-class=CRawDiskImage games.img`.
