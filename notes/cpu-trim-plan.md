# Trimming z386 to fit the XC7A35T (plan, 18 Dec 2026)

## Where we are

First full-system synthesis (Vivado 2026.1, 18 Dec): **20,054 LUTs of 20,800 (96%)**.
The CPU is 16,374 of them; the rest of the PC (VGA, SRAM, PIC, PIT, keyboard, RTC,
I/O bus) is about 3,700. Still to add: SD-card disk, BIOS boot loader, sound (PC
speaker now, maybe a simple Sound Blaster later), and room for routing at 50 MHz.

**Goal: take about 4,000 LUTs out of the CPU**, bringing the whole PC to roughly
16,000 (77%) before the disk and sound go in.

## Status (18 Dec 2026, evening)

Full-system Vivado builds (place and route, 50 MHz):

| Build | LUTs | Flip-flops | Worst internal slack | Notes |
|---|---:|---:|---:|---|
| 19:15, before trimming | 19,536 (93.9%) | 9,390 | | SRAM pins failed timing (no MMCM yet) |
| 19:40, step 1 + MMCM | 19,036 (91.5%) | 9,369 | 1.13 ns | all timing met |
| 19:55, steps 1-3 | **17,437 (83.8%)** | 7,181 | 3.06 ns | all timing met; CPU 13,845 LUTs |

| Step | State | Option | Result |
|---|---|---|---|
| 1 | Done | `USE_ENTRY_ROM` (define) | **-500 LUTs**, +1.5 block RAM tiles. Tests identical, cycle for cycle. |
| 2 | Done | `NC_SLIM` (z386 parameter, default 1; `-DZ386_NC_SLIM=0` for the old stubs) | New `l1_dcache_nc.sv` (94 LUTs, was 853) and `l1_ifetch_nc.sv` (16 LUTs, was 938). **5% faster**: test386 reaches POST EE at cycle 15,053,286 instead of 15,878,591, and the mode 13h test finishes at 15,103,636 instead of 15,891,117 (reads return a cycle sooner, fetches start a cycle sooner). Also fixes an ordering gap: an I/O cycle now waits for a posted memory write (stock z386 lets I/O overtake its store queue). |
| 3 | Done | `TLB_LUTRAM` (z386 parameter, default 1) | New `paging_tlb_lr.sv`; paging unit 1,948 LUTs (was 2,434) and ~1,400 fewer flip-flops. Matches `paging_tlb` output for output over 4 million random cycles (`~/work/tlbeq` in the build container, hit rates 7% and 66%). Tests identical to step 2, cycle for cycle. |
| 4 | Done in simulation, in the next build | `PF_LINE_SLOTS` (z386 parameter, default 1) | `prefetch_ls.sv`: fetched lines land whole in line-aligned queue slots instead of being packed at the write pointer. Every pointer is the old one plus the branch target's word offset, so it behaves identically: tests and the system simulation match step 3 cycle for cycle. Yosys estimate 641 LUTs against 2,571 for the old queue (Vivado had it at 2,195). |

Checks for steps 2-4: test-simple 26/26, test-protected 63/94 with the same 31
failures as stock, test386 the same POST sequence and instruction count, the ZX386
system simulation's mode 13h frame identical.

## Where the CPU's LUTs are

From Vivado's hierarchy report for the system build:

| Block | LUTs | Notes |
|---|---:|---|
| Top-level datapath and microcode sequencer | ~6,100 | Vivado files most of it under `microcode_rom`; no single obvious target |
| Prefetch queue | 2,651 | 32-byte queue; very large for what it does |
| Paging (TLB, page walker, control) | 2,543 | the TLB is about 1,200 of it (CPU-only build): entries in flip-flops, two lookup ports |
| Segmentation unit | 1,531 | 11 descriptor caches in flip-flops |
| Instruction fetch stub (`l1_icache_nc`) | 980 | mostly the store-patch queue for self-modifying code |
| Decoder | 867 | includes the opcode-to-microcode entry table as logic |
| Data cache in uncached mode (`l1_cache`) | 853 | 3-entry store queue with forwarding and merging |
| Protection, ALU, multiplier | 842 | leave alone |

## The plan, in order

| Step | Change | Saving (est.) | Risk |
|---|---|---:|---|
| 1 | **Entry table into block RAM.** z386 already has this as an option (`USE_ENTRY_ROM`): the opcode-to-microcode-entry table moves from logic into 2 block RAMs. Upstream proved the table equal to the logic, and the simulation compares them on every instruction. | 400-700 | Low |
| 2 | **Slim the two cache stubs.** Replace the uncached data cache with a pass-through that holds one posted write (no 3-entry store queue, forwarding or merging). Drop the instruction fetcher's store-patch queue; instead, an instruction fetch waits until any posted write has reached memory, which keeps self-modifying code correct. | 1,300-1,600 | Medium |
| 3 | **TLB entries into LUT RAM.** Same 32-entry, 4-way design as a real 386, but the entries live in distributed RAM instead of 1,400 flip-flops and their multiplexers. Valid bits stay in flip-flops so a CR3 write still flushes everything at once. | 700-900 | Medium (the TLB lookup is today's slowest path) |
| 4 | **Rewrite the prefetch queue.** Line-aligned slots (a 16-byte fill lands in fixed places, and the branch-target offset is handled by the read pointer), and a simpler 4-byte head window. | 1,500-1,900 | Higher (core of instruction fetch) |

Total: about 3,900-5,100 LUTs. Steps 1-3 alone should give 2,400-3,200.

Each step is a new file or an option, like `USE_CACHE`, so z386's original modules stay
untouched and every step can be switched back.

## How each step is checked

Before starting, record baselines with the current core:
- z386's own tests: simple instructions (26/26), protected mode (63/94, the same 31
  fail in stock z386), and test386 (a full 386 test ROM).
- Dhrystone in simulation, for speed. Steps 2 and 4 could cost a little performance,
  so it gets measured rather than guessed.
- The ZX386 system simulation: BIOS boot, text screen and the mode 13h test pattern.

After each step: the same tests must give the same results. Then one Vivado run
(CPU-only or full build) to confirm the saving. Steps 1-3 can share one run.

## Not planned (for now)

- **Segment descriptor caches into LUT RAM** (maybe 500-800 LUTs). Worth it only if
  steps 1-4 fall short, because many parts of the core read those caches directly.
- **The top-level datapath** (~6,000). It needs a finer breakdown before any change.
- **Dropping paging** (about 2,500 LUTs and 2,000 flip-flops). It would break EMM386
  (EMS memory for games that need it), Windows and DOS extenders that page. Last resort.
- Outside the CPU, if needed later: PS/2 mouse support (~150), a simpler RTC (~200).
