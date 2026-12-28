# CPU speed and cache plan (21 Dec 2026)

Everything here was measured in simulation of the whole PC at 50 MHz, with the
VGA drawing mode 13h.

**Status, 22 Dec:** the caches are in `rtl/` and on by default (version 0.03.00), waiting for
the first Vivado build. `vivado/zx386_build.tcl` argument 3 turns them off, argument 4 adds
the timing register.

## How fast is it now?

Equivalent clock = the speed a real chip would need to run the same loop in the
same time, worked out by hand from Intel's published clock counts (zero wait
states, so real PCs were somewhat slower than this).

| Test | Today, clocks | With cache, clocks | Speed-up | Today = 386DX at | With cache = 386DX at | With cache = 486 at |
|---|---:|---:|---:|---:|---:|---:|
| Register arithmetic (10 instr.) | 43 | 25 | 1.7x | 31 MHz | 54 MHz | 24 MHz |
| 8 memory reads + loop | 128 | 34 | 3.7x | 17 | 63 | 18 |
| 8 memory writes + loop | 107 | 31 | 3.4x | 13 | 43 | 19 |
| 8 calls and returns | 614 | 154 | 4.0x | 14 | 55 | 22 |
| Shaded span, per pixel | 69 | 27 | 2.6x | 20 | 50 | 19 |
| 3D rotation, per point | 432 | 239 | 1.8x | 41 | 74 | 52 |
| 4 multiplies | 77 | 65 | 1.2x | 67 | 79 | 83 |
| REP MOVSD, per DWORD | 12.2 | 8.9 | 1.4x | 16 | 22 | 17 |
| REP STOSD, per DWORD | 9.7 | 5.6 | 1.7x | 26 | 45 | 36 |
| Copy to VGA memory, per DWORD | 26.8 | 9.0 | 3.0x | | | |

Dhrystone 2.1: **4.0 MIPS today, 13.4 with the cache (3.4x)**, 8.9 with only an
instruction cache. Makers' claims for real machines: 386/20 3, 386/25 5, 486/25 15,
486/33 20 (R. Longbottom, "Computer Speed Claims 1980 to 1996"; compilers differ, so
treat this as a rough comparison).

Cause: with no cache, code and data share one 16-bit SRAM. Each 16-byte code line
costs about 11 clocks, every read costs several more, and they wait for each other.

## The prototype cache

16 KB for code + 16 KB for data, direct-mapped, 16-byte lines, write-through, with a
4-entry write queue. On these tests it is as fast as z386's own 16 KB + 16 KB 4-way
caches. Files: `rtl/z386/l1_icache_dm.sv`, `rtl/z386/l1_dcache_dm.sv`.

| Size (code + data) | Dhrystone clocks | 20 KB code loop, clocks | Block RAM tiles (of 50) |
|---|---:|---:|---:|
| None (today) | 1,074,800 | 141,343 | 13 |
| 8 + 8 KB | 319,098 | 123,298 | about 18 |
| **16 + 16 KB** | 319,114 | 80,585 | about 22 |
| 32 + 32 KB | 314,449 | 72,990 | about 30 |

Logic: today's build uses 18,568 of 20,800 LUTs (89.3%). Yosys puts the cache at
about 800 more LUTs, and Yosys has run far above Vivado on this CPU, so expect a few
hundred: roughly 91%. The 18 Dec build with 93.9% did place and route.

Checks: test386 up to POST EE runs the same instruction count (1,082,446) in 8.57M
clocks instead of 15.05M; z386's tests are 26/26 and 63/94 with the same 31 failures as
today; new tests for self-modifying code, the A20 gate and BIOS write protection pass. FreeDOS
boots to the C: prompt with JEMMEX (EMS and upper memory, so paging and V86 mode) loaded.

## What only Vivado can tell

Timing. The worst path inside the CPU has 2.9 ns to spare today. Cached data comes out
of block RAM about 2 ns later than from a register, plus the tag compare. If the code
side fails, `DM_IREG=1` adds a register there and costs about 6% on Dhrystone.

## Plan

1. Done: add the caches to `rtl/` as an option (`DM_CACHE`, off = the 0.02.00 CPU). A random
   test against a reference memory (`sim/cache`) was added; reading the code for it turned up
   two rare timing cases (a store in the last cycles of a code line fill, and an A20 change
   during one), now fixed.
2. Vivado build for size and timing. Use the `DM_IREG` register if needed.
3. Test on the Next with TIE Fighter (version 0.03.00).
4. If there is room and it helps, go to 32 + 32 KB, then look at REP MOVS and VGA writes.
