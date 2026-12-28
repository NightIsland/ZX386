# ZX386

80386DX PC core with 2MB EMS and FreeDOS, for the ZX Spectrum Next KS3

An 80386DX-class PC on the ZX Spectrum Next's FPGA (Xilinx XC7A35T, Issue 5a board
with 4 MB of 10 ns asynchronous SRAM, 2M x 16), aimed at DOS games such as
X-Wing, TIE Fighter and Doom.

## What's here

- `rtl/z386/`: the z386 CPU core by nand2mario, from
  https://github.com/nand2mario/z386 at commit `fea015c9ae35b66773ce793bc62c02532f9a9c7a`,
  with one ZX386 change (`rtl/zx386-use_cache.patch`).
- `vivado/z386_ooc.tcl`: out-of-context synthesis of the core for the XC7A35T, to get
  the real LUT count and clock speed.
- `rtl/zx386/`: ZX386's own board logic: the SRAM controller (`sram16_ctrl.sv`,
  `sram16_pins.sv`) and the board top level (`zx386_top.sv`).
- `rtl/soc/`: the PC around the CPU (`zx386_system.sv`), with peripherals from
  z486_MiSTer (ao486 lineage): PIC, PIT, 8042 keyboard controller, RTC, VGA. The VGA
  keeps its 256 KB of planes in the top of SRAM (`zx386_memarb.sv` shares the SRAM)
  and `zx386_scanout.sv` turns its on-demand line renderer into 640x400 or 640x480
  output. Design notes in `notes/vga-in-sram.md`.
- `vivado/zx386_build.tcl`: the full build for the board.
- `sim/`: Verilator simulations (see `sim/README.md`).

## The ZX386 change to z386

A new top-level parameter, `USE_CACHE` (default 1, z386's normal build). With
`USE_CACHE=0`:

- the data cache runs in its built-in uncached mode, so each access goes straight to
  memory and synthesis removes its tag and data RAMs;
- the instruction cache is replaced by `l1_icache_nc.sv`, which fetches the whole 16-byte
  line in a 4-DWORD burst for every request and stores nothing. (z386's own uncached
  instruction path returns one DWORD repeated, which the prefetcher can't use for code.)

That suits fast asynchronous SRAM, where an access takes one clock at about 50 MHz. The
memory port is unchanged for now: a 32-bit request/ready interface that a small SRAM
controller will split into two 16-bit accesses.

z386's own simple-instruction and protected-mode tests give the same results with
`USE_CACHE=0` as with the stock build (26/26 and 63/94; the 31 protected-mode failures
happen in the stock build too).

## Files that are not in this repository

Five files are left out, because their licences don't allow (or don't say they allow)
publishing them here. Neither the Vivado build nor the system simulation runs without
the first four. To build ZX386, put your own copies or replacements at these paths
(`.gitignore` already covers them).

| File | What it does | Where ours came from |
|---|---|---|
| `rtl/z386/ucode.hex` | The CPU's microcode: Intel's original 386 microcode, recovered from the chip. Loaded by `rtl/z386/ucode_rom.sv` | [z386](https://github.com/nand2mario/z386) at `fea015c`, `ucode.hex`, unchanged. Excluded from z386's Apache licence |
| `rtl/soc/main_memory.sv` | Splits CPU memory accesses between RAM and the VGA window | [z486_MiSTer](https://github.com/nand2mario/z486_MiSTer) at `84d4563`, `src/memory/main_memory.sv`, plus `rtl/zx386-main_memory.patch` |
| `rtl/soc/iobus_adapter.sv` | Turns the CPU's 1 to 4 byte I/O cycles into single-byte ones for the peripherals | z486_MiSTer at `84d4563`, `src/iobus_adapter.sv`, unchanged |
| `rtl/soc/pic_inta_bridge.sv` | Passes interrupts from the PIC to the CPU and answers its interrupt acknowledge cycles | z486_MiSTer at `84d4563`, `src/pic_inta_bridge.sv`, unchanged |
| `rtl/z386/ucode_base.hex` | A second version of the microcode that comes with z386. ZX386 doesn't use it | z386 at `fea015c`, `ucode_base.hex`, unchanged |

z486_MiSTer has no licence at the moment. Its author, nand2mario, has been asked about
these three files, and they will be added here if that is allowed.

If you write your own replacements:

- `ucode.hex` is 2,560 lines, each one 37-bit microcode word in hex. The rest of the CPU
  is built around Intel's word layout and entry points (`rtl/z386/ucode_rom.sv`,
  `rtl/z386/pla_entry.svh`), so different microcode has to keep to those.
- For the three `.sv` files, `rtl/soc/zx386_system.sv` shows every port that ZX386
  connects and the parameters it sets. Later versions of the z486_MiSTer files have
  changed and haven't been tried here.

The patch for `main_memory.sv` adds the `RAM_TOP` and `EXT_VGA` parameters, because
ZX386 keeps the VGA's memory in the SRAM. To apply it to the original file, from the top
folder:

    patch rtl/soc/main_memory.sv rtl/zx386-main_memory.patch

Built bitstreams contain the microcode, so they are not here either. The setup disk
image is not included, but `sw/hdd/mkhdd.py` makes it (see `sw/hdd/README.md`).

## Licences

ZX386's own files are under the GNU GPL v3 (see `LICENSE`). Parts from other projects
keep their own licences:

- z386's `*.sv`, `*.svh`, `*.py` and `*.md` files are Apache-2.0 (see `rtl/z386/LICENSE`).
- `rtl/jtopl/` is jotego's jtopl, GPL v3 (see `rtl/jtopl/LICENSE`).
- The ao486 peripherals in `rtl/soc/` (PIC, PIT, PS/2, RTC, VGA) carry their BSD
  licence in each file.
- `roms/bios.rom` and `roms/vgabios.rom` are LGPL (see `roms/README.md`).
- `sw/hdd/freedos/` holds FreeDOS programs, CuteMouse and JemmEx, with their licences
  in `COPYING` and `JEMM-LICENSE.txt`.

## Running the Vivado test

In the Vivado GUI's Tcl Console, with no project open:

    cd Z:/Desktop/Projects/ZX386
    source vivado/z386_ooc.tcl

With no arguments it builds `nocache` at 50 MHz. For other settings, set `argv` first,
for example `set argv {stock 50}`, or `set argv {nocache 50 xc7a35tcsg324-2 1}` to also
place and route, which gives a realistic maximum clock speed. Reports land in `build/<config>/`:
`utilization_synth.rpt` for LUTs, flip-flops, block RAM and DSPs, and
`timing_synth.rpt` (or `timing_impl.rpt`) for slack at the target clock.

The XC7A35T has 20,800 LUTs, 41,600 flip-flops, 50 block RAMs (36 Kb) and 90 DSPs.
The rest of the PC (VGA, Sound Blaster, SRAM controller, keyboard, SD card) needs room
too, so the CPU should come in well under the total.

## Running the full build

Same way, in the Tcl Console:

    cd Z:/Desktop/Projects/ZX386
    source vivado/zx386_build.tcl

It synthesises `zx386_top` for xc7a35tcsg324-2 with the pins in
`constraints/zx386_issue5.xdc`, then places and routes. Reports land in `build/system/`:
`utilization_impl.rpt` (totals), `utilization_impl_hier.rpt` (per block) and
`timing_impl.rpt`. `set argv {1}` first also writes `build/system/zx386.bit` and `core3.bit` (the Next copy).
To run it on the Next, see `boards/zxnext/README.md`.
