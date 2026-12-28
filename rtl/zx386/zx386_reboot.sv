// ZX386: reboot the FPGA into another core in the Next's flash (slot 1 is
// the Next's own core) with an ICAPE2 IPROG sequence (Xilinx UG470: dummy,
// sync, NOP, write WBSTAR, write CMD = IPROG, NOP). The WBSTAR address for a
// slot is the Next's: slot << 13 | slot << 9 (as the official flashboot).
// clk must be under 20 MHz.

module zx386_reboot #(
    parameter logic [3:0] SLOT = 4'd1
) (
    input  logic clk,
    input  logic rst,
    input  logic start                  // rising edge starts the sequence
);

localparam logic [31:0] WBSTAR = (32'(SLOT) << 13) | (32'(SLOT) << 9);

logic [2:0]  s = '0;
logic        go = 1'b0;
logic [2:0]  ip = '0;
logic        csib;
logic [31:0] word, swz;

always_ff @(posedge clk) begin
    s <= {s[1:0], start};
    if (rst) begin
        go <= 1'b0; ip <= '0;
    end else begin
        if (s[1] && !s[2]) go <= 1'b1;
        if (go && ip != 3'd7) ip <= ip + 3'd1;
    end
end

always_comb begin
    csib = !go;
    case (ip)
    3'd0: word = 32'hFFFFFFFF;          // dummy
    3'd1: word = 32'hAA995566;          // sync
    3'd2: word = 32'h20000000;          // NOP
    3'd3: word = 32'h30020001;          // write 1 word to WBSTAR
    3'd4: word = WBSTAR;
    3'd5: word = 32'h30008001;          // write 1 word to CMD
    3'd6: word = 32'h0000000F;          // IPROG
    default: word = 32'h20000000;       // NOP
    endcase
    // ICAP takes each byte bit-reversed
    for (int b = 0; b < 4; b++)
        for (int i = 0; i < 8; i++) swz[b*8 + i] = word[b*8 + 7 - i];
end

ICAPE2 #(.ICAP_WIDTH("X32")) icap (
    .CLK   (clk),
    .CSIB  (csib),
    .RDWRB (1'b0),
    .I     (swz),
    .O     ()
);

endmodule
