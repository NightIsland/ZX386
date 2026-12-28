# Full ZX386 build for the Spectrum Next Issue 5 (XC7A35T): synthesis, place
# and route, reports, and optionally a bitstream.
#
# In the Vivado GUI's Tcl Console, with no project open:
#   cd Z:/Desktop/Projects/ZX386
#   source vivado/zx386_build.tcl
# To pass arguments, set argv first:
#   set argv {1}; source vivado/zx386_build.tcl      ;# also write the bitstream
# (Tools > Run Tcl Script... works too, with the default arguments.)
#
# Arguments (all optional):
#   1  bitstream  1 to write build/system/zx386.bit and core3.bit, default 0
#                 (the core version comes from vivado/zx386_version.tcl)
#   2  part       default xc7a35tcsg324-2
#   3  cache      CPU caches: 1 = 16 KB code + 16 KB data (default), 2 = code
#                 only, 0 = none (as up to version 0.02.00)
#   4  ireg       1 adds a register after the code cache if timing fails
#                 (about 6% slower), default 0. For example:
#                 set argv {1 xc7a35tcsg324-2 1 1}; source vivado/zx386_build.tcl
#
# Reports go to build/system/.

if {![info exists argv]} { set argv {} }
set bit   [expr {[llength $argv] > 0 ? [lindex $argv 0] : 0}]
set part  [expr {[llength $argv] > 1 ? [lindex $argv 1] : "xc7a35tcsg324-2"}]
set cache [expr {[llength $argv] > 2 ? [lindex $argv 2] : 1}]
set ireg  [expr {[llength $argv] > 3 ? [lindex $argv 3] : 0}]

set root  [file normalize [file join [file dirname [info script]] ..]]

# Start from a clean slate if an earlier run left a design open in this session.
catch {close_project}
set ::zx386_building 1
source [file join $root vivado save_log.tcl]
unset ::zx386_building
set z     [file join $root rtl z386]
set soc   [file join $root rtl soc]
set zx    [file join $root rtl zx386]
set out   [file join $root build system]
file mkdir $out

# Every step runs inside catch, so a failure still leaves a DRC report and a copy
# of the Vivado log (build/system/vivado.log) to read.
set failed [catch {
    set z386_srcs {
        z386_pkg.sv z386.sv decoder.sv alu.sv biu.sv prefetch.sv prefetch_ls.sv
        paging_unit.sv paging_tlb.sv paging_tlb_lr.sv paging_walker.sv
        l1_cache.sv l1_icache.sv l1_icache_nc.sv l1_dcache_nc.sv l1_ifetch_nc.sv l1_icache_dm.sv l1_dcache_dm.sv
        dsp_mul.sv protection.sv
        segmentation_unit.sv ucode_rom.sv
    }
    foreach f $z386_srcs { read_verilog -sv [file join $z $f] }
    read_mem [file join $z ucode.hex]
    read_mem [file join $z pla_entry_rom.hex]

    foreach f [lsort [glob [file join $root rtl jtopl *.v]]] { read_verilog $f }
    foreach f [lsort [glob [file join $soc *.v]]]  { read_verilog $f }
    foreach f [lsort [glob [file join $soc *.sv]]] { read_verilog -sv $f }
    foreach f {sram16_ctrl.sv sram16_pins.sv zx386_boot.sv zx386_tmds.sv zx386_hdmi.sv zx386_membrane.sv zx386_buttons.sv zx386_reboot.sv zx386_top.sv} { read_verilog -sv [file join $zx $f] }

    read_xdc [file join $root constraints zx386_issue5.xdc]
    read_xdc [file join $root constraints zx386_sram_timing.xdc]

    # Z486_XILINX: dpram.v uses Xilinx XPM RAMs (its generic template is Quartus-shaped).
    # USE_ENTRY_ROM: z386's instruction entry table comes from pla_entry_rom.hex in
    # block RAM instead of LUT logic (CPU trim step 1, notes/cpu-trim-plan.md).
    synth_design -top zx386_top -part $part -include_dirs $z \
        -verilog_define {Z486_XILINX USE_ENTRY_ROM} \
        -generic CPU_CACHE=$cache -generic CPU_IREG=$ireg

    # SRAM output registers into the IOBs (same clock-to-pad delay on every pin).
    # The read-data capture register stays in the fabric: Vivado couldn't place it
    # in the input logic of the bidirectional data pins (18 Dec run), and
    # zx386_sram_timing.xdc checks that path instead.
    foreach pat {sys/sram/sram_a_reg* sys/sram/sram_oe_n_reg* sys/sram/sram_ub_n_reg*
                 sys/sram/sram_lb_n_reg* sys/sram/sram_dq_o_reg*} {
        set cells [get_cells -quiet -hier -filter "NAME =~ $pat && IS_SEQUENTIAL"]
        if {[llength $cells]} { set_property IOB TRUE $cells }
    }

    report_utilization -file [file join $out utilization_synth.rpt]
    report_utilization -hierarchical -hierarchical_depth 3 -file [file join $out utilization_hier.rpt]
    write_checkpoint -force [file join $out post_synth.dcp]

    opt_design
    place_design
    phys_opt_design
    route_design

    report_utilization -file [file join $out utilization_impl.rpt]
    report_utilization -hierarchical -hierarchical_depth 3 -file [file join $out utilization_impl_hier.rpt]
    report_timing_summary -max_paths 20 -file [file join $out timing_impl.rpt]
    report_io -file [file join $out io.rpt]
    write_checkpoint -force [file join $out post_route.dcp]

    # Say plainly whether the design meets timing.
    set wns [get_property SLACK [get_timing_paths -setup -max_paths 1]]
    set whs [get_property SLACK [get_timing_paths -hold -max_paths 1]]
    puts "ZX386: cache=$cache ireg=$ireg, worst setup slack $wns ns, worst hold slack $whs ns"
    if {$wns < 0 || $whs < 0} {
        puts "ZX386: *** TIMING NOT MET: don't use this bitstream ***"
    }

    if {$bit} {
        # Core version (TBBLUE.FW 1.48 and later): vivado/zx386_version.tcl.
        source [file join $root vivado zx386_version.tcl]
        set uid [zx386_userid $zx386_version]
        set_property BITSTREAM.CONFIG.USERID 0x$uid [current_design]
        write_bitstream -force [file join $out zx386.bit]
        # The Next (issue 5) loads core3.bit, with a short header.
        source [file join $root vivado zx386_core3.tcl]
        zx386_core3 [file join $out zx386.bit] [file join $out core3.bit] zx386 $uid
        puts "ZX386: core version $zx386_version (UserID $uid)"
    }
} err]

if {$failed} {
    catch {report_drc -file [file join $out drc.rpt]}
    puts "ZX386: system build FAILED: $err"
}
zx386_save_log [file join $out vivado.log]
if {$failed} {
    error "ZX386 build failed (see build/system/vivado.log)"
}
puts "ZX386: system build done. Reports in $out"
