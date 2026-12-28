#!/bin/sh
# Build and run the ZX386 system simulation (Verilator 5).
#   ./run.sh [cycles] [capture_cycle] [option_rom]
# 60 million cycles (1.2 s of machine time) takes about 2 minutes. With a capture
# cycle, one VGA frame after that point is written to frame.ppm. An option ROM
# (a 512-byte multiple with the 55 AA header) is loaded at C8000; m13.asm is a
# mode 13h test pattern: nasm -f bin m13.asm -o m13.rom, then fix the checksum
# byte (the last one) so all bytes add up to 0 mod 256.
# Add +vprobe to the vsys command line for display-path counters every 1M cycles,
# +nextload to start from the BIOS images where the Next firmware loads them
# (0 and 0x10000; zx386_boot copies them into place), +nextoffset for 0x40000/0x50000.
set -e
cd "$(dirname "$0")"
R=../../rtl
Z=$R/z386
cp $Z/ucode.hex $Z/pla_entry_rom.hex .
# ZX386 core options (see notes/cpu-trim-plan.md); override with ZX386_DEFINES=...
ZX386_DEFINES=${ZX386_DEFINES--DUSE_ENTRY_ROM}
# ZX386_FORCE480=1: always 640x480 frames, as the board top builds for HDMI
[ -n "$ZX386_FORCE480" ] && ZX386_DEFINES="$ZX386_DEFINES -GFORCE_480=$ZX386_FORCE480"
# ZX386_CACHE=0/1/2 and ZX386_IREG=1: the CPU cache options of zx386_system
ZX386_DEFINES="$ZX386_DEFINES -GCPU_CACHE=${ZX386_CACHE:-1} -GCPU_IREG=${ZX386_IREG:-0}"
cp ../../roms/bios.rom ../../roms/vgabios.rom .
verilator --binary --timing -O3 $ZX386_DEFINES -Wno-fatal -Wno-lint -Wno-style -Wno-WIDTH -Wno-UNOPTFLAT \
    --top-module tb_zx386 -I$Z \
    $Z/z386_pkg.sv $Z/z386.sv $Z/decoder.sv $Z/alu.sv $Z/biu.sv $Z/prefetch.sv $Z/prefetch_ls.sv \
    $Z/paging_unit.sv $Z/paging_tlb.sv $Z/paging_tlb_lr.sv $Z/paging_walker.sv $Z/l1_cache.sv $Z/l1_icache.sv \
    $Z/l1_icache_nc.sv $Z/l1_dcache_nc.sv $Z/l1_ifetch_nc.sv $Z/l1_icache_dm.sv $Z/l1_dcache_dm.sv $Z/dsp_mul.sv $Z/protection.sv $Z/segmentation_unit.sv $Z/ucode_rom.sv \
    $R/zx386/sram16_ctrl.sv $R/zx386/zx386_boot.sv ../sram16/sram_model.sv sd_model.sv ps2_dev_model.sv $R/jtopl/*.v $R/soc/*.v $R/soc/*.sv tb_zx386.sv -o vsys
CAP=""
[ -n "$2" ] && CAP="+capture=$2"
OPT=""
[ -n "$3" ] && OPT="+optrom=$3"
./obj_dir/vsys +cycles=${1:-60000000} $CAP $OPT $ZX386_SIMARGS
