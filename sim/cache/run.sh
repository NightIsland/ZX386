#!/bin/sh
# Random test of the direct-mapped caches, with and without the output register.
set -e
cd "$(dirname "$0")"
for r in 0 1; do
    verilator --binary --timing -O3 -Wno-fatal -Wno-lint -Wno-style -Wno-TIMESCALEMOD --Mdir obj_dir$r -GIREG=$r --top-module tb_cache \
        ../../rtl/z386/l1_dcache_dm.sv ../../rtl/z386/l1_icache_dm.sv tb_cache.sv -o vtb >/dev/null 2>&1
    ./obj_dir$r/vtb | grep -v "^- "
done
