// ZX386: small direct-mapped instruction cache in block RAM.
//
// CPU side as l1_icache: a request for a physical address returns the whole
// 16-byte line; a hit accepted in cycle N answers in N+1 (OUT_REG=0) or N+2
// (OUT_REG=1, which takes the block RAM and tag compare delay off the path into
// the prefetch queue).
// A miss writes each DWORD of the line straight into the block RAM as it
// arrives and then looks the line up again, so there is no line buffer and no
// hit/fill multiplexer.
// Every CPU store is snooped: if its line is cached, the line is dropped.
// Snoops use the tag RAM's second port. They come at least two cycles apart
// (l1_dcache_dm is not ready in the cycle after a store). A store to the line
// being filled keeps that line from staying valid; the bytes returned may be
// old, as with a real 386's prefetch queue, and the program's jump refetches.
module l1_icache_dm #(
    parameter integer SET_BITS = 10,             // 10 = 16 KB
    parameter integer OUT_REG  = 0,
    parameter [31:0]  RAM_TOP  = 32'h003C_0000
) (
    input          clk,
    input          reset,
    input          a20,

    input   [31:0] cpu_addr,
    output [127:0] cpu_line,
    input          cpu_valid,
    output         cpu_ready,
    output         cpu_resp_valid,

    output  [31:0] mem_addr,
    input   [31:0] mem_dout,
    output   [3:0] mem_be,
    output   [7:0] mem_burstcount,
    input          mem_busy,
    output         mem_valid,
    input          mem_ready,
    input          mem_resp_valid,

    input   [31:0] snoop_addr,                   // CPU store, in its accept cycle
    input          snoop_valid
);
localparam integer SET_MSB  = SET_BITS + 3;
localparam integer TAG_BITS = 22 - 4 - SET_BITS;

localparam [2:0] S_INIT = 3'd0, S_IDLE = 3'd1, S_LOOK = 3'd2, S_FILL = 3'd3, S_AGAIN = 3'd4;
reg [2:0] state;
reg       ready_r;
reg [31:4] ra;
reg       a20_r;
wire [31:4] rpa = {ra[31:21], ra[20] & a20_r, ra[19:4]};
wire      cacheable = {rpa, 4'h0} < RAM_TOP && rpa[31:17] != 15'h0005;

(* ram_style = "block" *) reg [31:0] d0 [0:(1 << SET_BITS)-1];
(* ram_style = "block" *) reg [31:0] d1 [0:(1 << SET_BITS)-1];
(* ram_style = "block" *) reg [31:0] d2 [0:(1 << SET_BITS)-1];
(* ram_style = "block" *) reg [31:0] d3 [0:(1 << SET_BITS)-1];
(* ram_style = "block" *) reg [TAG_BITS:0] tags [0:(1 << SET_BITS)-1];
reg [127:0] q_line;
reg [TAG_BITS:0] q_tag, s_tag;
initial for (int i = 0; i < (1 << SET_BITS); i++) tags[i] = '0;

wire accept = cpu_valid && ready_r;
reg [SET_BITS-1:0] init_set;
reg [1:0] fcnt;
reg       refetched;                             // line was just filled: hit whatever the tag says
wire hit = refetched || (cacheable && q_tag == {1'b1, rpa[21:SET_MSB+1]});

wire [SET_BITS-1:0] idx = ready_r ? cpu_addr[SET_MSB:4] : rpa[SET_MSB:4];
wire we = state == S_FILL && mem_resp_valid;
always_ff @(posedge clk) begin
    if (we && fcnt == 2'd0) d0[idx] <= mem_dout;
    if (we && fcnt == 2'd1) d1[idx] <= mem_dout;
    if (we && fcnt == 2'd2) d2[idx] <= mem_dout;
    if (we && fcnt == 2'd3) d3[idx] <= mem_dout;
    q_line <= {d3[idx], d2[idx], d1[idx], d0[idx]};
end

// Snoop port
reg        sn_v;
reg [31:4] sn_a;
reg        sn_a20;
wire [31:4] sn_pa = {sn_a[31:21], sn_a[20] & sn_a20, sn_a[19:4]};
reg        poison;                               // store to the line being filled
wire       sn_fill = sn_v && sn_pa == rpa;
// Drop the line if its tag matched, or if it is the line whose tag went in at
// the same time as this snoop read the tag RAM (the read returned the old tag).
wire       sn_kill = sn_v && (s_tag == {1'b1, sn_pa[21:SET_MSB+1]} ||
                              (state == S_LOOK && refetched && sn_pa == rpa));

// The tag goes in after the last DWORD, a cycle later if the snoop port is
// writing (never two writes at once).
wire t_we = state == S_AGAIN && !sn_kill;
wire [SET_BITS-1:0] t_idx = state == S_INIT ? init_set : idx;
always @(posedge clk) begin                      // port A: lookup, fill
    if (state == S_INIT) tags[t_idx] <= '0;
    else if (t_we)       tags[t_idx] <= {cacheable && !poison && !sn_fill, rpa[21:SET_MSB+1]};
    q_tag <= tags[t_idx];
end
wire [SET_BITS-1:0] s_idx = sn_v ? sn_a[SET_MSB:4] : snoop_addr[SET_MSB:4];
always @(posedge clk) begin                      // port B: snoop
    if (sn_kill) tags[s_idx] <= '0;
    s_tag <= tags[s_idx];
end

reg  mem_valid_r, fill_req;
assign mem_valid = mem_valid_r;
assign mem_addr  = {rpa, 4'h0};
assign mem_be    = 4'hF;
assign mem_burstcount = 8'd4;

wire hit_now = state == S_LOOK && hit;
reg  resp_r;
reg [127:0] line_r;
assign cpu_ready      = ready_r;
generate if (OUT_REG) begin
    always_ff @(posedge clk) begin line_r <= q_line; resp_r <= !reset && hit_now; end
    assign cpu_line = line_r;
    assign cpu_resp_valid = resp_r;
end else begin
    assign cpu_line = q_line;
    assign cpu_resp_valid = hit_now;
end endgenerate

always_ff @(posedge clk) begin
    if (reset) begin
        state <= S_INIT; init_set <= '0; ready_r <= 1'b0; mem_valid_r <= 1'b0; sn_v <= 1'b0;
        fill_req <= 1'b0; fcnt <= '0; refetched <= 1'b0; poison <= 1'b0;
    end else begin
        sn_v <= snoop_valid; sn_a <= snoop_addr[31:4]; sn_a20 <= a20;
        if (mem_valid_r && mem_ready) mem_valid_r <= 1'b0;
        if (ready_r) begin ra <= cpu_addr[31:4]; a20_r <= a20; end
        case (state)
        S_INIT: begin
            init_set <= init_set + 1'b1;
            if (&init_set) begin state <= S_IDLE; ready_r <= 1'b1; end
        end
        S_IDLE: if (accept) begin
            ready_r <= 1'b0; state <= S_LOOK; refetched <= 1'b0;
        end
        S_LOOK: begin
            fcnt <= 2'd0; fill_req <= 1'b0; poison <= 1'b0;
            if (hit) begin state <= S_IDLE; ready_r <= 1'b1; end
            else state <= S_FILL;
        end
        S_FILL: begin
            // (An A20 change on the way could have fetched another megabyte.)
            if (sn_fill || a20 != a20_r) poison <= 1'b1;
            if (!fill_req && !mem_busy) begin mem_valid_r <= 1'b1; fill_req <= 1'b1; end
            if (mem_resp_valid) begin
                fcnt <= fcnt + 1'b1;
                if (fcnt == 2'd3) state <= S_AGAIN;
            end
        end
        S_AGAIN: begin
            if (sn_fill) poison <= 1'b1;
            if (t_we) begin refetched <= 1'b1; state <= S_LOOK; end
        end
        default: state <= S_IDLE;
        endcase
    end
end
endmodule
