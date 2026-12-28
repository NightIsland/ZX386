// ZX386: Xilinx 7-series pin layer for sram16_ctrl.
//
// The address, control and data-out registers in sram16_ctrl go into IOBs
// (vivado/zx386_build.tcl sets IOB TRUE on them), which makes the clock-to-pad
// delay short and the same on every pin. This layer builds WE# with an ODDR
// and wires up the bidirectional data pins. Read data is captured by
// sram16_ctrl's cap_data register in the fabric (Vivado couldn't place it in
// the data pins' input logic), and constraints/zx386_sram_timing.xdc checks it.
module sram16_pins #(
    parameter integer ADDR_BITS = 21
) (
    input                  clk,

    // from sram16_ctrl
    input  [ADDR_BITS-1:0] sram_a,
    input           [15:0] sram_dq_o,
    input                  sram_dq_oe,
    output          [15:0] sram_dq_i,
    input                  sram_ce_n,
    input                  sram_oe_n,
    input                  sram_we_n_d1,
    input                  sram_we_n_d2,
    input                  sram_ub_n,
    input                  sram_lb_n,

    // board pins
    output [ADDR_BITS-1:0] SRAM_A,
    inout           [15:0] SRAM_DQ,
    output                 SRAM_CE_N,
    output                 SRAM_OE_N,
    output                 SRAM_WE_N,
    output                 SRAM_UB_N,
    output                 SRAM_LB_N
);

assign SRAM_A    = sram_a;
assign SRAM_CE_N = sram_ce_n;
assign SRAM_OE_N = sram_oe_n;
assign SRAM_UB_N = sram_ub_n;
assign SRAM_LB_N = sram_lb_n;

ODDR #(
    .DDR_CLK_EDGE("SAME_EDGE"),
    .INIT(1'b1),
    .SRTYPE("SYNC")
) u_we_oddr (
    .Q(SRAM_WE_N), .C(clk), .CE(1'b1),
    .D1(sram_we_n_d1), .D2(sram_we_n_d2),
    .R(1'b0), .S(1'b0)
);

genvar i;
generate for (i = 0; i < 16; i = i + 1) begin : g_dq
    wire dq_in;
    IOBUF u_iobuf (.IO(SRAM_DQ[i]), .I(sram_dq_o[i]), .T(!sram_dq_oe), .O(dq_in));
    assign sram_dq_i[i] = dq_in;         // registered in sram16_ctrl (cap_data)
end endgenerate

endmodule
