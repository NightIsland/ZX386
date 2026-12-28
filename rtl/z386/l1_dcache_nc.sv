// ZX386: cache-free replacement for l1_cache, for systems whose main memory
// is fast enough (asynchronous SRAM) that a data cache buys little.
//
// Same ports and CPU-side contract as l1_cache (with cache_enable = 0), but
// much smaller (CPU trim step 2, notes/cpu-trim-plan.md):
//   * A write is posted: it is accepted at once and held in the memory request
//     registers until the memory side takes it. That is the only write buffer
//     (l1_cache has a 3-entry store queue with merging and read forwarding).
//     The CPU can post the next write as soon as memory has taken this one.
//   * A read is accepted only when no write is waiting, so it always sees
//     earlier writes without any forwarding. Its data goes straight back to
//     the CPU in the cycle memory returns it (l1_cache registers it first).
//   * mem_busy is ignored: z386's memory arbiter already orders requests, and
//     gives this module priority over instruction fetches, so a posted write
//     always reaches memory before a later fetch or read.
//   * snoop_* and cache_enable are unused (nothing is cached).
module l1_dcache_nc #(
    parameter PROTECT_UMA_ROM = 0
) (
    input         clk,
    input         reset,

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
    input         mem_busy,
    output        mem_valid,
    output        mem_write,
    input         mem_ready,
    input         mem_resp_valid,

    input  [31:0] snoop_addr,
    input         snoop_valid,

    input         cache_enable
);

reg        ready_r;
reg        rd_wait;        // a read is out; its data has not come back yet
reg        mem_valid_r;
reg        mem_write_r;
reg [31:0] mem_addr_r;
reg [31:0] mem_din_r;
reg  [3:0] mem_be_r;

assign cpu_ready      = ready_r;
assign cpu_dout       = mem_dout;
assign cpu_resp_valid = rd_wait && mem_resp_valid;

assign mem_valid      = mem_valid_r;
assign mem_write      = mem_write_r;
assign mem_addr       = mem_addr_r;
assign mem_din        = mem_din_r;
assign mem_be         = mem_be_r;
assign mem_burstcount = 8'd1;

// Writes to the upper memory ROM area are dropped when PROTECT_UMA_ROM is set
// (as in l1_cache).
wire cpu_protect_write = PROTECT_UMA_ROM && cpu_write && (cpu_addr[24:18] == 7'b000_0011);
wire accept_cpu = cpu_valid && ready_r;

// State after this cycle, for the registered ready.
wire mem_taken  = mem_valid_r && mem_ready;
wire rd_done    = rd_wait && mem_resp_valid;
wire issue      = accept_cpu && !cpu_protect_write;
wire mem_busy_n = (mem_valid_r && !mem_taken) || issue;
wire rd_busy_n  = (rd_wait && !rd_done) || (issue && !cpu_write);

always_ff @(posedge clk) begin
    if (reset) begin
        ready_r <= 1'b0;
        rd_wait <= 1'b0;
        mem_valid_r <= 1'b0;
        mem_write_r <= 1'b0;
        mem_addr_r <= 32'h0;
        mem_din_r <= 32'h0;
        mem_be_r <= 4'h0;
    end else begin
        // Ready again once the request registers are free and no read is out.
        ready_r <= !mem_busy_n && !rd_busy_n;

        if (mem_taken)
            mem_valid_r <= 1'b0;
        if (rd_done)
            rd_wait <= 1'b0;

        // The request registers load on every ready cycle, accepted or not,
        // so only mem_valid_r and rd_wait depend on cpu_valid (which comes
        // through the TLB lookup, the core's slowest path). When ready_r is
        // high the registers are free (mem_valid_r is low).
        if (ready_r) begin
            mem_write_r <= cpu_write;
            mem_addr_r <= cpu_addr;
            mem_din_r <= cpu_din;
            mem_be_r <= cpu_be;
        end
        if (issue) begin
            mem_valid_r <= 1'b1;
            if (!cpu_write)
                rd_wait <= 1'b1;
        end
    end
end

endmodule
