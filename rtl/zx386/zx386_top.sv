// ZX386 board top level for the ZX Spectrum Next Issue 5 (XC7A35T).
// Port names match constraints/zx386_issue5.xdc.
//
// The Next's core menu puts bios.rom and vgabios.rom in SRAM before starting
// the core (boards/zxnext/core.cfg); zx386_boot copies them into place.
module zx386_top #(
    parameter integer CPU_CACHE = 1,    // see zx386_system; vivado/zx386_build.tcl arguments 3 and 4
    parameter integer CPU_IREG  = 0
) (
    input         clock_50_i,
    input         btn_reset_n_i,
    input         btn_multiface_n_i,    // NMI button

    // SRAM: IS61WV204816BLL-10, 2M x 16
    output [20:0] ram_addr_o,
    inout  [15:0] ram_data_io,
    output        ram_cs_n_o,
    output        ram_oe_n_o,
    output        ram_we_n_o,
    output        ram_ub_n_o,
    output        ram_lb_n_o,

    // VGA (4 bits per colour)
    output  [3:0] rgb_r_o,
    output  [3:0] rgb_g_o,
    output  [3:0] rgb_b_o,
    output        hsync_o,
    output        vsync_o,
    output        vgaclk_o,         // ADV7125 clock (upper nibble of each colour)
    output        vgaclkn_o,        // 74ALVC574 clock (lower nibble)

    output  [3:0] hdmi_p_o,         // TMDS: [0] blue, [1] green, [2] red, [3] clock
    output  [3:0] hdmi_n_o,

    // PS/2 keyboard
    inout         ps2_clk_io,
    inout         ps2_data_io,

    // Next keyboard membrane: rows driven low one at a time (open drain)
    inout   [7:0] keyb_row_o,
    input   [6:0] keyb_col_i,

    // SD card (not used yet)
    output        sd_cs0_n_o,
    output        sd_cs1_n_o,       // KS3: the boot (internal) card
    output        sd_sclk_o,
    output        sd_mosi_o,
    input         sd_miso_i,

    // Audio: PC speaker + Sound Blaster mix, 1-bit sigma-delta (the board filters it)
    output        audioext_l_o,
    output        audioext_r_o
);

// ---------------------------------------------------------------- clock
// The 50 MHz board clock goes through an MMCM with its feedback taken from the
// clock tree (BUFG), so the clock at the flip-flops lines up with the clock at
// the pin. Without it the clock arrives 4.6 ns late, and the SRAM address pins
// switch 8.0 ns after the edge instead of 2.9 (18 Dec builds). The
// SRAM read path is one clock round trip, so this lines Vivado's checks up with
// the real budget in constraints/zx386_sram_timing.xdc.
wire clk_fb, clk_fb_bufg, clk_mmcm, mmcm_locked;
wire clk;
wire clk_pix5_mmcm, clk_pix_mmcm, clk_pix_ph_mmcm;
wire clk_pix5, clk_pix, clk_pix_ph;     // 125 MHz TMDS bit clock (DDR), 25 MHz pixel, +27 deg
wire clk_icap_mmcm, clk_icap;

MMCME2_BASE #(
    .CLKIN1_PERIOD   (20.0),
    .DIVCLK_DIVIDE   (1),
    .CLKFBOUT_MULT_F (20.0),        // VCO 1000 MHz
    .CLKOUT0_DIVIDE_F(20.0),        // 50 MHz system clock
    .CLKOUT1_DIVIDE  (8),           // 125 MHz: OSERDESE2 CLK, 250 Mb/s per TMDS lane
    .CLKOUT2_DIVIDE  (40),          // 25 MHz pixel clock (OSERDESE2 CLKDIV)
    .CLKOUT3_DIVIDE  (40),          // 25 MHz, +27 deg = +3 ns: VGA colour ODDRs
    .CLKOUT3_PHASE   (27.0),        //   (ADV7125 hold time, as D32Next / the Next core)
    .CLKOUT4_DIVIDE  (80)           // 12.5 MHz: ICAPE2 (reboot into the Next)
) u_mmcm (
    .CLKIN1  (clock_50_i),
    .CLKFBIN (clk_fb_bufg),
    .CLKFBOUT(clk_fb),
    .CLKOUT0 (clk_mmcm),
    .LOCKED  (mmcm_locked),
    .RST     (1'b0),
    .PWRDWN  (1'b0),
    .CLKOUT1 (clk_pix5_mmcm),
    .CLKOUT2 (clk_pix_mmcm),
    .CLKOUT3 (clk_pix_ph_mmcm),
    .CLKFBOUTB(), .CLKOUT0B(), .CLKOUT1B(), .CLKOUT2B(),
    .CLKOUT3B(), .CLKOUT4(clk_icap_mmcm), .CLKOUT5(), .CLKOUT6()
);

BUFG u_fb_bufg  (.I(clk_fb),   .O(clk_fb_bufg));
BUFG u_clk_bufg (.I(clk_mmcm), .O(clk));
BUFG u_pix5_bufg (.I(clk_pix5_mmcm), .O(clk_pix5));
BUFG u_pix_bufg  (.I(clk_pix_mmcm), .O(clk_pix));
BUFG u_ph_bufg   (.I(clk_pix_ph_mmcm), .O(clk_pix_ph));
BUFG u_icap_bufg (.I(clk_icap_mmcm), .O(clk_icap));

// ---------------------------------------------------------------- reset
// Held in reset until the MMCM locks, then for 65,536 clocks.
// RESET button: short press resets the PC, a long one reboots into the Next.
reg  [1:0]  lock_sync = 2'b00;
reg  [15:0] por = 16'd0;
reg         reset = 1'b1;
wire        sw_reset;
wire        btn_reset, btn_reboot, btn_nmi, sys_reboot;
zx386_buttons buttons (
    .clk         (clk),
    .btn_reset_n (btn_reset_n_i),
    .btn_nmi_n   (btn_multiface_n_i),
    .nmi         (btn_nmi),
    .reset_pulse (btn_reset),
    .reboot      (btn_reboot)
);
zx386_reboot #(.SLOT(4'd1)) reboot_next (
    .clk   (clk_icap),
    .rst   (!lock_sync[1]),
    .start (btn_reboot | sys_reboot)
);
always @(posedge clk) begin
    lock_sync <= {lock_sync[0], mmcm_locked};
    if (!lock_sync[1] || btn_reset || sw_reset) por <= 16'd0;
    else if (!(&por)) por <= por + 1'b1;
    reset <= !(&por);
end

// ---------------------------------------------------------------- boot loader
wire        boot_done, boot_found, boot_flat;
wire [31:2] ldr_addr;
wire [31:0] ldr_data, ldr_rdata;
wire        ldr_write, ldr_valid, ldr_ready, ldr_resp_valid;

// The ROMs are copied once per start of the core; later resets keep them.
reg roms_loaded = 1'b0;
always @(posedge clk)
    if (!lock_sync[1]) roms_loaded <= 1'b0;
    else if (boot_done) roms_loaded <= 1'b1;

zx386_boot boot (
    .clk            (clk),
    .reset          (reset),
    .skip           (roms_loaded),
    .boot_done      (boot_done),
    .found          (boot_found),
    .flat           (boot_flat),
    .ldr_addr       (ldr_addr),
    .ldr_data       (ldr_data),
    .ldr_write      (ldr_write),
    .ldr_valid      (ldr_valid),
    .ldr_ready      (ldr_ready),
    .ldr_rdata      (ldr_rdata),
    .ldr_resp_valid (ldr_resp_valid)
);

// ---------------------------------------------------------------- system
wire [20:0] sram_a;
wire [15:0] sram_dq_o, sram_dq_i;
wire        sram_dq_oe, sram_ce_n, sram_oe_n, sram_we_n_d1, sram_we_n_d2, sram_ub_n, sram_lb_n;
wire        kbclk_out, kbdat_out;
wire signed [15:0] audio;

// ---------------------------------------------------------------- Next keyboard
wire  [7:0] krow_n;
wire [55:0] next_keys;
zx386_membrane membrane (
    .clk    (clk),
    .rst_n  (lock_sync[1]),
    .row_n  (krow_n),
    .col_n  (keyb_col_i),
    .keys   (next_keys)
);
genvar kr;
generate for (kr = 0; kr < 8; kr = kr + 1) begin : g_krow
    assign keyb_row_o[kr] = krow_n[kr] ? 1'bz : 1'b0;
end endgenerate
wire  [5:0] vr, vg, vb;
wire        vhs, vvs, vde;

zx386_system #(
    .SYS_FREQ (50_000_000),
    .CPU_CACHE(CPU_CACHE),
    .CPU_IREG (CPU_IREG),
    .FORCE_480(1'b1)                // HDMI sinks expect 480p: 400-line modes are letterboxed
) sys (
    .clk_sys          (clk),
    .reset            (reset),
    .boot_done        (boot_done),
    .ldr_addr         (ldr_addr),
    .ldr_data         (ldr_data),
    .ldr_write        (ldr_write),
    .ldr_valid        (ldr_valid),
    .ldr_ready        (ldr_ready),
    .ldr_rdata        (ldr_rdata),
    .ldr_resp_valid   (ldr_resp_valid),
    .sram_a           (sram_a),
    .sram_dq_o        (sram_dq_o),
    .sram_dq_oe       (sram_dq_oe),
    .sram_dq_i        (sram_dq_i),
    .sram_ce_n        (sram_ce_n),
    .sram_oe_n        (sram_oe_n),
    .sram_we_n_d1     (sram_we_n_d1),
    .sram_we_n_d2     (sram_we_n_d2),
    .sram_ub_n        (sram_ub_n),
    .sram_lb_n        (sram_lb_n),
    .video_ce         (),
    .video_de         (vde),
    .video_hsync      (vhs),
    .video_vsync      (vvs),
    .video_r          (vr),
    .video_g          (vg),
    .video_b          (vb),
    .video_frame      (),
    .ps2_clk_in       (ps2_clk_io),
    .ps2_dat_in       (ps2_data_io),
    .ps2_clk_out      (kbclk_out),
    .ps2_dat_out      (kbdat_out),
    .next_keys        (next_keys),
    .nmi_button       (btn_nmi),
    .reboot_next      (sys_reboot),
    .audio_out        (audio),
    .sd_sclk          (sd_sclk_o),
    .sd_mosi          (sd_mosi_o),
    .sd_miso          (sd_miso_i),
    .sd_cs0_n         (sd_cs0_n_o),
    .sd_cs1_n         (sd_cs1_n_o),
    .software_reset   (sw_reset),
    .dbg_char         (),
    .dbg_char_valid   (),
    .dbg_cs           (),
    .dbg_eip          ()
);

sram16_pins #(
    .ADDR_BITS(21)
) pins (
    .clk          (clk),
    .sram_a       (sram_a),
    .sram_dq_o    (sram_dq_o),
    .sram_dq_oe   (sram_dq_oe),
    .sram_dq_i    (sram_dq_i),
    .sram_ce_n    (sram_ce_n),
    .sram_oe_n    (sram_oe_n),
    .sram_we_n_d1 (sram_we_n_d1),
    .sram_we_n_d2 (sram_we_n_d2),
    .sram_ub_n    (sram_ub_n),
    .sram_lb_n    (sram_lb_n),
    .SRAM_A       (ram_addr_o),
    .SRAM_DQ      (ram_data_io),
    .SRAM_CE_N    (ram_cs_n_o),
    .SRAM_OE_N    (ram_oe_n_o),
    .SRAM_WE_N    (ram_we_n_o),
    .SRAM_UB_N    (ram_ub_n_o),
    .SRAM_LB_N    (ram_lb_n_o)
);

// ---------------------------------------------------------------------------
// Video. The scanout runs in the 50 MHz domain and changes its outputs once
// every two clocks; clk_pix comes from the same MMCM (every other clk edge),
// so one register stage moves each pixel into the pixel clock domain.
reg  [5:0] p_r = 6'd0, p_g = 6'd0, p_b = 6'd0;
reg        p_de = 1'b0, p_hs = 1'b1, p_vs = 1'b1;
always @(posedge clk_pix) begin
    p_r <= vr; p_g <= vg; p_b <= vb;
    p_de <= vde; p_hs <= vhs; p_vs <= vvs;
end
wire [7:0] p_r8 = {p_r, p_r[5:4]};      // 6-bit DAC values to 8 bits
wire [7:0] p_g8 = {p_g, p_g[5:4]};
wire [7:0] p_b8 = {p_b, p_b[5:4]};

// Sound for HDMI: a one-pole low-pass (15.5 kHz) in front of the encoder's
// 48 kHz sampling, so the OPL2 and PC speaker don't fold back so much. audio
// changes on clk; clk_pix is every other edge of it, so one register is enough.
reg signed [15:0] a_in = 16'sd0;
reg signed [23:0] a_lp = 24'sd0;
always @(posedge clk_pix) begin
    a_in <= audio;
    a_lp <= a_lp + 24'(a_in) - 24'(a_lp >>> 8);
end

// HDMI: picture and sound to TMDS symbols, and four 10:1 serialisers (UG471
// OSERDESE2, DDR, master + slave; D1 is sent first).
// The serialiser wiring is D32Next's ks3_top.v, tested on a KS3.
wire [9:0] tmds [0:3];
zx386_hdmi hdmi (
    .clk   (clk_pix),
    .r     (p_r), .g (p_g), .b (p_b),
    .de    (p_de), .hs_n (p_hs), .vs_n (p_vs),
    .audio (a_lp[23:8]),
    .tmds0 (tmds[0]), .tmds1 (tmds[1]), .tmds2 (tmds[2])
);
assign tmds[3] = 10'b0000011111;

// serialiser reset: held for 16 clk_pix after the MMCM locks, released
// synchronously to CLKDIV (UG471)
reg [1:0] lk_p = 2'b00;
reg [4:0] ser_rst_cnt = 5'd0;
always @(posedge clk_pix) begin
    lk_p <= {lk_p[0], mmcm_locked};
    if (!lk_p[1]) ser_rst_cnt <= 5'd0;
    else if (!ser_rst_cnt[4]) ser_rst_cnt <= ser_rst_cnt + 5'd1;
end
wire ser_rst = !ser_rst_cnt[4];

genvar gi;
generate for (gi = 0; gi < 4; gi = gi + 1) begin : g_tmds
    wire sh1, sh2, ser;
    OSERDESE2 #(
        .DATA_RATE_OQ("DDR"), .DATA_RATE_TQ("SDR"), .DATA_WIDTH(10), .TRISTATE_WIDTH(1),
        .SERDES_MODE("MASTER"), .INIT_OQ(1'b0), .INIT_TQ(1'b0), .SRVAL_OQ(1'b0), .SRVAL_TQ(1'b0),
        .TBYTE_CTL("FALSE"), .TBYTE_SRC("FALSE")
    ) ser_m (
        .OQ(ser), .OFB(), .TQ(), .TFB(), .SHIFTOUT1(), .SHIFTOUT2(), .TBYTEOUT(),
        .CLK(clk_pix5), .CLKDIV(clk_pix), .RST(ser_rst), .OCE(1'b1),
        .D1(tmds[gi][0]), .D2(tmds[gi][1]), .D3(tmds[gi][2]), .D4(tmds[gi][3]),
        .D5(tmds[gi][4]), .D6(tmds[gi][5]), .D7(tmds[gi][6]), .D8(tmds[gi][7]),
        .SHIFTIN1(sh1), .SHIFTIN2(sh2),
        .T1(1'b0), .T2(1'b0), .T3(1'b0), .T4(1'b0), .TBYTEIN(1'b0), .TCE(1'b0));
    OSERDESE2 #(
        .DATA_RATE_OQ("DDR"), .DATA_RATE_TQ("SDR"), .DATA_WIDTH(10), .TRISTATE_WIDTH(1),
        .SERDES_MODE("SLAVE"), .INIT_OQ(1'b0), .INIT_TQ(1'b0), .SRVAL_OQ(1'b0), .SRVAL_TQ(1'b0),
        .TBYTE_CTL("FALSE"), .TBYTE_SRC("FALSE")
    ) ser_s (
        .OQ(), .OFB(), .TQ(), .TFB(), .SHIFTOUT1(sh1), .SHIFTOUT2(sh2), .TBYTEOUT(),
        .CLK(clk_pix5), .CLKDIV(clk_pix), .RST(ser_rst), .OCE(1'b1),
        .D1(1'b0), .D2(1'b0), .D3(tmds[gi][8]), .D4(tmds[gi][9]),
        .D5(1'b0), .D6(1'b0), .D7(1'b0), .D8(1'b0),
        .SHIFTIN1(1'b0), .SHIFTIN2(1'b0),
        .T1(1'b0), .T2(1'b0), .T3(1'b0), .T4(1'b0), .TBYTEIN(1'b0), .TCE(1'b0));
    OBUFDS obuf_tmds (.I(ser), .O(hdmi_p_o[gi]), .OB(hdmi_n_o[gi]));
end endgenerate

// VGA on the KS3: an ADV7125 takes each colour's upper nibble on vgaclk_o's
// rising edge and a 74ALVC574 the lower nibble on vgaclkn_o, so each rgb pin
// carries bit N in the first half of the pixel and bit N+4 in the second
// (ODDR). As D32Next / the official top: colour taken on the falling edge of
// clk_pix into ODDRs clocked by the +3 ns clock; syncs delayed two pixels for
// the ADV7125 pipeline.
reg [23:0] rgb_n = 24'd0;
reg [1:0]  hs_d = 2'b11, vs_d = 2'b11;
always @(negedge clk_pix) rgb_n <= {p_r8, p_g8, p_b8};
always @(posedge clk_pix) begin
    hs_d <= {hs_d[0], p_hs};
    vs_d <= {vs_d[0], p_vs};
end

ODDR #(.DDR_CLK_EDGE("SAME_EDGE"), .INIT(1'b1), .SRTYPE("SYNC")) oddr_vgaclk (
    .Q(vgaclk_o), .C(clk_pix), .CE(1'b1), .D1(1'b1), .D2(1'b0), .R(1'b0), .S(1'b0));
ODDR #(.DDR_CLK_EDGE("SAME_EDGE"), .INIT(1'b1), .SRTYPE("SYNC")) oddr_vgaclkn (
    .Q(vgaclkn_o), .C(clk_pix), .CE(1'b1), .D1(1'b0), .D2(1'b1), .R(1'b0), .S(1'b0));
ODDR #(.DDR_CLK_EDGE("SAME_EDGE"), .INIT(1'b1), .SRTYPE("SYNC")) oddr_hs (
    .Q(hsync_o), .C(clk_pix), .CE(1'b1), .D1(hs_d[1]), .D2(hs_d[1]), .R(1'b0), .S(1'b0));
ODDR #(.DDR_CLK_EDGE("SAME_EDGE"), .INIT(1'b1), .SRTYPE("SYNC")) oddr_vs (
    .Q(vsync_o), .C(clk_pix), .CE(1'b1), .D1(vs_d[1]), .D2(vs_d[1]), .R(1'b0), .S(1'b0));

generate for (gi = 0; gi < 4; gi = gi + 1) begin : g_rgb
    ODDR #(.DDR_CLK_EDGE("SAME_EDGE"), .INIT(1'b0), .SRTYPE("SYNC")) oddr_r (
        .Q(rgb_r_o[gi]), .C(clk_pix_ph), .CE(1'b1), .D1(rgb_n[16+gi]), .D2(rgb_n[20+gi]), .R(1'b0), .S(1'b0));
    ODDR #(.DDR_CLK_EDGE("SAME_EDGE"), .INIT(1'b0), .SRTYPE("SYNC")) oddr_g (
        .Q(rgb_g_o[gi]), .C(clk_pix_ph), .CE(1'b1), .D1(rgb_n[8+gi]), .D2(rgb_n[12+gi]), .R(1'b0), .S(1'b0));
    ODDR #(.DDR_CLK_EDGE("SAME_EDGE"), .INIT(1'b0), .SRTYPE("SYNC")) oddr_b (
        .Q(rgb_b_o[gi]), .C(clk_pix_ph), .CE(1'b1), .D1(rgb_n[gi]), .D2(rgb_n[4+gi]), .R(1'b0), .S(1'b0));
end endgenerate

// PS/2 port (mouse or keyboard, see zx386_system) lines are open drain:
// drive low or let the pull-up win.
assign ps2_clk_io  = kbclk_out ? 1'bz : 1'b0;
assign ps2_data_io = kbdat_out ? 1'bz : 1'b0;


// first-order sigma-delta at the system clock (mono on both sides)
reg [16:0] sd_acc;
reg        sd_out;
always @(posedge clk) begin
    sd_acc <= {1'b0, sd_acc[15:0]} + {1'b0, ~audio[15], audio[14:0]};
    sd_out <= sd_acc[16];
end
assign audioext_l_o = sd_out;
assign audioext_r_o = sd_out;

endmodule
