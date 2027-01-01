// HDMI transmitter, TMDS symbol side: 640x480 picture plus 48 kHz sound.
// A smaller version of D32Next's hdmi_tx.v (same author, GPLv3, tested on a
// KS3) for ZX386's 800-clock lines and mono sound. The 10:1 serialisers are in
// zx386_top.sv. Written from the DVI 1.0 / HDMI 1.3 / CEA-861 / IEC 60958-3
// descriptions; checked by sim/hdmi.
//
// In (clk = 25 MHz pixel clock): 6-bit RGB, de, active-low syncs, signed PCM.
// Out: one 10-bit TMDS symbol per channel per clk, bit 0 sent first
// (tmds0 = blue + syncs + packet headers, tmds1 = green, tmds2 = red).
// Everything goes through a 10-clk delay, the look-ahead that places the video
// preamble and guard band before de.
//
// Periods, by position hp = clks since the output HSYNC fall (de rises at
// hp 144, falls at 784, and the line ends at 800):
//   hp 22..29  data island preamble (CTL0..3 = 1,0,1,0)
//   hp 30,31   leading guard band
//   hp 32..95  two 32-clk packets: 0 = audio samples (or null), 1 = ACR /
//              AVI InfoFrame / Audio InfoFrame / null
//   hp 96,97   trailing guard band
//   hp 134..141 video preamble (CTL0..3 = 1,0,0,0), 142,143 video guard band
// Every other blanking clk is a control period.
//
// Packets (HDMI 1.3 5.3): 24-bit header + BCH parity on channel 0 bit 2, one
// bit per clk; four 56-bit subpackets + BCH parity, two bits per clk each (even
// bit on channel 1, odd bit on channel 2, subpacket k on bit k). Channel 0
// bit 3 is 0 on the first clk of each packet. BCH generator
// x^8 + x^7 + x^6 + 1, data in transmission order, then the parity.
//
// Sound: a sample every 128 * CTS / N clks, i.e. 128 * fs * CTS = f_pix * N.
// N = 6144, CTS = 25000 gives exactly 48 kHz at 25 MHz: 1.536 samples per line,
// so never more than two per packet. The sample goes to both channels, as
// 16 bits at the top of 24. IEC 60958 channel status: consumer, PCM, 48 kHz.
// AVI InfoFrame: RGB, 4:3, underscan, full range, VIC 1 (640x480p60). InfoFrames go out
// once per frame, ACR every 31 lines (about 1000 per second).
module zx386_hdmi #(
    parameter [19:0] N   = 20'd6144,
    parameter [19:0] CTS = 20'd25000
) (
    input             clk,
    input       [5:0] r, g, b,
    input             de,
    input             hs_n,
    input             vs_n,
    input      [15:0] audio,
    output reg  [9:0] tmds0,
    output reg  [9:0] tmds1,
    output reg  [9:0] tmds2
);

// ---------------------------------------------------------------- coding
function automatic [9:0] ctl_code(input [1:0] c);    // {C1, C0}
    case (c)
    2'b00:   ctl_code = 10'b1101010100;
    2'b01:   ctl_code = 10'b0010101011;
    2'b10:   ctl_code = 10'b0101010100;
    default: ctl_code = 10'b1010101011;
    endcase
endfunction

function automatic [9:0] terc4(input [3:0] d);
    case (d)
    4'h0: terc4 = 10'b1010011100;  4'h1: terc4 = 10'b1001100011;
    4'h2: terc4 = 10'b1011100100;  4'h3: terc4 = 10'b1011100010;
    4'h4: terc4 = 10'b0101110001;  4'h5: terc4 = 10'b0100011110;
    4'h6: terc4 = 10'b0110001110;  4'h7: terc4 = 10'b0100111100;
    4'h8: terc4 = 10'b1011001100;  4'h9: terc4 = 10'b0100111001;
    4'ha: terc4 = 10'b0110011100;  4'hb: terc4 = 10'b1011000110;
    4'hc: terc4 = 10'b1010001110;  4'hd: terc4 = 10'b1001110001;
    4'he: terc4 = 10'b0101100011;  default: terc4 = 10'b1011000011;
    endcase
endfunction

localparam [9:0] GB_A = 10'b1011001100,     // video guard band, channels 0 and 2
                 GB_B = 10'b0100110011;     // video channel 1; island channels 1 and 2

// one bit into the right-shifting BCH register
function automatic [7:0] bch(input [7:0] e, input d);
    bch = {1'b0, e[7:1]} ^ ({8{e[0] ^ d}} & 8'h83);
endfunction

// ---------------------------------------------------------------- delay line
localparam integer DL = 10;
reg [20:0] dl [0:DL-1];                     // {de, hs_n, vs_n, r, g, b}
integer k;
always @(posedge clk) begin
    dl[0] <= {de, hs_n, vs_n, r, g, b};
    for (k = 1; k < DL; k = k + 1) dl[k] <= dl[k-1];
end
wire       de_o = dl[DL-1][20], hs_o = dl[DL-1][19], vs_o = dl[DL-1][18];
wire [5:0] r_o  = dl[DL-1][17:12], g_o = dl[DL-1][11:6], b_o = dl[DL-1][5:0];
wire       de_p2   = dl[DL-3][20];          // de two clks ahead of the output
wire       vid_gb  = !de_o && de_p2;
wire       vid_pre = !de_o && !de_p2 && de; // the input is ten clks ahead

// position in the output line: 0 on the first clk with HSYNC low
reg [9:0] hp = 10'h3FF;
reg       vs_q = 1'b1;
wire      vs_fall = vs_q && !vs_o;
always @(posedge clk) begin
    vs_q <= vs_o;
    if (hs_o && !dl[DL-2][19]) hp <= 10'd0;
    else if (!(&hp))           hp <= hp + 10'd1;
end
wire       di_pre = hp >= 10'd22 && hp < 10'd30;
wire       di_gb  = hp[9:1] == 9'd15 || hp[9:1] == 9'd48;
wire       di_dat = hp >= 10'd32 && hp < 10'd96;
wire [4:0] pc     = hp[4:0];                // clk within the packet
wire       load0  = hp == 10'd31;           // load the packet that starts next clk
wire       load1  = hp == 10'd63;

// ---------------------------------------------------------------- samples
localparam [26:0] ACC_MOD = {CTS, 7'd0};
reg  [26:0] acc = 27'd0;
wire [27:0] acc_n  = {1'b0, acc} + {8'd0, N};
wire        a_tick = acc_n >= {1'b0, ACC_MOD};

// Up to two waiting samples: {block start, channel status bit, sample}
reg  [17:0] aq0 = 18'd0, aq1 = 18'd0;
reg  [1:0]  aq_n = 2'd0;
reg  [7:0]  a_frame = 8'd0;                 // IEC 60958 frame, 0..191
wire [17:0] a_new  = {a_frame == 8'd0, a_frame == 8'd25, audio};
wire        a_push = a_tick && (load0 || !aq_n[1]);

always @(posedge clk) begin
    acc <= a_tick ? acc_n[26:0] - ACC_MOD : acc_n[26:0];
    if (a_push) begin
        a_frame <= a_frame == 8'd191 ? 8'd0 : a_frame + 8'd1;
        if (load0 || aq_n == 2'd0) aq0 <= a_new;
        else                       aq1 <= a_new;
    end
    if (load0)       aq_n <= {1'b0, a_push};
    else if (a_push) aq_n <= aq_n + 2'd1;
end

// left and right as 24-bit words, then {Pr Cr Ur Vr Pl Cl Ul Vl}
function automatic [55:0] asub(input [17:0] s);
    reg p;
    begin
        p = ^s[16:0];
        asub = {p, s[16], 2'b00, p, s[16], 2'b00, s[15:0], 8'h00, s[15:0], 8'h00};
    end
endfunction

// ---------------------------------------------------------------- packets
localparam [7:0]  VIC    = 8'd1;
// PB1: RGB, A0 (picture shape valid), S = 2 (underscan: show every pixel). Without
// the S bits some displays crop the edges as they would for a TV picture.
localparam [7:0]  AVI_PB1 = 8'h12;
localparam [7:0]  AVI_CS = 8'h00 - (8'h82 + 8'h02 + 8'h0D + AVI_PB1 + 8'h18 + 8'h08 + VIC);
localparam [7:0]  AIF_CS = 8'h00 - (8'h84 + 8'h01 + 8'h0A + 8'h01);
localparam [55:0] ACR_SP = {N[7:0], N[15:8], 4'd0, N[19:16],
                            CTS[7:0], CTS[15:8], 4'd0, CTS[19:16], 8'h00};
// PB0 checksum, PB1 above, PB2 4:3 same as picture, PB3 full range, PB4 VIC
localparam [55:0] AVI_SP = {8'd0, 8'd0, VIC, 8'h08, 8'h18, AVI_PB1, AVI_CS};
localparam [55:0] AIF_SP = {40'd0, 8'h01, AIF_CS};   // PB1: 2 channels

reg [4:0] acr_cnt = 5'd0;
reg       avi_due = 1'b1, aif_due = 1'b1;
wire      p_acr = acr_cnt == 5'd0;
wire      p_avi = !p_acr && avi_due;
wire      p_aif = !p_acr && !avi_due && aif_due;

reg  [23:0] sh_h = 24'd0;
reg  [55:0] sh_s [0:3];
reg  [7:0]  e_h = 8'd0;
reg  [7:0]  e_s [0:3];
wire        hdr_bit = pc < 5'd24 ? sh_h[0] : e_h[0];
wire        par     = pc >= 5'd28;          // parity part of the subpackets
wire [3:0]  d1 = par ? {e_s[3][0], e_s[2][0], e_s[1][0], e_s[0][0]}
                     : {sh_s[3][0], sh_s[2][0], sh_s[1][0], sh_s[0][0]};
wire [3:0]  d2 = par ? {e_s[3][1], e_s[2][1], e_s[1][1], e_s[0][1]}
                     : {sh_s[3][1], sh_s[2][1], sh_s[1][1], sh_s[0][1]};

integer i;
always @(posedge clk) begin
    sh_h <= sh_h >> 1;
    e_h  <= pc < 5'd24 ? bch(e_h, sh_h[0]) : e_h >> 1;
    for (i = 0; i < 4; i = i + 1) begin
        sh_s[i] <= sh_s[i] >> 2;
        e_s[i]  <= par ? e_s[i] >> 2 : bch(bch(e_s[i], sh_s[i][0]), sh_s[i][1]);
    end
    if (load0 || load1) begin
        e_h <= 8'd0;
        for (i = 0; i < 4; i = i + 1) begin
            e_s[i]  <= 8'd0;
            sh_s[i] <= 56'd0;
        end
    end
    if (load0) begin
        // audio sample packet: HB0 = 2, HB1 = sample_present, HB2 = {B, 0};
        // a null packet if no sample is waiting
        sh_h <= aq_n == 2'd0 ? 24'd0
              : {2'b00, aq_n[1] & aq1[17], aq0[17], 4'd0, 6'd0, aq_n[1], 1'b1, 8'h02};
        if (aq_n != 2'd0) sh_s[0] <= asub(aq0);
        if (aq_n[1])      sh_s[1] <= asub(aq1);
    end
    if (load1) begin
        acr_cnt <= acr_cnt == 5'd30 ? 5'd0 : acr_cnt + 5'd1;
        sh_h    <= p_acr ? 24'h000001 : p_avi ? 24'h0D0282 : p_aif ? 24'h0A0184 : 24'd0;
        sh_s[0] <= p_acr ? ACR_SP : p_avi ? AVI_SP : p_aif ? AIF_SP : 56'd0;
        for (i = 1; i < 4; i = i + 1) sh_s[i] <= p_acr ? ACR_SP : 56'd0;
        if (p_avi) avi_due <= 1'b0;
        if (p_aif) aif_due <= 1'b0;
    end
    if (vs_fall) begin avi_due <= 1'b1; aif_due <= 1'b1; end
end

// ---------------------------------------------------------------- channels
// zx386_tmds makes the picture and control symbols (one register); the island
// and guard band symbols are registered beside them and chosen after.
wire [9:0] v0, v1, v2;
zx386_tmds enc_b (.clk(clk), .de(de_o), .d({b_o, b_o[5:4]}), .c({vs_o, hs_o}), .q(v0));
zx386_tmds enc_g (.clk(clk), .de(de_o), .d({g_o, g_o[5:4]}), .c({1'b0, vid_pre | di_pre}), .q(v1));
zx386_tmds enc_r (.clk(clk), .de(de_o), .d({r_o, r_o[5:4]}), .c({1'b0, di_pre}), .q(v2));

reg       sel_t0 = 1'b0, sel_t12 = 1'b0, sel_ga = 1'b0, sel_gb = 1'b0;
reg [3:0] t0 = 4'd0, t1 = 4'd0, t2 = 4'd0;
always @(posedge clk) begin
    sel_t0  <= !de_o && (di_dat || di_gb);
    sel_t12 <= !de_o && di_dat;
    sel_ga  <= vid_gb;
    sel_gb  <= !de_o && di_gb;
    t0 <= {di_gb || pc != 5'd0, di_gb || hdr_bit, vs_o, hs_o};
    t1 <= d1;
    t2 <= d2;
    tmds0 <= sel_ga ? GB_A : sel_t0 ? terc4(t0) : v0;
    tmds1 <= (sel_ga || sel_gb) ? GB_B : sel_t12 ? terc4(t1) : v1;
    tmds2 <= sel_ga ? GB_A : sel_gb ? GB_B : sel_t12 ? terc4(t2) : v2;
end

endmodule
