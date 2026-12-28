// ZX386: Sound Blaster 2.0 style DSP (digital sound only; FM is separate).
//
// Ports 220-22F (io_address = port[3:0]), IRQ 7, 8-bit DMA on channel 1.
//   226 write: bit 0 = 1 then 0 resets the DSP; AAh is then ready to read
//   22A read : DSP data
//   22C write: command / argument; read: bit 7 = 0 (always ready to take one)
//   22E read : bit 7 = data ready to read; the read also acknowledges the IRQ
//
// DSP version 2.01. Commands:
//   10 dd     direct 8-bit output
//   14 ll hh  single-cycle 8-bit DMA output, ll:hh+1 bytes, IRQ at the end
//   1C        auto-initialise 8-bit DMA output (block size from 48), IRQ per block
//   16/17/74-77, 1F/7D/7F  ADPCM: the bytes are fetched at the right rate and
//             IRQs come on time, but play as silence (no ADPCM decoder)
//   24 ll hh  8-bit DMA input: timed like output (IRQ at the end), no data
//   2C        auto-initialise input: as 24, per block
//   40 tc     time constant: sample period (256-tc) us
//   48 ll hh  block size for 1C/2C/90/91
//   80 ll hh  silence: IRQ after ll:hh+1 sample periods
//   90 / 91   high-speed auto / single-cycle output (90 ignores commands until reset)
//   D0 / D4   pause / continue DMA      D1 / D3  speaker on / off   D8 speaker status
//   DA        stop auto-initialise after this block
//   E0 dd     returns ~dd   E1 version (02 01)   E4 dd / E8 test register   F2 IRQ
//   20 / 28 / 2C...  input: returns 80h (silence)
// Unknown commands are ignored (their argument bytes are taken as commands).
module zx386_sb #(
    parameter integer CLK_PER_US = 50
) (
    input  logic        clk,
    input  logic        reset,

    input  logic        io_cs,          // 220-22F
    input  logic  [3:0] io_address,
    input  logic        io_read,
    input  logic        io_write,
    input  logic  [7:0] io_writedata,
    output logic  [7:0] io_readdata,

    output logic        irq,            // to IRQ 7 (held until 22E is read)

    output logic        dreq,           // DMA channel 1
    input  logic        dack,
    input  logic  [7:0] ddata,

    output logic signed [15:0] sample   // DAC output (0 when the speaker is off)
);

// ---------------------------------------------------------------- registers
logic  [7:0] cmd;                   // command waiting for arguments
logic  [1:0] need;                  // argument bytes still to come
logic  [7:0] arg0;
logic        have_cmd;

logic  [7:0] q0, q1;                // output queue (2 bytes)
logic  [1:0] qn;
logic  [7:0] last_rd;

logic  [7:0] tc;                    // time constant
logic [15:0] blksize;
logic  [7:0] test_reg;
logic  [7:0] dac;
logic        spk;

logic        rst_bit;
logic  [7:0] rst_cnt;               // counts down to the AAh after a reset

// DMA play state
logic        run, autoi, paused, hs, exit_auto, silent, nodata, adpcm;
logic [15:0] cnt;                   // bytes (or periods) left - 1
logic  [1:0] mult;                  // periods per byte - 1 (ADPCM)
logic  [1:0] sub;                   // periods into the current byte
logic [13:0] per_cnt;
logic        want;                  // a byte is due

logic [13:0] period;                // (256-tc) us in clocks
always_ff @(posedge clk) period <= ({6'd0, ~tc} + 14'd1) * CLK_PER_US[7:0];

wire wr = io_cs && io_write;
wire rd = io_cs && io_read;

function automatic [1:0] nargs(input [7:0] c);
    case (c)
    8'h10, 8'h38, 8'h40, 8'hE0, 8'hE2, 8'hE4: nargs = 2'd1;
    8'h14, 8'h16, 8'h17, 8'h24, 8'h41, 8'h42, 8'h48, 8'h74, 8'h75,
    8'h76, 8'h77, 8'h80: nargs = 2'd2;
    default: nargs = 2'd0;
    endcase
endfunction

task automatic push(input [7:0] b);
    // only used for one byte at a time (E1 pushes two in a row via q1)
    if (qn == 2'd0) begin q0 <= b; qn <= 2'd1; end
    else if (qn == 2'd1) begin q1 <= b; qn <= 2'd2; end
endtask

// start a transfer of len+1 bytes
task automatic start(input [15:0] len, input a, input s, input [1:0] m, input in_mode);
    run <= 1'b1; autoi <= a; silent <= s; mult <= m; sub <= 2'd0;
    cnt <= len; paused <= 1'b0; exit_auto <= 1'b0; want <= 1'b0;
    nodata <= in_mode;              // input, or "80" silence: no DMA bytes
    adpcm <= m != 2'd0;
    per_cnt <= period;
endtask

// ---------------------------------------------------------------- main
always_ff @(posedge clk) begin
    if (reset) begin
        have_cmd <= 1'b0; need <= '0; qn <= '0; q0 <= '0; q1 <= '0; last_rd <= 8'hFF;
        tc <= 8'd0; blksize <= 16'd0; test_reg <= 8'd0; dac <= 8'h80; spk <= 1'b0;
        rst_bit <= 1'b0; rst_cnt <= 8'd0; irq <= 1'b0; dreq <= 1'b0;
        run <= 1'b0; autoi <= 1'b0; paused <= 1'b0; hs <= 1'b0; exit_auto <= 1'b0;
        silent <= 1'b0; nodata <= 1'b0; adpcm <= 1'b0;
        cnt <= '0; mult <= '0; sub <= '0; per_cnt <= '0; want <= 1'b0;
        io_readdata <= 8'hFF; cmd <= '0; arg0 <= '0;
    end else begin
        // -------------------------------------------- reset port and AAh
        if (rst_cnt != 8'd0) begin
            rst_cnt <= rst_cnt - 8'd1;
            if (rst_cnt == 8'd1) begin q0 <= 8'hAA; qn <= 2'd1; end
        end

        // -------------------------------------------- reads
        if (rd) begin
            case (io_address)
            4'hA: begin
                if (qn != 2'd0) begin
                    io_readdata <= q0; last_rd <= q0;
                    q0 <= q1; qn <= qn - 2'd1;
                end else
                    io_readdata <= last_rd;
            end
            4'hC: io_readdata <= 8'h7F;
            4'hE: begin io_readdata <= {qn != 2'd0, 7'h7F}; irq <= 1'b0; end
            default: io_readdata <= 8'hFF;
            endcase
        end

        // -------------------------------------------- sample clock and DMA
        if (run && !paused) begin
            if (per_cnt <= 14'd1) begin
                per_cnt <= period;
                if (sub != mult) sub <= sub + 2'd1;
                else begin sub <= 2'd0; want <= 1'b1; end
            end else
                per_cnt <= per_cnt - 14'd1;
        end
        if (want && !dreq) begin
            if (nodata) begin
                want <= 1'b0;
                // count the byte without a DMA cycle
                if (cnt == 16'd0) begin
                    irq <= 1'b1;
                    if (autoi && !exit_auto) cnt <= blksize;
                    else begin run <= 1'b0; hs <= 1'b0; end
                end else cnt <= cnt - 16'd1;
            end else
                dreq <= 1'b1;
        end
        if (dack) begin
            dreq <= 1'b0;
            want <= 1'b0;
            if (!adpcm && !silent) dac <= ddata;
            if (cnt == 16'd0) begin
                irq <= 1'b1;
                if (autoi && !exit_auto) cnt <= blksize;
                else begin run <= 1'b0; hs <= 1'b0; end
            end else
                cnt <= cnt - 16'd1;
        end

        // -------------------------------------------- writes
        if (wr && io_address == 4'h6) begin
            rst_bit <= io_writedata[0];
            if (io_writedata[0]) begin
                run <= 1'b0; hs <= 1'b0; dreq <= 1'b0; want <= 1'b0;
                have_cmd <= 1'b0; qn <= '0; irq <= 1'b0; spk <= 1'b0; dac <= 8'h80;
            end else if (rst_bit)
                rst_cnt <= 8'd200;      // ~4 us
        end

        if (wr && io_address == 4'hC && !hs) begin
            if (have_cmd) begin
                if (need == 2'd2) begin arg0 <= io_writedata; need <= 2'd1; end
                else begin
                    have_cmd <= 1'b0; need <= 2'd0;
                    case (cmd)
                    8'h10: dac <= io_writedata;
                    8'h40: tc <= io_writedata;
                    8'hE0: push(~io_writedata);
                    8'hE4: test_reg <= io_writedata;
                    8'h14: start({io_writedata, arg0}, 1'b0, 1'b0, 2'd0, 1'b0);
                    8'h16, 8'h17: start({io_writedata, arg0}, 1'b0, 1'b0, 2'd3, 1'b0);
                    8'h74, 8'h75: start({io_writedata, arg0}, 1'b0, 1'b0, 2'd1, 1'b0);
                    8'h76, 8'h77: start({io_writedata, arg0}, 1'b0, 1'b0, 2'd2, 1'b0);
                    8'h24: start({io_writedata, arg0}, 1'b0, 1'b0, 2'd0, 1'b1);
                    8'h80: start({io_writedata, arg0}, 1'b0, 1'b1, 2'd0, 1'b1);
                    8'h48: blksize <= {io_writedata, arg0};
                    default: ;          // 38 MIDI, 41/42, E2
                    endcase
                end
            end else begin
                case (io_writedata)
                8'h1C: start(blksize, 1'b1, 1'b0, 2'd0, 1'b0);
                8'h1F: start(blksize, 1'b1, 1'b0, 2'd3, 1'b0);
                8'h7D: start(blksize, 1'b1, 1'b0, 2'd1, 1'b0);
                8'h7F: start(blksize, 1'b1, 1'b0, 2'd2, 1'b0);
                8'h2C: start(blksize, 1'b1, 1'b0, 2'd0, 1'b1);
                8'h90: begin start(blksize, 1'b1, 1'b0, 2'd0, 1'b0); hs <= 1'b1; end
                8'h91: begin start(blksize, 1'b0, 1'b0, 2'd0, 1'b0); hs <= 1'b1; end
                8'hD0: paused <= 1'b1;
                8'hD4: paused <= 1'b0;
                8'hD1: spk <= 1'b1;
                8'hD3: spk <= 1'b0;
                8'hD8: push(spk ? 8'hFF : 8'h00);
                8'hDA: exit_auto <= 1'b1;
                8'hE1: begin q0 <= 8'h02; q1 <= 8'h01; qn <= 2'd2; end
                8'hE8: push(test_reg);
                8'hF2: irq <= 1'b1;
                8'h20: push(8'h80);
                default: begin
                    if (nargs(io_writedata) != 2'd0) begin
                        have_cmd <= 1'b1;
                        cmd <= io_writedata;
                        need <= nargs(io_writedata);
                    end
                end
                endcase
            end
        end
    end
end

wire signed [15:0] dac_s = $signed({~dac[7], dac[6:0], 8'd0});
assign sample = spk ? (dac_s >>> 1) : 16'sd0;

endmodule
