# ZX386: timing budget for the asynchronous SRAM (IS61WV204816BLL-10) at 50 MHz.
#
# A read issues the address on one clock edge and captures the data on the next
# (20 ns later). The clock comes through an MMCM that cancels the clock-tree
# delay (zx386_top.sv), so these times are measured from the clock edge at the
# board's clock pin. Budget:
#   address, OE#, UB#/LB# at the pins   <= 4.0 ns after the clock edge
#   SRAM access time (tAA)                 10 ns
#   board traces, both ways              ~1.0 ns
#   => read data valid at the FPGA pins by 15.0 ns, captured at 20 ns.
# The SRAM holds its old data at least 2.5 ns (tOHA) after the address changes,
# and the address never changes before the clock edge (the -min 0 check below),
# so the data can't change before 2.5 ns.
#
# The outputs come from IOB registers (zx386_build.tcl sets that); the data
# capture register is in the fabric, so this checks its input path.
# WE# comes from an ODDR and write data from IOB registers (fixed timing, set up
# half a clock or more before WE# rises), so they aren't listed here.
#
# History: the first 18 Dec build had no MMCM, so the clock reached the
# flip-flops 4.6 ns after the pin and the address pins switched at 8.0 ns
# against a 7 ns limit (24 failing paths). With the MMCM (19:40 build) the
# address pins switch at 2.9 ns and the split was 5.5 / 16.5 ns: outputs had
# 2.35 ns to spare and the read data 0.09 ns, because the MMCM delivers the
# capture clock about 1 ns early. The split above evens that out; the round
# trip itself has about 2.7 ns to spare.

set_output_delay -clock clk50 -max 16.0 [get_ports {ram_addr_o[*] ram_oe_n_o ram_ub_n_o ram_lb_n_o}]
set_output_delay -clock clk50 -min  0.0 [get_ports {ram_addr_o[*] ram_oe_n_o ram_ub_n_o ram_lb_n_o}]

set_input_delay  -clock clk50 -max 15.0 [get_ports {ram_data_io[*]}]
set_input_delay  -clock clk50 -min  2.5 [get_ports {ram_data_io[*]}]
