# Moving VGA memory into SRAM (design notes, 18 Dec 2026)

## Why

`vga.v` (z486_MiSTer / ao486) keeps its four 64 KB planes in block RAM: 256 KB.
The XC7A35T has 50 RAMB36 = 225 KB in total, and z386 already uses 5. The planes
have to live in the SRAM.

## Layout

- VGA memory = 64K x 32 bits (one 32-bit word = the same address in all four
  planes) at the top 256 KB of SRAM: byte 0x3C0000-0x3FFFFF.
- RAM_TOP drops to 0x3C0000, so extended memory is 2,816 KB (CMOS 17h/18h = 0x0B00).
- A CPU write through the VGA logic becomes one 32-bit SRAM write with the plane
  write mask as byte enables. A CPU read loads all four latches from one 32-bit read.

## Display path: render each scanline on demand

`vga.v` already has an ONDEMAND_SCANOUT mode: a scanline is rendered on request
(`scanline_req_valid`, `scanline_y`, `scanline_frame_start`), with the renderer
clocked by `render_ce = scanline_busy`, and pixels come out on `vga_ce && vga_blank_n`.
`scanline_width/height` give the logical mode size (doublescan removed; with
`vga_lores=1`, mode 13h is 320 wide).

Plan:
1. `render_ce = scanline_busy && !video_stall`. A plane read (`video_enable`) issues an
   SRAM read and stalls the renderer until the word returns, so the renderer sees the
   same one-clock BRAM latency, just stretched.
2. Rendered pixels (12-bit RGB, the board has a 4-bit DAC) go into one of two line
   buffers (2 x 1024 x 12 bits, about 2 RAMB18).
3. A fixed-timing scanout at 25 MHz (every other 50 MHz clock):
   - 400-line modes (text, mode 13h): 800 x 449 total, about 70 Hz.
   - 480-line modes: 800 x 525 total, about 60 Hz.
   Each output line requests the next logical line ahead of time; rows are repeated
   when `scanline_height` is half the output height, and pixels doubled when
   `scanline_width` is 320.
4. Text mode is forced to 8-dot characters, so every mode is at most 640 pixels wide.
5. Text font reads (plane 2, `memory_txt_address`) are the second read per character.
   If the line budget is too tight, shadow the font (plane 2, map 0, 8 KB) in block RAM.

Budget per output line: 1,600 clocks. Renderer: about 800 dot steps plus about
5 clocks per memory load (80 loads per line in graphics modes, 160 in text without
a font shadow).

## Host path

`main_memory.sv` talks to `vga.v` a byte at a time with a fixed one-clock read
latency (`VGA_READ` state). The plane RAM host port needs a wait signal, so
`main_memory`'s VGA_READ/VGA_WRITE states must wait for the SRAM arbiter.
A small plane-word cache (the last 32-bit word read) would make the byte-by-byte
reads of one dword cost one SRAM read instead of four.

## Arbitration

One SRAM port, three users: CPU (via main_memory), VGA host (CPU writes to A0000),
VGA video reads. Video reads get priority; the renderer can wait, but its line must
finish within the 1,600-clock budget.

## Status (18 Dec 2026, evening)

Built and working in simulation:
- `vga.v` with `EXT_PLANES=1`: host writes become one 32-bit SRAM write with the plane
  mask as byte enables; host reads load all four latches from one 32-bit read. Video
  reads go through two one-word caches (graphics word, font word) and stall the
  renderer on a miss. Font map 0 is shadowed in 8 KB of block RAM, so text needs one
  SRAM read per character.
- `FORCE_8DOT=1`: text is always 8 dots wide, so every mode fits 640 pixels.
- `main_memory.sv` with `EXT_VGA=1` waits for the VGA's SRAM accesses.
- `zx386_memarb.sv`: renderer > VGA host > CPU on the one SRAM port.
- `zx386_scanout.sv`: two line buffers (one RAMB36) and fixed 640x400 (70 Hz) or
  640x480 (60 Hz) timing at 25 MHz, row and pixel doubling for 200/240-line and
  320-wide modes.
- Fixes needed in `vga.v`'s on-demand mode: the request handshake ignored the
  synchronised reset (the first request was lost); vertical blanking flags could stay
  set forever because on-demand rows never reach the blanking end line (now cleared
  per request); a row timeout so an unprogrammed CRTC can't stall requests.

Measured: slowest text-mode line 1,377 clocks of the 1,600 budget, with the CPU busy.
Not measured yet: 640x480 16-colour modes under heavy CPU writes (one SRAM read per
8 pixels, so lighter than text).
