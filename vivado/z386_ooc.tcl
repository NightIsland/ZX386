# Out-of-context synthesis of the z386 core for the Spectrum Next's XC7A35T.
#
# In the Vivado GUI's Tcl Console, with no project open:
#   cd Z:/Desktop/Projects/ZX386
#   source vivado/z386_ooc.tcl            ;# nocache at 50 MHz
#   set argv {stock 50}; source vivado/z386_ooc.tcl
# (or from a working command line: vivado -mode batch -source vivado/z386_ooc.tcl -tclargs nocache)
#
# Arguments (all optional):
#   1  config     nocache (default) or stock
#   2  clock MHz  target clock for timing, default 50
#   3  part       default xc7a35tcsg324-2 (out-of-context, so the package hardly matters)
#   4  impl       1 to also place and route for a realistic Fmax, default 0
#
# Reports go to build/<config>/.

if {![info exists argv]} { set argv {} }
set cfg   [expr {[llength $argv] > 0 ? [lindex $argv 0] : "nocache"}]
set mhz   [expr {[llength $argv] > 1 ? [lindex $argv 1] : 50}]
set part  [expr {[llength $argv] > 2 ? [lindex $argv 2] : "xc7a35tcsg324-2"}]
set impl  [expr {[llength $argv] > 3 ? [lindex $argv 3] : 0}]

set root  [file normalize [file join [file dirname [info script]] ..]]
set rtl   [file join $root rtl z386]
set out   [file join $root build $cfg]
file mkdir $out

switch -- $cfg {
    stock   { set use_cache 1 }
    nocache { set use_cache 0 }
    default { error "config must be stock or nocache, got '$cfg'" }
}

set srcs {
    z386_pkg.sv z386.sv decoder.sv alu.sv biu.sv prefetch.sv prefetch_ls.sv
    paging_unit.sv paging_tlb.sv paging_tlb_lr.sv paging_walker.sv
    l1_cache.sv l1_icache.sv l1_icache_nc.sv l1_dcache_nc.sv l1_ifetch_nc.sv l1_icache_dm.sv l1_dcache_dm.sv
    dsp_mul.sv protection.sv
    segmentation_unit.sv ucode_rom.sv
}
foreach f $srcs { read_verilog -sv [file join $rtl $f] }

# $readmemh uses bare file names; Vivado finds them when they are read as memory files.
read_mem [file join $rtl ucode.hex]
read_mem [file join $rtl pla_entry_rom.hex]

# Clock constraint, written per run so synthesis is timing-driven at the target speed.
set period [format %.3f [expr {1000.0 / $mhz}]]
set xdc [file join $out clock.xdc]
set fh [open $xdc w]
puts $fh "create_clock -name clk -period $period \[get_ports clk\]"
close $fh
read_xdc -mode out_of_context $xdc

synth_design -top z386 -part $part -mode out_of_context \
    -include_dirs $rtl -generic USE_CACHE=$use_cache

report_utilization -file [file join $out utilization_synth.rpt]
report_utilization -hierarchical -hierarchical_depth 2 -file [file join $out utilization_hier.rpt]
report_timing_summary -file [file join $out timing_synth.rpt]
write_checkpoint -force [file join $out post_synth.dcp]

if {$impl} {
    opt_design
    place_design
    phys_opt_design
    route_design
    report_utilization -file [file join $out utilization_impl.rpt]
    report_timing_summary -file [file join $out timing_impl.rpt]
    write_checkpoint -force [file join $out post_route.dcp]
}

puts "ZX386: $cfg done. Reports in $out"
