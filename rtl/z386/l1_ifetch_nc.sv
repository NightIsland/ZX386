// ZX386: smaller replacement for l1_icache_nc (CPU trim step 2,
// notes/cpu-trim-plan.md). Same ports and CPU-side contract as l1_icache.
//
// Every request fetches the whole 16-byte line with a 4-DWORD burst and
// returns it; nothing is stored. Differences from l1_icache_nc:
//   * No store-patch queue. It existed because l1_cache can hold up to three
//     posted writes that a later line fetch could overtake. With l1_dcache_nc
//     a posted write sits in the data side's memory request registers, the
//     fetch waits while they are busy (z386 passes dcache_mem_valid in
//     mem_busy), and the arbiter serves the data side first, so a fetch
//     issued after a store always reads the stored bytes. A fetch already on
//     its way when a store arrives returns the old bytes, as a real 386's
//     prefetch queue would; the program's next jump refetches them.
//   * The line is built in one register and returned from it (no second
//     128-bit copy), and the memory request goes out in the cycle after the
//     CPU's request is accepted instead of two cycles after.
//   * snoop_* and cache_enable are unused.
module l1_ifetch_nc (
    input         clk,
    input         reset,

    input  [31:0] cpu_addr,
    output [127:0] cpu_line,
    input         cpu_valid,
    output        cpu_ready,
    output        cpu_resp_valid,

    output [31:0] mem_addr,
    input  [31:0] mem_dout,
    output  [3:0] mem_be,
    output  [7:0] mem_burstcount,
    input         mem_busy,
    output        mem_valid,
    input         mem_ready,
    input         mem_resp_valid,

    input  [31:0] snoop_addr,
    input  [31:0] snoop_data,
    input   [3:0] snoop_be,
    input         snoop_patch,
    input         snoop_valid,

    input         cache_enable
);

reg         busy;           // a line fetch is in progress
reg         ready_r;
reg         resp_valid_r;
reg  [27:0] line_addr_r;    // physical address [31:4] of the line
reg   [1:0] fill_count;
reg         fill_requested;
reg [127:0] line_r;
reg         mem_valid_r;

assign cpu_ready      = ready_r;
assign cpu_resp_valid = resp_valid_r;
assign cpu_line       = line_r;
assign mem_valid      = mem_valid_r;
assign mem_addr       = {line_addr_r, 4'b0000};
assign mem_be         = 4'hF;
assign mem_burstcount = 8'd4;

wire accept_cpu = cpu_valid && ready_r;

always_ff @(posedge clk) begin
    if (reset) begin
        busy <= 1'b0;
        ready_r <= 1'b0;
        resp_valid_r <= 1'b0;
        line_addr_r <= 28'h0;
        fill_count <= 2'd0;
        fill_requested <= 1'b0;
        mem_valid_r <= 1'b0;
    end else begin
        resp_valid_r <= 1'b0;
        if (!busy)
            ready_r <= 1'b1;

        if (mem_valid_r && mem_ready)
            mem_valid_r <= 1'b0;

        if (!busy) begin
            // Load the line address on every ready cycle (only busy and the
            // memory request depend on cpu_valid).
            if (ready_r)
                line_addr_r <= cpu_addr[31:4];
            if (accept_cpu) begin
                busy <= 1'b1;
                ready_r <= 1'b0;
                fill_count <= 2'd0;
                fill_requested <= !mem_busy;
                if (!mem_busy)
                    mem_valid_r <= 1'b1;
            end
        end else begin
            if (!fill_requested && !mem_valid_r && !mem_busy) begin
                mem_valid_r <= 1'b1;
                fill_requested <= 1'b1;
            end
            if (mem_resp_valid) begin
                line_r[{fill_count, 5'b0} +: 32] <= mem_dout;
                fill_count <= fill_count + 1'b1;
                if (fill_count == 2'd3) begin
                    resp_valid_r <= 1'b1;
                    ready_r <= 1'b1;
                    busy <= 1'b0;
                end
            end
        end
    end
end

endmodule
