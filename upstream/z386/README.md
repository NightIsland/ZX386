# Changes for the original z386 (github.com/nand2mario/z386)

Two commits on top of z386 `fea015c` (its current HEAD on 18 Dec 2026), on a branch
called `zx386-generic`. Neither changes how the CPU behaves; both make it smaller.

1. **prefetch: store fetched lines in line-aligned queue slots.** Always on. Identical
   behaviour, cycle for cycle; on Artix-7 the prefetch queue goes from 2,195 to 653 LUTs.
2. **paging: optional TLB with entries in LUT RAM (`TLB_LUTRAM`).** Off by default.
   Identical behaviour; on Artix-7 the paging unit goes from 2,434 to 1,948 LUTs and
   ~1,400 fewer flip-flops. Includes a lockstep test (`make test-tlb-equiv`) and a
   tests/Makefile fix for Verilator 5.020.

Both pass z386's tests with its stock caches: test-simple 26/26, test-protected 63/94
(the same 31 failures as unchanged z386), test386 with the same POST sequence and the
same cycle count.

Not included (specific to ZX386's fast SRAM): the cache-free stubs and the SRAM
controller. Also worth reporting upstream as an issue rather than a commit: z386 lets
an I/O cycle go out while l1_cache's store queue still holds memory writes, so a VGA
register write (OUT) can overtake earlier VGA memory writes. ZX386's stubs avoid it;
it hasn't been seen to cause a problem in stock z386.

## Using them

Either the patch files:

    git clone https://github.com/nand2mario/z386 && cd z386
    git am /path/to/0001-*.patch /path/to/0002-*.patch

or the bundle (keeps the commits exactly):

    git fetch /path/to/z386-zx386-generic.bundle zx386-generic:zx386-generic

Then push the branch to your fork on GitHub and open a pull request.
