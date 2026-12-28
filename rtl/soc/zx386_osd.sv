// ZX386 on-screen display: a 40 x 20 character window (320 x 320 pixels,
// 8 x 16 font) drawn over the middle of the 640 x 480 picture, whatever the
// PC's video mode. The disk ROM's NMI menu (sw/sdrom) draws in it.
//
// I/O ports 0x310-0x317:
//   +0  address low     +1  address high   (sets the write pointer)
//   +2  data: write a byte at the pointer, which then moves on
//   +3  control: bit 0 show the window; writing bit 7 = 1 reboots into the
//       Next (the reboot output). Read: bit 0 shown, bit 6 the NMI button.
//   +4  config: bit 0 = 1 the PS/2 port is a keyboard (8042 keyboard
//       channel), 0 = a mouse (aux channel, the default). Read back.
// Address space: 0x000-0x7FF font (128 characters x 16 rows, top row first,
// bit 7 leftmost), 0x800-0xB1F text (40 x 20, row by row). Text bytes are
// 7-bit characters; bit 7 set shows the character inverted.
//
// The video stream (zx386_scanout's outputs, one pixel every other clock)
// passes through four clocks later, an even number so the pixel phase that
// zx386_top's clk_pix registers expect is kept.

module zx386_osd (
    input  logic        clk,
    input  logic        reset,

    input  logic        io_cs,              // registered select for 0x310-0x317
    input  logic  [2:0] io_address,
    input  logic        io_read,
    input  logic        io_write,
    input  logic  [7:0] io_writedata,
    output logic  [7:0] io_readdata,
    input  logic        nmi_button,
    output logic        reboot,
    output logic        ps2_port_kb,

    input  logic        in_ce,
    input  logic        in_de,
    input  logic        in_hs,
    input  logic        in_vs,
    input  logic  [5:0] in_r,
    input  logic  [5:0] in_g,
    input  logic  [5:0] in_b,
    input  logic        in_frame,
    output logic        out_ce,
    output logic        out_de,
    output logic        out_hs,
    output logic        out_vs,
    output logic  [5:0] out_r,
    output logic  [5:0] out_g,
    output logic  [5:0] out_b,
    output logic        out_frame
);

localparam int X0 = 160, Y0 = 80;           // window corner in the 640 x 480 frame

// ---------------------------------------------------------------- registers
logic [11:0] ptr;
logic        shown;
logic [7:0]  font [2048];
logic [7:0]  text [1024];

always_ff @(posedge clk) begin
    if (reset) begin
        ptr <= '0; shown <= 1'b0; reboot <= 1'b0; io_readdata <= 8'hFF;
        ps2_port_kb <= 1'b0;
    end else begin
        if (io_cs && io_write && io_address[2])
            ps2_port_kb <= io_writedata[0];
        else if (io_cs && io_write)
            case (io_address[1:0])
            2'd0: ptr[7:0] <= io_writedata;
            2'd1: ptr[11:8] <= io_writedata[3:0];
            2'd2: ptr <= ptr + 12'd1;
            default: begin
                shown <= io_writedata[0];
                if (io_writedata[7]) reboot <= 1'b1;
            end
            endcase
        if (io_cs && io_read)
            io_readdata <= io_address[2] ? {7'd0, ps2_port_kb} :
                           (io_address[1:0] == 2'd3) ? {1'b0, nmi_button, 5'd0, shown} :
                           (io_address[1:0] == 2'd0) ? ptr[7:0] :
                           (io_address[1:0] == 2'd1) ? {4'd0, ptr[11:8]} : 8'hFF;
    end
end

wire wr_data = io_cs && io_write && io_address == 3'd2;
always_ff @(posedge clk) if (wr_data && !ptr[11]) font[ptr[10:0]] <= io_writedata;
always_ff @(posedge clk) if (wr_data && ptr[11]) text[ptr[9:0]] <= io_writedata;

// ---------------------------------------------------------------- position
logic [9:0] xc, yc;
logic       de_q;
wire  [9:0] x = in_frame ? 10'd0 : xc;
wire  [9:0] y = in_frame ? 10'd0 : yc;

always_ff @(posedge clk) begin
    if (reset) begin
        xc <= '0; yc <= '0; de_q <= 1'b0;
    end else if (in_ce) begin
        de_q <= in_de;
        if (in_de) begin
            xc <= x + 10'd1; yc <= y;
        end else if (de_q) begin
            xc <= '0; yc <= yc + 10'd1;
        end
    end
end

wire [9:0] wx = x - 10'(X0);
wire [9:0] wy = y - 10'(Y0);
wire       inwin = shown && x >= 10'(X0) && x < 10'(X0 + 320) && y >= 10'(Y0) && y < 10'(Y0 + 320);
wire [9:0] taddr = {wy[8:4], 5'd0} + {2'd0, wy[8:4], 3'd0} + {4'd0, wx[8:3]};

// ---------------------------------------------------------------- pipeline
// clock A (in_ce): latch the pixel, read its character
// clock B: read the font row
// clock C (next in_ce): mix; clock D: output register
logic [21:0] s1;                            // de hs vs frame r g b
logic        s1_win;
logic [2:0]  s1_bit;
logic [3:0]  s1_row;
logic [7:0]  ch;
logic        inv;
logic [7:0]  fq;
logic [7:0]  ch_q;
logic        ce_b, ce_c;

always_ff @(posedge clk) begin
    ce_b <= in_ce;
    ce_c <= ce_b;
    if (in_ce) begin
        s1 <= {in_de, in_hs, in_vs, in_frame, in_r, in_g, in_b};
        s1_win <= inwin;
        s1_bit <= wx[2:0];
        s1_row <= wy[3:0];
        ch_q <= text[taddr];
    end
    if (ce_b) begin
        inv <= ch_q[7];
        fq <= font[{ch_q[6:0], s1_row}];
    end
end

logic        m_ce, m_de, m_hs, m_vs, m_fr;
logic [17:0] m_rgb;
always_ff @(posedge clk) begin
    m_ce <= in_ce;
    if (in_ce) begin
        {m_de, m_hs, m_vs, m_fr} <= s1[21:18];
        if (s1_win)
            m_rgb <= (fq[3'd7 - s1_bit] ^ inv) ? {6'd63, 6'd63, 6'd63} : {6'd0, 6'd8, 6'd24};
        else
            m_rgb <= s1[17:0];
    end
    out_ce <= m_ce;
    out_de <= m_de; out_hs <= m_hs; out_vs <= m_vs; out_frame <= m_fr;
    {out_r, out_g, out_b} <= m_rgb;
end

endmodule
