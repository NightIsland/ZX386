# z386 on the XC7A35T: first Yosys estimate (18 Dec 2026)

Yosys 0.72 (`synth_xilinx -family xc7 -flatten`, FSM pass skipped because it crashes on
this design), z386 @ fea015c9 converted with sv2v. Yosys LUT counts for Xilinx are
usually well above Vivado's, so treat these as an upper bound and use Vivado's figures.

| Config | LUTs | Flip-flops | RAMB36 | RAMB18 | DSP48 |
|---|---:|---:|---:|---:|---:|
| Stock (16 KB I + 16 KB D cache) | 54,199 | 10,305 | 15 | 12 | 11 |
| `USE_CACHE=0` | 45,332 | 8,162 | 3 | 0 | 11 |
| XC7A35T capacity | 20,800 | 41,600 | 50 | (100) | 90 |

Removing the caches saves about 8,900 LUTs (16%), 2,100 flip-flops and 24 of the 27
block RAMs. The 3 RAMB36 left are the microcode ROM.

## Where the LUTs go (USE_CACHE=0, unflattened run)

| Module | LUTs | FFs |
|---|---:|---:|
| segmentation_unit | 22,666 | 829 |
| z386 (top: registers, microcode sequencer, bus glue) | 10,025 | 1,933 |
| paging_tlb | 7,585 | 2,808 |
| prefetch | 2,689 | 369 |
| decoder | 1,758 | 450 |
| paging_unit | 1,087 | 480 |
| everything else | ~1,100 | ~270 |

(The unflattened run cannot prune the disabled caches, so they are left out here.)

## Reading it

- Even if Vivado comes in at half the Yosys figure, the core alone is about 22-23K LUTs,
  just over the whole chip. For comparison, z386 needs 15,545 ALMs on Cyclone V with 8 KB
  caches, which is roughly 25-30K Xilinx LUTs. So the core probably does not fit as-is.
- The segmentation unit is the surprise. Half the LUTs in a block that holds 11 segment
  descriptors looks like Yosys building it badly; Vivado's hierarchical report
  (`build/nocache/utilization_hier.rpt`) will show whether it's real.
- The 32-entry TLB (paging_tlb) is the next big block, with 2.8K flip-flops in logic.
  Moving its storage into block RAM or LUT RAM, or shrinking it, is a likely saving.
