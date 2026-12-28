#!/bin/sh
# zx386_hdmi against an HDMI sink model: sh run.sh [frames]
set -e
cd "$(dirname "$0")"
verilator --cc --exe --build -O3 -Wno-fatal -Wno-lint -Wno-style --top-module zx386_hdmi \
    ../../rtl/zx386/zx386_tmds.sv ../../rtl/zx386/zx386_hdmi.sv tb.cpp -o vtb >/dev/null 2>&1
./obj_dir/vtb --frames "${1:-3}"
