// ZX386: z386 memory port to a 16-bit asynchronous SRAM.
//
// Target: the Spectrum Next Issue 5a's IS61WV204816BLL-10 (2M x 16, 10 ns),
// with the controller and CPU on one clock of about 50 MHz.
//
// CPU side: z386's memory port (memory cycles only; I/O and address decoding
// belong to the bus fabric in front of this). One request at a time:
//   * ready is high when idle; a request transfers on valid && ready.
//     It is also high in a write's last clock if another write is waiting.
//   * Reads may burst (burstcount DWORDs from addr, incrementing and wrapping
//     within a 4-DWORD line). Each DWORD
//     returns as a one-cycle resp_valid pulse with din.
//   * Writes are single DWORDs with byte enables, and are posted (no response).
//
// SRAM side, per DWORD:
//   * Read: two 16-bit accesses, one per clock, pipelined across a burst.
//     The address leaves a register at a clock edge and the data is captured at
//     the next edge, so the whole read path (FPGA output, board, 10 ns SRAM,
//     FPGA input) has one clock period. In a burst a DWORD arrives every two
//     clocks; the first arrives three clocks after the request is accepted.
//   * Write: each 16-bit half with any byte enable set takes two clocks. Address
//     and data are held for both, and WE# is low from the middle of the first
//     clock to the middle of the second, which gives half a clock of address
//     setup and hold around a one-clock pulse.
//
// WE# comes from an ODDR in the top level. sram_we_n_d1/_d2 are its D1/D2
// inputs: they are combinational, and the ODDR samples them at the next clock
// edge, so they describe the clock *after* that edge (D1 = first half,
// D2 = second half). Put the other SRAM pin registers in IOBs.
module sram16_ctrl #(
    parameter integer ADDR_BITS = 21          // 16-bit words: 21 = 2M x 16 = 4 MB
) (
    input             clk,
    input             reset_n,

    // z386 memory port
    input      [31:2] addr,
    input       [3:0] be,
    input       [7:0] burstcount,
    input      [31:0] wdata,                  // z386 "dout"
    output reg [31:0] rdata,                  // z386 "din"
    input             valid,
    output            ready,
    input             write,
    output reg        resp_valid,

    // SRAM pins (before IOB/ODDR)
    output reg [ADDR_BITS-1:0] sram_a,
    output reg [15:0] sram_dq_o,
    output reg        sram_dq_oe,             // 1 = FPGA drives DQ
    input      [15:0] sram_dq_i,
    output            sram_ce_n,
    output reg        sram_oe_n,
    output            sram_we_n_d1,           // ODDR D1: WE# in the first half of the next clock
    output            sram_we_n_d2,           // ODDR D2: WE# in the second half of the next clock
    output reg        sram_ub_n,
    output reg        sram_lb_n
);

localparam [1:0] S_IDLE  = 2'd0;
localparam [1:0] S_READ  = 2'd1;
localparam [1:0] S_WRITE = 2'd2;
reg [1:0] state;

// Read issue
reg [ADDR_BITS-1:0] rd_word;                  // next 16-bit word to issue
reg [8:0]           rd_left;                  // halves still to issue
// Read pipeline: issued -> captured -> assembled
reg        iss_v,  iss_hi;
reg        cap_v,  cap_hi;
reg [15:0] cap_data;
reg [15:0] lo_r;
wire       rd_inflight = iss_v || cap_v;

// Write
reg [31:0] wr_data;
reg  [3:0] wr_be;
reg [ADDR_BITS-1:0] wr_word_hi;              // address of the high half
reg        wr_hi;                             // half being written
reg        wr_phase;                          // 0 = first clock, 1 = second clock

wire   wr_last   = state == S_WRITE && wr_phase && (wr_hi || wr_be[3:2] == 2'b00);
assign ready     = ((state == S_IDLE) && !rd_inflight || wr_last && write && be != 4'b0000) && reset_n;
assign sram_ce_n = 1'b0;

// The next clock is the first of a write half (WE# falls mid-clock) ...
wire next_w1 = (valid && ready && write && be != 4'b0000) ||
               (state == S_WRITE && wr_phase && !wr_hi && wr_be[3:2] != 2'b00);
// ... or the second (WE# rises mid-clock).
wire next_w2 = (state == S_WRITE && !wr_phase);
assign sram_we_n_d1 = !next_w2;
assign sram_we_n_d2 = !next_w1;

wire [ADDR_BITS-1:0] req_word = {addr[ADDR_BITS:2], 1'b0};
wire [8:0]           req_halves = (burstcount == 8'd0) ? 9'd2 : {burstcount, 1'b0};

always @(posedge clk) begin
    if (!reset_n) begin
        state        <= S_IDLE;
        rd_left      <= 9'd0;
        iss_v        <= 1'b0;
        cap_v        <= 1'b0;
        resp_valid   <= 1'b0;
        sram_dq_oe   <= 1'b0;
        sram_oe_n    <= 1'b1;
        sram_ub_n    <= 1'b1;
        sram_lb_n    <= 1'b1;
        wr_phase     <= 1'b0;
    end else begin
        resp_valid   <= 1'b0;
        iss_v        <= 1'b0;

        // Capture (IOB input register) and assemble.
        cap_v    <= iss_v;
        cap_hi   <= iss_hi;
        cap_data <= sram_dq_i;
        if (cap_v) begin
            if (!cap_hi)
                lo_r <= cap_data;
            else begin
                rdata      <= {cap_data, lo_r};
                resp_valid <= 1'b1;
            end
        end

        case (state)
        S_IDLE: begin
            sram_oe_n  <= 1'b1;
            sram_dq_oe <= 1'b0;
            if (valid && ready) begin
                if (!write) begin
                    // Issue the first half now.
                    sram_a    <= req_word;
                    sram_oe_n <= 1'b0;
                    sram_ub_n <= 1'b0;
                    sram_lb_n <= 1'b0;
                    iss_v     <= 1'b1;
                    iss_hi    <= 1'b0;
                    rd_word   <= {req_word[ADDR_BITS-1:3], req_word[2:0] + 3'd1};
                    rd_left   <= req_halves - 9'd1;
                    state     <= S_READ;
                end else if (be != 4'b0000) begin
                    wr_data  <= wdata;
                    wr_be    <= be;
                    wr_hi    <= (be[1:0] == 2'b00);
                    wr_word_hi <= {req_word[ADDR_BITS-1:1], 1'b1};
                    wr_phase <= 1'b0;
                    sram_a     <= (be[1:0] == 2'b00) ? req_word + 1'b1 : req_word;
                    sram_dq_o  <= (be[1:0] == 2'b00) ? wdata[31:16] : wdata[15:0];
                    sram_ub_n  <= (be[1:0] == 2'b00) ? !be[3] : !be[1];
                    sram_lb_n  <= (be[1:0] == 2'b00) ? !be[2] : !be[0];
                    sram_dq_oe <= 1'b1;
                    state    <= S_WRITE;
                end
            end
        end

        S_READ: begin
            if (rd_left != 9'd0) begin
                sram_a  <= rd_word;
                iss_v   <= 1'b1;
                iss_hi  <= rd_word[0];
                rd_word <= {rd_word[ADDR_BITS-1:3], rd_word[2:0] + 3'd1};
                rd_left <= rd_left - 9'd1;
            end else begin
                // Keep OE# low until the last half has been captured.
                state <= S_IDLE;
            end
        end

        S_WRITE: begin
            if (!wr_phase) begin
                wr_phase     <= 1'b1;
            end else if (!wr_hi && wr_be[3:2] != 2'b00) begin
                // Low half done; start the high half.
                wr_hi      <= 1'b1;
                wr_phase   <= 1'b0;
                sram_a     <= wr_word_hi;     // (sram_a is never read back, so it can sit in the IOBs)
                sram_dq_o  <= wr_data[31:16];
                sram_ub_n  <= !wr_be[3];
                sram_lb_n  <= !wr_be[2];
            end else if (valid && ready) begin
                wr_data  <= wdata;
                wr_be    <= be;
                wr_hi    <= (be[1:0] == 2'b00);
                wr_word_hi <= {req_word[ADDR_BITS-1:1], 1'b1};
                wr_phase <= 1'b0;
                sram_a     <= (be[1:0] == 2'b00) ? req_word + 1'b1 : req_word;
                sram_dq_o  <= (be[1:0] == 2'b00) ? wdata[31:16] : wdata[15:0];
                sram_ub_n  <= (be[1:0] == 2'b00) ? !be[3] : !be[1];
                sram_lb_n  <= (be[1:0] == 2'b00) ? !be[2] : !be[0];
                sram_dq_oe <= 1'b1;
            end else begin
                sram_dq_oe <= 1'b0;
                sram_ub_n  <= 1'b1;
                sram_lb_n  <= 1'b1;
                state      <= S_IDLE;
            end
        end

        default: state <= S_IDLE;
        endcase
    end
end

endmodule
