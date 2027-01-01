# Simulation

Needs Verilator 5 (Linux or macOS).

## sram16/: SRAM controller on its own

    cd sim/sram16
    verilator --binary --timing -Wno-fatal -Wno-lint -Wno-style --top-module tb_sram16 \
        ../../rtl/zx386/sram16_ctrl.sv sram_model.sv tb_sram16.sv -o vtb
    ./obj_dir/vtb

30,000 random reads (single and 4-DWORD bursts) and byte-enabled writes against a
reference memory. The SRAM model rebuilds WE# from the ODDR inputs and flags bus
contention, WE# without the FPGA driving the data bus, and address or byte-lane
changes during a write pulse. Expected: `RESULT: ... 0 errors`.

## z386's own tests through the controller

`z386-tb_z386-sram.patch` adds a `ZX386_SRAM` mode to z386's `tests/tb_z386.sv`: memory
cycles go through `sram16_ctrl` to an SRAM model over the testbench's memory, and I/O
stays in the testbench. It also updates `tests/Makefile` for the ZX386 files
(`l1_dcache_nc`, `l1_ifetch_nc`, `paging_tlb_lr`, `prefetch_ls`) and adds a test386 target, and the
testbench waits on `dbg_dcache_stores_busy` instead of reaching into the data cache.
Use it with the z386 sources from `rtl/z386`. In a clone of z386 with the patch applied:

    cd tests
    make VERILATOR="verilator -DZX386_SRAM /path/to/ZX386/rtl/zx386/sram16_ctrl.sv" test-simple

Result on 18 Dec 2026: 26/26 with the stock caches and 26/26 with `USE_CACHE=0`.
(With Verilator 5.020 the Makefile needs `$(RTL_SRCS)` before the testbench file on
the verilator lines, so the package is declared first.)

## sys/: the whole PC

    sh sim/sys/run.sh [cycles] [capture_cycle] [option_rom]

Builds `zx386_system` (z386, SRAM controller and arbiter, VGA with its planes in
SRAM, PIC, PIT, keyboard controller, RTC) with Verilator, preloads the Bochs BIOS
at F0000 and the LGPL VGA BIOS at C0000 into the SRAM model, and runs. BIOS
debug output (ports 402/E9) and POST codes go to the log; at the end the text
screen is dumped from the VGA planes in SRAM. With a capture cycle, the next whole
frame of the 640x400/480 output is written to `frame.ppm`.

Results on 18 Dec 2026 (VGA planes in SRAM, new scanout):
- 40M cycles: the BIOS boots to "FATAL: No bootable device." and the captured
  frame shows the full BIOS screen (`notes/sram-vga-text.png`).
- With `m13.asm` as an option ROM: mode 13h, 320x200 shown as 640x400, pixel-exact
  (border and pixel doubling checked; `notes/sram-vga-mode13.png`).
- Slowest line render 1,377 clocks against a 1,600-clock budget (text mode, while
  the CPU draws), and no line was shown late.

## Video output checks

- `flip.asm` as an option ROM with `+redwatch=<cycle>`: page flipping as
  MechWarrior does it (start address, wait for retrace, draw on the page now
  hidden). No frame may show red. Needs `ZX386_FORCE480=1`. With the retrace bit
  running on its own 70 Hz timing, 5 of 10 frames did.
- `vgafix.asm` as an option ROM: long REP STOSD and REP MOVSD into planar memory,
  write mode 3's logical functions, the CRTC index at 3B4h, and a font in block 1
  (expect `W+3+I+F`, and a captured text frame whose character area is white).
- `ZX386_FORCE480=1 sh sys/run.sh ...` builds the system sim with the board's
  video setting (every frame 640x480; 400-line modes centred with 40 black
  lines above and below). Without it the sim shows 400-line modes at 70 Hz.
- `sh tmds/run.sh` checks the HDMI (DVI) TMDS encoder: it decodes 200,000
  random symbols and tracks the DC balance (expect 0 errors).
- `sh hdmi/run.sh [frames]` checks the HDMI output with sound (`zx386_hdmi.sv`)
  against a model of an HDMI display: every pixel, sync, guard band, packet,
  checksum and audio sample is decoded and compared (expect `RESULT: PASS`).

## SD card hard disk

The system sim has a model SD card on CS1 (`sys/sd_model.sv`, SDHC, SPI
mode), loaded from `sd.img` (or `+sdimg=<file>`). `python3 sys/mksd.py sd.img`
builds a 64 MB FAT32 card holding `/MACHINES/ZX386/HDD.IMG`, a 4 MB test disk
whose boot code (`sw/sdrom/hddtest.asm`) checks INT 13h: geometry, CHS
read, extended read, write and read back, and 48h. `--frag` makes the image
fragmented (the ROM must refuse it).

    cd sys && python3 mksd.py sd.img && sh run.sh 19000000 "" ../../roms/sddisk.rom

ends with `HDDTEST: ALL OK` (about 15.9M cycles). With `+nextload` in the
vsys command line the ROM goes through the loader (page 6) instead.

Two cards: `+sdimg0=<file>` puts a card in the external slot (CS0), and
`+sdimg=none` empties the internal one. `sys/sdcards.sh` checks which card the
disk ROM picks for 14 pairs of cards (about 3 minutes), and `sys/sdswitch.sh`
the menus' K key (about 10 minutes). `+script=<keys>` types keys, `+sdtrace`
shows the blocks written.

Disk ROM v2 checks: `python3 mksd.py sd.img --floppy` adds FD.IMG (boot
sector `sw/sdrom/fdtest.asm`) and a ZX386.CFG that boots from A:; the run
ends with "FDTEST: ALL OK" at about 88M cycles (the ROM waits 1.5 s for the
M key first). `--hdd=setup.img` with a setup disk whose AUTOEXEC.BAT runs
NEWDISK checks NEWDISK against the ROM (about 480M cycles to the prompt).

Next keyboard: `nasm -f bin keytest.asm -o keytest.bin`, `python3
../../sw/sdrom/mkrom.py keytest.bin keytest.rom`, then
`ZX386_SIMARGS=+keytest sh run.sh 75000000 "" keytest.rom`. The testbench
presses a fixed list of Next key chords (tb_zx386.sv `chord`) and the ROM
prints each INT 16h code: 1E61 3062 0231 2822 1E41 3B00 1C0D 0E08 4800 273A
2E03, then 2C7A three times (key repeat) and 1071.

NMI menu: `+nmiat=<cycle>` presses the NMI button at that cycle, and
`+keymenu` (with `+keyat=<cycle>`) then presses Down, A, C, S and BREAK in
turn. For example, with a card from `mksd.py --floppy`:
`ZX386_SIMARGS="+keymenu +keyat=100000000 +nmiat=93000000 +sdimg=card.img"
sh run.sh 116000000 108600000 ../../roms/sddisk.rom` captures a frame with
the menu open; the menu text is also printed to the log.

Restarts: `+resetat=<cycle>` presses RESET (the ROMs stay in memory, as on the
board), the 8042 reset command (FEh) resets the system too, and `+keyrestart`
(with `+nmiat` and `+keyat`) presses R in the NMI menu. The disk ROM must
still be found and run after each one.

## PS/2 mouse

`sys/ps2_dev_model.sv` puts a PS/2 device on the board's PS/2 port: `+ps2mouse`
(a mouse that answers the usual commands and, once enabled, sends a packet
every 2M cycles) or `+ps2kbd` (a keyboard). `+kbctrace` logs the 8042 port
writes. `+optrom2=<file>` loads a second option ROM at D0000.
`mousereset.asm` there (with the disk ROM and `+ps2mouse +ps2rate=500000`)
restarts the PC while the mouse is sending and checks it works afterwards:
expect `PS/2 port: mouse` twice and then `K`.

- Detection (disk ROM): `run.sh` with `ZX386_SIMARGS="+ps2mouse"` and the
  disk ROM prints `PS/2 port: mouse` at about 9.5M cycles; with `+ps2kbd`,
  `PS/2 port: keyboard` (and port 314h bit 0 set) at about 14M.
- BIOS mouse services: `nasm -f bin mousetest.asm -o mt.bin && python3
  ../../sw/sdrom/mkrom.py mt.bin mousetest.rom`, then `./obj_dir/vsys
  +cycles=16000000 +optrom=mousetest.rom +ps2mouse` ends with
  `MOUSETEST: OK` after four packets through INT 15h C2xx (what CTMOUSE
  uses).

## Sound Blaster and OPL2

`sys/sbtest.asm` is an option ROM that drives the sound hardware the way a
game does: DSP reset (AAh) and version (2.01), a 16-byte single-cycle DMA
block, then 8-byte auto-initialise blocks with IRQ 7 (four IRQs, DAh stops
it), then AdLib detection with OPL timer 1 and a test note on FM channel 0.
`nasm -f bin sbtest.asm -o sbt.bin && python3 ../../sw/sdrom/mkrom.py sbt.bin
sbtest.rom`, then `./obj_dir/vsys +cycles=18000000 +optrom=sbtest.rom
+sbtrace` ends with `SBTEST: note playing`. `+sbtrace` logs every byte the
DSP takes by DMA (`SB play`) and the FM output's range every 1M cycles.

## CPU caches

`sh cache/run.sh` runs random reads, writes and fetches through `l1_icache_dm` and
`l1_dcache_dm` against a reference memory (few sets, so many conflicts; VGA window,
BIOS write protection, A20 changes, stores next to the line being fetched), with
and without the output register. Expected: `0 errors` twice.

The system sim has the caches on, as the board build does. `ZX386_CACHE=0` turns
them off, `2` keeps only the code cache, `ZX386_IREG=1` adds the register.

`+bios=<file>` replaces the BIOS with a 64 KB test image, for example:

    nasm -f bin bench/bench.asm -o bench.rom   # (from sim/sys/bench) speed tests, then Dhrystone
    nasm -f bin bench/smc.asm -o smc.rom       # self-modifying code, A20, ROM writes: ends FD (pass) or FC

`bench.asm` prints clocks, instructions, reads, writes and fetches per test
(numbers in `notes/cpu-speed-and-cache-plan.md`). `dhry.bin` is Dhrystone 2.1 from the
sources beside it (gcc -m32 -march=i386 -O2, 150 runs).
