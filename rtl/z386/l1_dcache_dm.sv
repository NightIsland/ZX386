// ZX386: small direct-mapped, write-through data cache in block RAM.
//
// Same CPU-side contract as l1_cache / l1_dcache_nc: a read hit accepted in
// cycle N answers in N+1; a write is posted when accepted. 16-byte lines,
// 2^SET_BITS lines. One way, so there is no way multiplexer and no
// replacement state: the logic is a tag compare, a 16-entry write FIFO (LUT
// RAM) and a small state machine.
//   * Reads that miss fill the whole line with a 4-DWORD burst; the wanted
//     DWORD goes to the CPU as it arrives.
//   * Writes go to memory through the FIFO, and also into the line if it is
//     cached (no allocation on a write miss).
//   * A read miss goes out behind the queued writes, so it sees them.
//   * Not cached: the VGA window (A0000-BFFFF) and everything from RAM_TOP up.
//     Writes to the BIOS images (C0000-C7FFF, F0000-FFFFF) do not update a
//     cached line, because the system drops them on the way to memory.
//   * a20: the A20 gate is applied to the address here, since the system
//     applies it to the memory address outside the CPU.
module l1_dcache_dm #(
    parameter integer SET_BITS = 10,             // 10 = 16 KB
    parameter [31:0]  RAM_TOP  = 32'h003C_0000
) (
    input         clk,
    input         reset,
    input         a20,

    input  [31:0] cpu_addr,
    input  [31:0] cpu_din,
    output [31:0] cpu_dout,
    input   [3:0] cpu_be,
    input         cpu_valid,
    input         cpu_write,
    output        cpu_ready,
    output        cpu_resp_valid,

    output [31:0] mem_addr,
    output [31:0] mem_din,
    input  [31:0] mem_dout,
    output  [3:0] mem_be,
    output  [7:0] mem_burstcount,
    output        mem_valid,
    output        mem_write,
    input         mem_ready,
    input         mem_resp_valid
);

localparam integer SET_MSB  = SET_BITS + 3;
localparam integer TAG_BITS = 22 - 4 - SET_BITS;      // 4 MB of cacheable space

localparam [1:0] S_INIT = 2'd0, S_IDLE = 2'd1, S_LOOK = 2'd2, S_MEM = 2'd3;
reg [1:0] state;
reg       ready_r;

// Request register
reg [31:0] ra;
reg [31:0] rd;
reg  [3:0] rbe;
reg        rw;
reg        a20_r;
wire [31:0] rpa = {ra[31:21], ra[20] & a20_r, ra[19:0]};
wire       cacheable = rpa < RAM_TOP && rpa[31:17] != 15'h0005;
wire       is_rom    = rpa[31:15] == 17'h00018 || rpa[31:16] == 16'h000F;

// Arrays
(* ram_style = "block" *) reg [31:0]       data [0:(4 << SET_BITS)-1];
(* ram_style = "block" *) reg [TAG_BITS:0] tags [0:(1 << SET_BITS)-1];
reg [31:0]       q_data;
reg [TAG_BITS:0] q_tag;
initial for (int i = 0; i < (1 << SET_BITS); i++) tags[i] = '0;

wire accept = cpu_valid && ready_r;
wire hit    = cacheable && q_tag == {1'b1, rpa[21:SET_MSB+1]};

reg [SET_BITS-1:0] init_set;
reg [1:0] fcnt;
reg       fill;                                       // line fill (not a single uncached read)
wire      flast = fcnt == rpa[3:2] - 2'd1;
wire      fill_we = state == S_MEM && fill && mem_resp_valid;
wire      upd_we  = state == S_LOOK && rw && hit && !is_rom;

// One data port: CPU lookup when ready, else the store update or the fill.
wire [SET_BITS+1:0] d_addr = ready_r ? cpu_addr[SET_MSB:2] :
                             state == S_MEM ? {rpa[SET_MSB:4], fcnt} : rpa[SET_MSB:2];
wire [3:0]  d_we = fill_we ? 4'hF : upd_we ? rbe : 4'h0;
wire [31:0] d_in = state == S_MEM ? mem_dout : rd;
always_ff @(posedge clk) begin
    for (int b = 0; b < 4; b++)
        if (d_we[b]) data[d_addr][8*b +: 8] <= d_in[8*b +: 8];
    q_data <= data[d_addr];
end
wire [SET_BITS-1:0] t_addr = ready_r ? cpu_addr[SET_MSB:4] : state == S_INIT ? init_set : rpa[SET_MSB:4];
wire       t_we = state == S_INIT || (fill_we && flast);
always @(posedge clk) begin
    if (t_we) tags[t_addr] <= state == S_INIT ? '0 : {1'b1, rpa[21:SET_MSB+1]};
    q_tag <= tags[t_addr];
end

// Write FIFO: 16 entries
(* ram_style = "distributed" *) reg [65:0] wq [0:15];  // {addr[31:2], be, data}
reg [3:0] wh, wt;
reg [4:0] wn;
wire wpush = accept && cpu_write;
wire wpop  = mem_valid && mem_write && mem_ready;
wire [65:0] wo = wq[wh];
always_ff @(posedge clk) if (wpush) wq[wt] <= {cpu_addr[31:2], cpu_be, cpu_din};

reg rd_req;                                           // read request waiting for memory
assign mem_valid      = wn != 5'd0 || rd_req;
assign mem_write      = wn != 5'd0;
assign mem_addr       = mem_write ? {wo[65:36], 2'b00} : {rpa[31:2], fill ? 2'd0 : rpa[1:0]};
assign mem_be         = mem_write ? wo[35:32] : fill ? 4'hF : rbe;
assign mem_din        = wo[31:0];
assign mem_burstcount = (!mem_write && fill) ? 8'd4 : 8'd1;

reg  answered;
wire word_now = state == S_MEM && mem_resp_valid && !answered && (!fill || fcnt == rpa[3:2]);
wire rd_hit   = state == S_LOOK && !rw && hit;
assign cpu_ready      = ready_r;
assign cpu_resp_valid = rd_hit || word_now;
assign cpu_dout       = state == S_LOOK ? q_data : mem_dout;

wire [4:0] wn_next = wn + {4'b0, wpush} - {4'b0, wpop};
always_ff @(posedge clk) begin
    if (reset) begin
        state <= S_INIT; init_set <= '0; ready_r <= 1'b0;
        wh <= '0; wt <= '0; wn <= '0; rd_req <= 1'b0; fcnt <= '0; answered <= 1'b0; fill <= 1'b0;
    end else begin
        wn <= wn_next;
        if (wpush) wt <= wt + 1'b1;
        if (wpop)  wh <= wh + 1'b1;
        // Request registers load on every ready cycle, accepted or not.
        if (ready_r) begin
            ra <= cpu_addr; rd <= cpu_din; rbe <= cpu_be; rw <= cpu_write; a20_r <= a20;
        end
        case (state)
        S_INIT: begin
            init_set <= init_set + 1'b1;
            if (&init_set) state <= S_IDLE;
        end
        S_IDLE:
            if (accept) begin ready_r <= 1'b0; state <= S_LOOK; end
            else ready_r <= wn_next < 5'd16;
        S_LOOK: begin
            fcnt <= rpa[3:2]; answered <= 1'b0;
            if (rw || hit) begin
                state <= S_IDLE; ready_r <= wn_next < 5'd16;
            end else begin
                fill <= cacheable; rd_req <= 1'b1; state <= S_MEM;
            end
        end
        S_MEM: begin
            if (rd_req && !mem_write && mem_ready) rd_req <= 1'b0;
            if (word_now) answered <= 1'b1;
            if (mem_resp_valid) begin
                fcnt <= fcnt + 1'b1;
                if (!fill || flast) begin state <= S_IDLE; ready_r <= wn_next < 5'd16; end
            end
        end
        endcase
    end
end
endmodule
