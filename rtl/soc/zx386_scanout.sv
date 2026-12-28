// ZX386 VGA scanout: fixed-timing 25 MHz output fed by vga.v's on-demand
// scanline renderer (ONDEMAND_SCANOUT=1, vga_lores=1).
//
// vga.v renders one logical line per request (scanline_req_valid / _y /
// _frame_start) and emits its pixels on vga_ce && vga_blank_n, at whatever
// speed its plane reads allow. Pixels go into one of two line buffers (bank =
// logical line bit 0); the output side reads the line it is showing while the
// renderer fills the next one.
//
// Output timing (one pixel every other clock at 50 MHz):
//   logical height H <= 240 -> each line shown twice
//   shown lines <= 400 -> 640x400 in 800x449 (about 70 Hz, VGA text timing),
//                         or with FORCE_480 centred in 640x480 (40 black lines
//                         above and below), since HDMI sinks expect 480p
//   otherwise          -> 640x480 in 800x525 (about 60 Hz)
//   logical width W <= 360 -> each pixel shown twice
// The mode is latched at the start of each frame. Lines are left aligned;
// anything past the logical size is black.
module zx386_scanout #(
    parameter bit FORCE_480 = 1'b0       // always send 800x525 frames
) (
    input              clk,
    input              reset,

    // vga.v on-demand interface
    output reg         sl_req,
    input              sl_ready,
    output reg         sl_frame_start,
    output reg  [10:0] sl_y,
    input       [10:0] sl_width,
    input       [10:0] sl_height,
    input              sl_done,
    input              pix_ce,          // vga.v vga_ce
    input              pix_blank_n,     // vga.v vga_blank_n
    input        [7:0] pix_r,
    input        [7:0] pix_g,
    input        [7:0] pix_b,

    // Display output (registered)
    output reg         out_ce,          // one clock in two: a new pixel
    output reg         out_de,
    output reg         out_hsync,
    output reg         out_vsync,
    output reg   [5:0] out_r,           // 6 bits per colour, as the VGA DAC
    output reg   [5:0] out_g,
    output reg   [5:0] out_b,
    output reg         out_frame        // pulses at the first pixel of a frame
);

// ---------------------------------------------------------------- timing
localparam [9:0] H_ACTIVE = 10'd640, H_SS = 10'd656, H_SE = 10'd752, H_TOTAL = 10'd800;

reg        phase;                       // 25 MHz pixel enable
reg  [9:0] hc;
reg  [9:0] vc;

// latched per frame
reg        m480;                        // 480-line timing
reg        rowdbl, pixdbl;
reg [10:0] lh;                          // logical height in this frame
reg [10:0] lw;

wire       tall     = m480 || FORCE_480;    // 525-line frame
wire [9:0] v_active = m480 ? 10'd480 : 10'd400;   // picture lines
wire [9:0] v_frame  = tall ? 10'd480 : 10'd400;   // lines with DE
wire [9:0] v_ss     = tall ? 10'd490 : 10'd412;
wire [9:0] v_se     = tall ? 10'd492 : 10'd414;
wire [9:0] v_total  = tall ? 10'd525 : 10'd449;
wire [9:0] v_off    = (tall && !m480) ? 10'd40 : 10'd0;   // top border
wire [9:0] vy       = vc - v_off;           // picture line (wraps above it)

wire       line_end  = phase && hc == H_TOTAL - 1;
wire       frame_end = line_end && vc == v_total - 1;

// Pick the next frame's mode from the renderer's current logical size.
wire [10:0] nh      = (sl_height == 11'd0) ? 11'd400 : sl_height;
wire        n_rdbl  = nh <= 11'd240;
wire [11:0] n_shown = n_rdbl ? {nh, 1'b0} : {1'b0, nh};

always @(posedge clk) begin
    if (reset) begin
        phase <= 1'b0; hc <= 10'd0; vc <= 10'd0;
        m480 <= 1'b0; rowdbl <= 1'b0; pixdbl <= 1'b0;
        lh <= 11'd400; lw <= 11'd640;
    end else begin
        phase <= ~phase;
        if (phase) begin
            if (line_end) begin
                hc <= 10'd0;
                if (frame_end) begin
                    vc     <= 10'd0;
                    m480   <= n_shown > 12'd400;
                    rowdbl <= n_rdbl;
                    pixdbl <= sl_width <= 11'd360;
                    lh     <= nh;
                    lw     <= sl_width;
                end else
                    vc <= vc + 1'b1;
            end else
                hc <= hc + 1'b1;
        end
    end
end

// Logical line on the current output line (valid while vc < v_active)
wire        v_vis = vy < v_active;
wire [10:0] src   = rowdbl ? {2'b0, vy[9:1]} : {1'b0, vy};
wire        src_ok = v_vis && src < lh;

// ---------------------------------------------------------------- line buffers
// 2 x 1024 x 18 bits (one BRAM36); address = {bank, x}
reg [17:0] lbuf [0:2047];
reg [17:0] lb_q;

reg  [10:0] wx;                         // write position in the current line
reg         wbank;
reg   [9:0] woff [0:1];                 // extra leading pixels the renderer emitted

always @(posedge clk)
    if (pix_ce && pix_blank_n && !wx[10])
        lbuf[{wbank, wx[9:0]}] <= {pix_r[7:2], pix_g[7:2], pix_b[7:2]};

wire [10:0] rx_raw = pixdbl ? {2'b0, hc[9:1]} : {1'b0, hc};
wire [10:0] rx     = rx_raw + {1'b0, woff[src[0]]};
always @(posedge clk) lb_q <= lbuf[{src[0], rx[9:0]}];

// ---------------------------------------------------------------- renderer requests
// Logical line nl goes into bank nl[0]. During vertical blanking nothing is
// shown, so lines 0 and 1 are rendered there; after that line nl is rendered
// while line nl-1 is on screen (its bank is free).
reg  [10:0] nl;
reg         busy;
reg         restart;
reg  [14:0] wdog;                       // a lost request must not stop the display
wire        vblank_start = line_end && vy == v_active - 1'b1;   // end of the picture

wire may_render = (nl < lh) && (v_vis ? (src_ok && nl <= src + 1'b1) : (nl <= 11'd1));

always @(posedge clk) begin
    if (reset) begin
        sl_req <= 1'b0; sl_frame_start <= 1'b0; sl_y <= 11'd0;
        nl <= 11'd0; busy <= 1'b0; restart <= 1'b1; wx <= 11'd0; wbank <= 1'b0;
        woff[0] <= 10'd0; woff[1] <= 10'd0;
    end else begin
        sl_req <= 1'b0;
        if (vblank_start) restart <= 1'b1;
        wdog <= busy ? wdog + 1'b1 : 15'd0;
        if (busy) begin
            if (&wdog) busy <= 1'b0;
            if (pix_ce && pix_blank_n && !wx[10]) wx <= wx + 1'b1;
            if (sl_done) begin
                busy <= 1'b0;
                woff[wbank] <= (wx > lw) ? (wx[9:0] - lw[9:0]) : 10'd0;
                nl <= nl + 1'b1;
            end
        end else if (restart) begin
            if (!vblank_start) restart <= 1'b0;
            nl <= 11'd0;
        end else if (!sl_req && sl_ready && may_render) begin
            sl_req         <= 1'b1;
            sl_frame_start <= nl == 11'd0;
            sl_y           <= nl;
            wbank          <= nl[0];
            wx             <= 11'd0;
            busy           <= 1'b1;
        end
    end
end

// ---------------------------------------------------------------- output
// lb_q is one clock behind rx; register the rest of the pixel to match.
reg       de_d, hs_d, vs_d, ok_d, fr_d;
always @(posedge clk) begin
    de_d <= (hc < H_ACTIVE) && (vc < v_frame);
    ok_d <= src_ok && rx_raw < lw;
    hs_d <= !(hc >= H_SS && hc < H_SE);                       // negative
    vs_d <= tall ? !(vc >= v_ss && vc < v_se) : (vc >= v_ss && vc < v_se);
    fr_d <= hc == 10'd0 && vc == 10'd0;
    out_ce    <= phase;
    if (phase) begin
        out_de    <= de_d;
        out_hsync <= hs_d;
        out_vsync <= vs_d;
        out_frame <= fr_d;
        {out_r, out_g, out_b} <= (de_d && ok_d) ? lb_q : 18'h0;
    end else
        out_frame <= 1'b0;
end

endmodule
