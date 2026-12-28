// ZX386: cache-free replacement for l1_icache, for systems whose main memory
// is fast enough (asynchronous SRAM) that a cache buys little.
//
// Same ports and CPU-side contract as l1_icache, but every request does a
// 4-DWORD burst for the whole 16-byte line and returns it; nothing is stored.
// (l1_icache's own uncached mode returns one DWORD replicated four times,
// which the prefetcher cannot use for code.)
//
// The snoop patch logic is kept: CPU stores that race ahead of a line fetch
// (self-modifying code) are merged into the returned line, exactly as
// l1_icache does for a fill.
module l1_icache_nc (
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

    input         cache_enable    // unused
);

localparam integer PATCHQ_DEPTH = 3;
localparam integer PATCHQ_IDX_BITS = 2;
localparam [PATCHQ_IDX_BITS-1:0] PATCHQ_LAST_IDX = 2'd2;

localparam [1:0] S_IDLE  = 2'd0;
localparam [1:0] S_FETCH = 2'd1;
reg [1:0] state;

reg        ready_r;
reg        resp_valid_r;
reg [127:0] line_r;
reg [27:0] line_addr_r;         // physical address [31:4] of the line being fetched
reg  [1:0] fill_count;
reg        fill_requested;
reg [127:0] fill_line;

reg        mem_valid_r;
reg [31:0] mem_addr_r;

assign cpu_ready      = ready_r;
assign cpu_resp_valid = resp_valid_r;
assign cpu_line       = line_r;
assign mem_valid      = mem_valid_r;
assign mem_addr       = mem_addr_r;
assign mem_be         = 4'hF;
assign mem_burstcount = 8'd4;

// Registered snoop and the recent-store patch queue (as in l1_icache).
reg [29:0] snoop_addr_dw_r;
reg [31:0] snoop_data_r;
reg  [3:0] snoop_be_r;
reg        snoop_patch_r;
reg        snoop_valid_r;

reg [29:0] patchq_addr [0:PATCHQ_DEPTH-1];
reg [31:0] patchq_data [0:PATCHQ_DEPTH-1];
reg  [3:0] patchq_be   [0:PATCHQ_DEPTH-1];
reg        patchq_valid[0:PATCHQ_DEPTH-1];
reg [PATCHQ_IDX_BITS-1:0] patchq_head;

function automatic [31:0] be_mask(input [3:0] be);
    be_mask = {{8{be[3]}}, {8{be[2]}}, {8{be[1]}}, {8{be[0]}}};
endfunction

function automatic [31:0] merge32(input [31:0] old_data, input [31:0] new_data, input [3:0] be);
    merge32 = (old_data & ~be_mask(be)) | (new_data & be_mask(be));
endfunction

function automatic [127:0] patch_word_be(input [127:0] line, input [1:0] word,
                                          input [31:0] data, input [3:0] be);
    patch_word_be = line;
    patch_word_be[{word, 5'b0} +: 32] = merge32(line[{word, 5'b0} +: 32], data, be);
endfunction

function automatic [PATCHQ_IDX_BITS-1:0] patchq_next_idx(input [PATCHQ_IDX_BITS-1:0] idx);
    patchq_next_idx = (idx == PATCHQ_LAST_IDX) ? {PATCHQ_IDX_BITS{1'b0}} : (idx + 1'b1);
endfunction

wire accept_cpu = cpu_valid && ready_r && (state == S_IDLE) && !reset;

logic [PATCHQ_DEPTH-1:0] patchq_snoop_match;
logic patchq_snoop_hit;
logic [31:0]  fill_word_next;
logic [127:0] fill_line_base;
logic [127:0] fill_line_next;

always_comb begin
    patchq_snoop_match = {PATCHQ_DEPTH{1'b0}};
    for (int p = 0; p < PATCHQ_DEPTH; p++)
        patchq_snoop_match[p] = patchq_valid[p] && patchq_addr[p] == snoop_addr_dw_r;
    patchq_snoop_hit = |patchq_snoop_match;
end

always_comb begin
    fill_word_next = mem_dout;
    for (int p = 0; p < PATCHQ_DEPTH; p++)
        if (patchq_valid[p] && patchq_addr[p] == {line_addr_r, fill_count})
            fill_word_next = merge32(fill_word_next, patchq_data[p], patchq_be[p]);
    if (snoop_valid_r && snoop_patch_r && snoop_addr_dw_r == {line_addr_r, fill_count})
        fill_word_next = merge32(fill_word_next, snoop_data_r, snoop_be_r);
    if (snoop_valid && snoop_patch && snoop_addr[31:2] == {line_addr_r, fill_count})
        fill_word_next = merge32(fill_word_next, snoop_data, snoop_be);

    // Stores to words of this line that already arrived.
    fill_line_base = fill_line;
    if (snoop_valid_r && snoop_patch_r && snoop_addr_dw_r[29:2] == line_addr_r)
        fill_line_base = patch_word_be(fill_line_base, snoop_addr_dw_r[1:0], snoop_data_r, snoop_be_r);
    if (snoop_valid && snoop_patch && snoop_addr[31:4] == line_addr_r)
        fill_line_base = patch_word_be(fill_line_base, snoop_addr[3:2], snoop_data, snoop_be);

    fill_line_next = fill_line_base;
    fill_line_next[{fill_count, 5'b0} +: 32] = fill_word_next;
end

always_ff @(posedge clk) begin
    if (reset) begin
        state <= S_IDLE;
        ready_r <= 1'b0;
        resp_valid_r <= 1'b0;
        line_r <= 128'h0;
        line_addr_r <= 28'h0;
        fill_count <= 2'd0;
        fill_requested <= 1'b0;
        fill_line <= 128'h0;
        mem_valid_r <= 1'b0;
        mem_addr_r <= 32'h0;
        snoop_addr_dw_r <= 30'h0;
        snoop_data_r <= 32'h0;
        snoop_be_r <= 4'h0;
        snoop_patch_r <= 1'b0;
        snoop_valid_r <= 1'b0;
        patchq_head <= {PATCHQ_IDX_BITS{1'b0}};
        for (integer p = 0; p < PATCHQ_DEPTH; p = p + 1)
            patchq_valid[p] <= 1'b0;
    end else begin
        ready_r <= (state == S_IDLE);
        resp_valid_r <= 1'b0;

        snoop_valid_r <= snoop_valid;
        if (snoop_valid) begin
            snoop_addr_dw_r <= snoop_addr[31:2];
            snoop_data_r <= snoop_data;
            snoop_be_r <= snoop_be;
            snoop_patch_r <= snoop_patch;
        end

        if (mem_valid_r && mem_ready)
            mem_valid_r <= 1'b0;

        if (snoop_valid_r) begin
            if (snoop_patch_r) begin
                for (int p = 0; p < PATCHQ_DEPTH; p++)
                    if (patchq_snoop_match[p]) begin
                        patchq_data[p] <= merge32(patchq_data[p], snoop_data_r, snoop_be_r);
                        patchq_be[p] <= patchq_be[p] | snoop_be_r;
                    end
                if (!patchq_snoop_hit) begin
                    patchq_valid[patchq_head] <= 1'b1;
                    patchq_addr[patchq_head] <= snoop_addr_dw_r;
                    patchq_data[patchq_head] <= snoop_data_r;
                    patchq_be[patchq_head] <= snoop_be_r;
                    patchq_head <= patchq_next_idx(patchq_head);
                end
            end else begin
                for (int p = 0; p < PATCHQ_DEPTH; p++)
                    if (patchq_valid[p] && patchq_addr[p][29:2] == snoop_addr_dw_r[29:2])
                        patchq_valid[p] <= 1'b0;
            end
        end

        case (state)
            S_IDLE: begin
                if (accept_cpu) begin
                    ready_r <= 1'b0;
                    line_addr_r <= cpu_addr[31:4];
                    fill_count <= 2'd0;
                    fill_line <= 128'h0;
                    fill_requested <= 1'b0;
                    state <= S_FETCH;
                end
            end
            S_FETCH: begin
                if (!fill_requested && !mem_valid_r && !mem_busy) begin
                    mem_valid_r <= 1'b1;
                    mem_addr_r <= {line_addr_r, 4'b0000};
                    fill_requested <= 1'b1;
                end
                if (mem_resp_valid) begin
                    fill_line <= fill_line_next;
                    fill_count <= fill_count + 1'b1;
                    if (fill_count == 2'd3) begin
                        line_r <= fill_line_next;
                        resp_valid_r <= 1'b1;
                        ready_r <= 1'b1;
                        state <= S_IDLE;
                    end
                end
            end
            default: state <= S_IDLE;
        endcase
    end
end

endmodule
