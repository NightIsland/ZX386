#!/bin/sh
# zx386_tmds encoder check (decode + DC balance).
set -e
cd "$(dirname "$0")"
verilator --binary -Wno-fatal -Wno-lint -Wno-UNOPTFLAT --top-module tb_tmds ../../rtl/zx386/zx386_tmds.sv tb_tmds.sv >/dev/null
./obj_dir/Vtb_tmds
