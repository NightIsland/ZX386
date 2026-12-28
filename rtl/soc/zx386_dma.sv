// ZX386: the part of a PC's 8237 DMA controller that sound cards use.
//
// Ports 00-0F (first 8237: channels 0-3) and 80-8F (page registers). Only
// channel 1 transfers anything (the Sound Blaster's 8-bit channel, memory to
// device: "read" transfers, single or auto-initialise, address up or down).
// The other channels' registers can be written and read back, so programs
// that set them up (the BIOS for the floppy) see a plausible 8237.
//
// Channel 1 transfer: the device holds dreq; the controller reads the byte at
// page:address from memory through the arbiter's DMA port and pulses dack
// with it (tc set on the last byte of the count), then steps the address and
// count. A masked channel or a mode other than "read" transfers nothing.
module zx386_dma (
    input  logic        clk,
    input  logic        reset,

    input  logic        io_cs,          // 00-0F
    input  logic        page_cs,        // 80-8F
    input  logic  [3:0] io_address,
    input  logic        io_read,
    input  logic        io_write,
    input  logic  [7:0] io_writedata,
    output logic  [7:0] io_readdata,

    // channel 1
    input  logic        dreq1,
    output logic        dack1,          // one clock: ddata valid
    output logic  [7:0] ddata,
    output logic        tc1,            // with dack1: the last byte of the count

    // memory reads (to zx386_memarb): hold req until ack (rdata valid)
    output logic        m_req,
    output logic [23:2] m_addr,
    input  logic        m_ack,
    input  logic [31:0] m_rdata
);

logic        ff;                        // byte flip-flop
logic [15:0] base_a [4], cur_a [4], base_c [4], cur_c [4];
logic  [5:0] mode [4];                  // mode register bits 7:2
logic  [3:0] mask;
logic  [3:0] tc_st;                     // status: terminal count reached
logic  [7:0] page [4];                  // 87h, 83h, 81h, 82h for channels 0-3
logic  [7:0] scratch;                   // other page register ports (read back)
logic  [1:0] busy;                      // 0 idle, 1 reading memory
logic  [1:0] boff;

wire wr  = io_cs && io_write;
wire rd  = io_cs && io_read;
wire pwr = page_cs && io_write;
wire prd = page_cs && io_read;
wire [1:0] ch = io_address[2:1];

function automatic [1:0] page_ch(input [3:0] a);
    case (a)
    4'h7: page_ch = 2'd0;
    4'h3: page_ch = 2'd1;
    4'h1: page_ch = 2'd2;
    default: page_ch = 2'd3;            // 82h
    endcase
endfunction
wire is_page = io_address == 4'h7 || io_address == 4'h3 || io_address == 4'h1 || io_address == 4'h2;

// channel 1 can transfer: unmasked, "read" (memory to device)
wire ch1_go = dreq1 && !mask[1] && mode[1][1:0] == 2'b10;

always_ff @(posedge clk) begin
    dack1 <= 1'b0;
    tc1   <= 1'b0;
    if (reset) begin
        ff <= 1'b0; mask <= 4'hF; tc_st <= '0; busy <= '0; m_req <= 1'b0;
        io_readdata <= 8'hFF; scratch <= 8'hFF;
        for (int i = 0; i < 4; i++) begin
            base_a[i] <= '0; cur_a[i] <= '0; base_c[i] <= '0; cur_c[i] <= '0;
            mode[i] <= '0; page[i] <= '0;
        end
    end else begin
        // ------------------------------------------------ CPU writes
        if (wr) begin
            if (!io_address[3]) begin
                // 0-7: address (even) and count (odd) of channel io_address[2:1]
                ff <= !ff;
                if (!io_address[0]) begin
                    if (!ff) begin base_a[ch][7:0] <= io_writedata; cur_a[ch][7:0] <= io_writedata; end
                    else     begin base_a[ch][15:8] <= io_writedata; cur_a[ch][15:8] <= io_writedata; end
                end else begin
                    if (!ff) begin base_c[ch][7:0] <= io_writedata; cur_c[ch][7:0] <= io_writedata; end
                    else     begin base_c[ch][15:8] <= io_writedata; cur_c[ch][15:8] <= io_writedata; end
                end
            end else begin
                case (io_address[2:0])
                3'd2: mask[io_writedata[1:0]] <= io_writedata[2];       // 0Ah single mask
                3'd3: mode[io_writedata[1:0]] <= io_writedata[7:2];     // 0Bh mode
                3'd4: ff <= 1'b0;                                       // 0Ch clear flip-flop
                3'd5: begin ff <= 1'b0; mask <= 4'hF; tc_st <= '0; end  // 0Dh master clear
                3'd6: mask <= 4'h0;                                     // 0Eh clear masks
                3'd7: mask <= io_writedata[3:0];                        // 0Fh all masks
                default: ;                                              // 08h command, 09h request
                endcase
            end
        end
        if (pwr) begin
            if (is_page) page[page_ch(io_address)] <= io_writedata;
            else scratch <= io_writedata;
        end
        // ------------------------------------------------ CPU reads
        if (rd) begin
            if (!io_address[3]) begin
                ff <= !ff;
                io_readdata <= !io_address[0] ? (ff ? cur_a[ch][15:8] : cur_a[ch][7:0])
                                              : (ff ? cur_c[ch][15:8] : cur_c[ch][7:0]);
            end else if (io_address[2:0] == 3'd0) begin                // 08h status
                io_readdata <= {2'b00, dreq1, 1'b0, tc_st};
                tc_st <= '0;
            end else if (io_address[2:0] == 3'd7) begin
                io_readdata <= {4'hF, mask};
            end else
                io_readdata <= 8'hFF;
        end
        if (prd)
            io_readdata <= is_page ? page[page_ch(io_address)] : scratch;

        // ------------------------------------------------ channel 1 transfers
        case (busy)
        2'd0: if (ch1_go) begin
            m_req  <= 1'b1;
            m_addr <= {page[1], cur_a[1][15:2]};
            boff   <= cur_a[1][1:0];
            busy   <= 2'd1;
        end
        2'd1: if (m_ack) begin
            m_req <= 1'b0;
            ddata <= m_rdata[8 * boff +: 8];
            dack1 <= 1'b1;
            cur_a[1] <= mode[1][3] ? cur_a[1] - 16'd1 : cur_a[1] + 16'd1;   // bit 5: down
            if (cur_c[1] == 16'd0) begin
                tc1 <= 1'b1;
                tc_st[1] <= 1'b1;
                if (mode[1][2]) begin                                       // bit 4: auto-init
                    cur_a[1] <= base_a[1];
                    cur_c[1] <= base_c[1];
                end else
                    mask[1] <= 1'b1;
            end else
                cur_c[1] <= cur_c[1] - 16'd1;
            busy <= 2'd2;
        end
        default: busy <= 2'd0;          // one clock for the device to drop dreq
        endcase
    end
end

endmodule
