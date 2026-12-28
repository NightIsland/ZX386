// ZX386 system: z386 CPU, 4 MB of 16-bit asynchronous SRAM, and the AT
// peripherals from z486_MiSTer (ao486 lineage, BSD licence).
//
// Memory map (physical):
//   000000-09FFFF  conventional RAM (SRAM)
//   0A0000-0BFFFF  VGA window (vga.v)
//   0C0000-0C7FFF  VGA BIOS (SRAM, loaded before the CPU starts)
//   0C8000-0CBFFF  SD disk option ROM (SRAM, loaded before the CPU starts)
//   0F0000-0FFFFF  system BIOS (SRAM, loaded before the CPU starts)
//   100000-RAM_TOP extended RAM
//   3C0000-3FFFFF  VGA planes (64K x 32 bits; not CPU-visible here)
//   FFF00000+      alias of the top megabyte's low 1 MB (reset vector)
//
// I/O: PIC 20/A0, PIT 40-43 + 61, 8042 60/64, RTC 70/71, VGA 3B0-3DF,
// DMA 00-0F + 80-8F (channel 1 only), Sound Blaster DSP 220-22F (IRQ 7),
// OPL2 FM 388-389 and 228-229 (jtopl2),
// SD card 300-307, debug ports 402 and E9 (bytes go to dbg_char for simulation logs).
//
// Before boot_done the loader port owns the SRAM (zx386_boot copies the BIOS
// images into place through it) and the CPU is held in reset.
module zx386_system #(
    parameter integer SYS_FREQ   = 50_000_000,
    parameter [31:0]  RAM_TOP    = 32'h003C_0000,   // 4 MB less 256 KB of VGA planes
    parameter [31:0]  VGA_BASE   = 32'h003C_0000,
    parameter integer SRAM_AW    = 21,
    parameter integer CPU_CACHE  = 1,               // 1 = code + data caches (16 KB each), 2 = code only, 0 = none
    parameter integer CPU_IREG   = 0,               // 1 = extra register after the code cache (timing)
    parameter bit     FORCE_480  = 1'b0            // video: always 640x480 frames (HDMI)
) (
    input              clk_sys,
    input              reset,           // synchronous, active high

    // Boot loader: 32-bit SRAM reads and writes while boot_done is low
    input              boot_done,
    input      [31:2]  ldr_addr,
    input      [31:0]  ldr_data,
    input              ldr_write,
    input              ldr_valid,
    output             ldr_ready,
    output     [31:0]  ldr_rdata,
    output             ldr_resp_valid,

    // SRAM (before the IOB/ODDR layer, see sram16_pins.sv)
    output [SRAM_AW-1:0] sram_a,
    output      [15:0] sram_dq_o,
    output             sram_dq_oe,
    input       [15:0] sram_dq_i,
    output             sram_ce_n,
    output             sram_oe_n,
    output             sram_we_n_d1,
    output             sram_we_n_d2,
    output             sram_ub_n,
    output             sram_lb_n,

    // Video: 640x400 or 640x480 at a 25 MHz pixel rate (video_ce)
    output             video_ce,
    output             video_de,
    output             video_hsync,
    output             video_vsync,
    output       [5:0] video_r,             // 6 bits per colour
    output       [5:0] video_g,
    output       [5:0] video_b,
    output             video_frame,

    // The board's PS/2 port (open-drain style: *_out low pulls the line low).
    // It is the 8042's mouse (aux) channel unless the disk ROM finds a
    // keyboard on it (OSD port 0x314 bit 0), then the keyboard channel.
    input              ps2_clk_in,
    input              ps2_dat_in,
    output             ps2_clk_out,
    output             ps2_dat_out,

    // ZX Spectrum Next keyboard (zx386_membrane.sv order, 1 = pressed),
    // typed into the keyboard controller as a PS/2 keyboard
    input       [55:0] next_keys,

    output signed [15:0] audio_out,     // mono mix: PC speaker + Sound Blaster

    // SD card (SPI), ports 0x300-0x307 (zx386_sd.sv)
    output             sd_sclk,
    output             sd_mosi,
    input              sd_miso,
    output             sd_cs0_n,
    output             sd_cs1_n,
    output             software_reset,  // 8042 reset command (FEh)
    input              nmi_button,      // Next NMI button (1 = pressed): CPU NMI
    output             reboot_next,     // OSD port: reboot into the Next

    // Debug
    output reg   [7:0] dbg_char,
    output reg         dbg_char_valid,
    output      [15:0] dbg_cs,
    output      [31:0] dbg_eip
);

// ----------------------------------------------------------------------------
// Resets
// ----------------------------------------------------------------------------
reg [7:0] rst /* synthesis syn_preserve = "true" */;
always @(posedge clk_sys) rst <= {8{reset}};

reg cpu_reset_n;
always @(posedge clk_sys) cpu_reset_n <= !rst[0] && boot_done;

// ----------------------------------------------------------------------------
// CPU
// ----------------------------------------------------------------------------
wire [31:2] cpu_addr;
wire  [3:0] cpu_be;
wire  [7:0] cpu_burstcount;
wire [31:0] cpu_din, cpu_dout;
wire        cpu_valid, cpu_ready, cpu_write, cpu_io, cpu_resp_valid;
wire        cpu_intr, cpu_inta;

// Next NMI button -> CPU NMI (edge)
reg  [1:0] nmi_s = 2'b00;
always @(posedge clk_sys) nmi_s <= {nmi_s[0], nmi_button};


z386 #(
    .USE_CACHE(0),
    .DM_CACHE(CPU_CACHE),
    .DM_IREG(CPU_IREG)
) cpu (
    .clk         (clk_sys),
    .reset_n     (cpu_reset_n),
    .a20         (a20_enable_r),
    .addr        (cpu_addr),
    .be          (cpu_be),
    .burstcount  (cpu_burstcount),
    .din         (cpu_din),
    .dout        (cpu_dout),
    .valid       (cpu_valid),
    .ready       (cpu_ready),
    .write       (cpu_write),
    .io          (cpu_io),
    .resp_valid  (cpu_resp_valid),
    .intr        (cpu_intr),
    .nmi         (nmi_s[1]),
    .inta        (cpu_inta),
    .snoop_addr  (32'h0),
    .snoop_valid (1'b0),
    .single_step (1'b0),
    .dbg_CS      (dbg_cs),
    .dbg_EIP     (dbg_eip),
    .dbg_CS_base (),
    .dbg_pe      (),
    .dbg_vm      ()
);

// ----------------------------------------------------------------------------
// Interrupt acknowledge
// ----------------------------------------------------------------------------
wire        interrupt_do, interrupt_done;
wire  [7:0] interrupt_vector;
wire [31:0] inta_din;
wire        inta_ready;

pic_inta_bridge inta_bridge (
    .clk                 (clk_sys),
    .reset_n             (!rst[0]),
    .pic_interrupt_do    (interrupt_do),
    .pic_interrupt_vector(interrupt_vector),
    .pic_interrupt_done  (interrupt_done),
    .cpu_intr            (cpu_intr),
    .cpu_inta            (cpu_inta),
    .cpu_inta_din        (inta_din),
    .cpu_inta_ready      (inta_ready)
);

// ----------------------------------------------------------------------------
// Memory: A20 gate, reset-vector alias, then main_memory (VGA hole) and SRAM
// ----------------------------------------------------------------------------
wire a20_enable;
reg  a20_enable_r;
always @(posedge clk_sys) a20_enable_r <= rst[0] ? 1'b1 : a20_enable;

wire [31:0] cpu_byte_addr_raw = {cpu_addr, 2'b00};
wire [31:0] cpu_byte_addr_alias = (cpu_byte_addr_raw[31:20] == 12'hFFF)
                                ? {12'h000, cpu_byte_addr_raw[19:0]}
                                : cpu_byte_addr_raw;
wire [31:0] cpu_byte_addr = {cpu_byte_addr_alias[31:21],
                             cpu_byte_addr_alias[20] & a20_enable_r,
                             cpu_byte_addr_alias[19:0]};

wire        cpu_mem_valid = cpu_valid && !cpu_io && !cpu_inta;
wire [31:0] mm_dout;
wire        mm_ready, mm_resp_valid;

wire [31:0] mem_addr, mem_din;
wire  [3:0] mem_be;
wire  [7:0] mem_burstcount;
wire        mem_valid, mem_write, mem_ready, mem_resp_valid;
wire [31:0] mem_dout;

wire [16:0] vga_address;
wire  [7:0] vga_readdata, vga_writedata;
wire  [2:0] vga_memmode;
wire        vga_read, vga_write, vga_write_dword, vga_dword_write_ok;
wire [31:0] vga_writedata_dword;
wire  [5:0] vga_wr_seg, vga_rd_seg;
wire        vga_chain4;
wire  [3:0] vga_map_mask;
wire  [1:0] vga_read_plane, vga_write_mode;
wire        vga_wr_pending;

wire        vga_ext_busy, vga_ext_read_done;

main_memory #(
    .RAM_TOP(RAM_TOP),
    .EXT_VGA(1'b1)
) main_mem (
    .clk                 (clk_sys),
    .reset               (rst[1]),
    .cpu_addr            (cpu_byte_addr),
    .cpu_din             (cpu_dout),
    .cpu_dout            (mm_dout),
    .cpu_resp_valid      (mm_resp_valid),
    .cpu_line_dout       (),
    .cpu_line_resp_valid (),
    .cpu_be              (cpu_be),
    .cpu_burstcount      (cpu_burstcount),
    .cpu_line_read       (1'b0),
    .cpu_ready           (mm_ready),
    .cpu_valid           (cpu_mem_valid && boot_done),
    .cpu_write           (cpu_write),
    .ram_size            (2'd0),

    .mem_addr            (mem_addr),
    .mem_din             (mem_din),
    .mem_dout            (mem_dout),
    .mem_resp_valid      (mem_resp_valid),
    .mem_line_dout       (128'h0),
    .mem_line_resp_valid (1'b0),
    .mem_be              (mem_be),
    .mem_burstcount      (mem_burstcount),
    .mem_line_read       (),
    .mem_ready           (mem_ready),
    .mem_valid           (mem_valid),
    .mem_write           (mem_write),

    .vga_address         (vga_address),
    .vga_readdata        (vga_readdata),
    .vga_writedata       (vga_writedata),
    .vga_memmode         (vga_memmode),
    .vga_read            (vga_read),
    .vga_write           (vga_write),
    .vga_write_dword     (vga_write_dword),
    .vga_writedata_dword (vga_writedata_dword),
    .vga_dword_write_ok  (vga_dword_write_ok),
    .vga_wr_seg          (vga_wr_seg),
    .vga_rd_seg          (vga_rd_seg),
    .vga_fb_en           (1'b0),
    .vga_chain4          (vga_chain4),
    .vga_map_mask        (vga_map_mask),
    .vga_read_plane      (vga_read_plane),
    .vga_write_mode      (vga_write_mode),
    .vga_wr_done         (),
    .vga_wr_pending      (vga_wr_pending),
    .vga_ext_busy        (vga_ext_busy),
    .vga_ext_read_done   (vga_ext_read_done),

    .fb_ddram_addr       (),
    .fb_ddram_din        (),
    .fb_ddram_be         (),
    .fb_ddram_we         (),
    .fb_ddram_rd         (),
    .fb_ddram_dout       (64'h0),
    .fb_ddram_dout_ready (1'b0),
    .fb_ddram_burstcnt   (),
    .fb_ddram_busy       (1'b0)
);

// SRAM port: the arbiter shares it between the CPU side (loader before boot,
// main_memory after) and the VGA host and renderer ports.
wire        ar_cpu_ready;
assign      mem_ready = boot_done && ar_cpu_ready;
assign      ldr_ready = !boot_done && ar_cpu_ready;
wire        ar_resp_valid;
assign      mem_resp_valid = boot_done && ar_resp_valid;
assign      ldr_resp_valid = !boot_done && ar_resp_valid;
assign      ldr_rdata = ar_rdata;

wire        vh_req, vh_we, vh_ack, vv_req, vv_ack;
wire [15:0] vh_addr, vv_addr;
wire        dm_req, dm_ack;
wire [23:2] dm_addr;
wire  [3:0] vh_be;
wire [31:0] vh_wdata, ar_rdata;
wire [31:2] s_addr;
wire  [3:0] s_be;
wire  [7:0] s_burstcount;
wire [31:0] s_wdata, s_rdata;
wire        s_valid, s_ready, s_write, s_resp_valid;
assign mem_dout = ar_rdata;

// After boot the BIOS images are read-only, as ROM is on a PC: the VGA BIOS
// (C0000-C7FFF) and the system BIOS (F0000-FFFFF). Writes there are dropped
// (byte enables off). A reset does not reload them, so a stray write used to
// leave the PC unable to start until the core was reloaded.
wire rom_wp = mem_write && (mem_addr[31:15] == 17'h00018 || mem_addr[31:16] == 16'h000F);

zx386_memarb #(
    .VGA_BASE(VGA_BASE)
) memarb (
    .clk            (clk_sys),
    .reset          (rst[2]),
    .cpu_addr       (boot_done ? mem_addr : {ldr_addr, 2'b00}),
    .cpu_be         (boot_done ? (rom_wp ? 4'h0 : mem_be) : 4'hF),
    .cpu_burstcount (boot_done ? mem_burstcount : 8'd1),
    .cpu_wdata      (boot_done ? mem_din : ldr_data),
    .cpu_valid      (boot_done ? mem_valid : ldr_valid),
    .cpu_write      (boot_done ? mem_write : ldr_write),
    .cpu_ready      (ar_cpu_ready),
    .cpu_resp_valid (ar_resp_valid),
    .vh_req         (vh_req),
    .vh_we          (vh_we),
    .vh_addr        (vh_addr),
    .vh_be          (vh_be),
    .vh_wdata       (vh_wdata),
    .vh_ack         (vh_ack),
    .vv_req         (vv_req),
    .vv_addr        (vv_addr),
    .vv_ack         (vv_ack),
    .dm_req         (dm_req),
    .dm_addr        (dm_addr),
    .dm_ack         (dm_ack),
    .rdata          (ar_rdata),
    .s_addr         (s_addr),
    .s_be           (s_be),
    .s_burstcount   (s_burstcount),
    .s_wdata        (s_wdata),
    .s_valid        (s_valid),
    .s_ready        (s_ready),
    .s_write        (s_write),
    .s_resp_valid   (s_resp_valid),
    .s_rdata        (s_rdata)
);

sram16_ctrl #(
    .ADDR_BITS(SRAM_AW)
) sram (
    .clk          (clk_sys),
    .reset_n      (!rst[2]),
    .addr         (s_addr),
    .be           (s_be),
    .burstcount   (s_burstcount),
    .wdata        (s_wdata),
    .rdata        (s_rdata),
    .valid        (s_valid),
    .ready        (s_ready),
    .write        (s_write),
    .resp_valid   (s_resp_valid),
    .sram_a       (sram_a),
    .sram_dq_o    (sram_dq_o),
    .sram_dq_oe   (sram_dq_oe),
    .sram_dq_i    (sram_dq_i),
    .sram_ce_n    (sram_ce_n),
    .sram_oe_n    (sram_oe_n),
    .sram_we_n_d1 (sram_we_n_d1),
    .sram_we_n_d2 (sram_we_n_d2),
    .sram_ub_n    (sram_ub_n),
    .sram_lb_n    (sram_lb_n)
);

// ----------------------------------------------------------------------------
// I/O
// ----------------------------------------------------------------------------
wire [31:0] io_bus_dout;
wire        io_bus_ready;
wire [15:0] iobus_address, iobus_address_next;
wire        iobus_address_load, iobus_read, iobus_write;
wire  [7:0] iobus_writedata;
wire  [7:0] iobus_readdata8;

iobus_adapter #(
    .CLOCK_RATE_HZ(SYS_FREQ)
) iobus (
    .clk             (clk_sys),
    .reset_n         (!rst[0]),
    .cpu_addr        (cpu_addr),
    .cpu_be          (cpu_be),
    .cpu_din         (cpu_dout),
    .cpu_dout        (io_bus_dout),
    .cpu_io_rd       (cpu_valid && !cpu_write && cpu_io && !cpu_inta),
    .cpu_io_wr       (cpu_valid &&  cpu_write && cpu_io && !cpu_inta),
    .cpu_io_ready    (io_bus_ready),
    .io_address      (iobus_address),
    .io_address_next (iobus_address_next),
    .io_address_load (iobus_address_load),
    .io_read         (iobus_read),
    .io_write        (iobus_write),
    .io_writedata    (iobus_writedata),
    .io_readdata     (iobus_readdata8),
    .ide_address     (),
    .ide_read        (),
    .ide_write       (),
    .ide_writedata   (),
    .ide_readdata    (32'hFFFFFFFF),
    .ide_32          (),
    .ide_hold        (1'b0),
    .vga_wr_pending  (vga_wr_pending),
    .direct_readdata (8'hFF),
    .direct_handled  (1'b0)
);

// CPU data/handshake mux: INTA > I/O > memory
assign cpu_din        = cpu_inta ? inta_din : cpu_io ? io_bus_dout : mm_dout;
assign cpu_ready      = cpu_inta ? inta_ready : cpu_io ? io_bus_ready : (mm_ready && boot_done);
assign cpu_resp_valid = cpu_inta ? inta_ready : cpu_io ? io_bus_ready : mm_resp_valid;

// Device selects, registered with the I/O address (as in z486_MiSTer)
reg pic_master_cs, pic_slave_cs, pit_cs, ps2_io_cs, ps2_ctl_cs, rtc_cs;
reg vga_b_cs, vga_c_cs, vga_d_cs, debug_cs, sd_cs, osd_cs, dma_cs, page_cs, sb_cs, opl_cs;
always @(posedge clk_sys) begin
    if (iobus_address_load) begin
        pic_master_cs <= {iobus_address_next[15:1], 1'd0} == 16'h0020;
        pic_slave_cs  <= {iobus_address_next[15:1], 1'd0} == 16'h00A0;
        pit_cs        <= ({iobus_address_next[15:2], 2'd0} == 16'h0040) || (iobus_address_next == 16'h0061);
        ps2_io_cs     <= {iobus_address_next[15:3], 3'd0} == 16'h0060;
        ps2_ctl_cs    <= {iobus_address_next[15:4], 4'd0} == 16'h0090;
        rtc_cs        <= {iobus_address_next[15:1], 1'd0} == 16'h0070;
        vga_b_cs      <= {iobus_address_next[15:4], 4'd0} == 16'h03B0;
        vga_c_cs      <= {iobus_address_next[15:4], 4'd0} == 16'h03C0;
        vga_d_cs      <= {iobus_address_next[15:4], 4'd0} == 16'h03D0;
        debug_cs      <= (iobus_address_next == 16'h0402) || (iobus_address_next == 16'h00E9);
        sd_cs         <= {iobus_address_next[15:3], 3'd0} == 16'h0300;
        osd_cs        <= {iobus_address_next[15:3], 3'd0} == 16'h0310;
        dma_cs        <= {iobus_address_next[15:4], 4'd0} == 16'h0000;
        page_cs       <= {iobus_address_next[15:4], 4'd0} == 16'h0080;
        sb_cs         <= {iobus_address_next[15:4], 4'd0} == 16'h0220 &&
                         iobus_address_next[3:1] != 3'b100;
        opl_cs        <= {iobus_address_next[15:1], 1'd0} == 16'h0388 ||
                         {iobus_address_next[15:1], 1'd0} == 16'h0228;
    end
end

always @(posedge clk_sys) begin
    dbg_char_valid <= iobus_write && debug_cs;
    if (iobus_write && debug_cs) dbg_char <= iobus_writedata;
end

wire [7:0] pic_readdata, pit_readdata, ps2_readdata, rtc_readdata, vga_io_readdata, sd_readdata, osd_readdata;
wire [7:0] dma_readdata, sb_readdata, opl_readdata;
assign iobus_readdata8 =
    (pic_master_cs | pic_slave_cs)   ? pic_readdata    :
    pit_cs                           ? pit_readdata    :
    (ps2_io_cs | ps2_ctl_cs)         ? ps2_readdata    :
    rtc_cs                           ? rtc_readdata    :
    (vga_b_cs | vga_c_cs | vga_d_cs) ? vga_io_readdata :
    debug_cs                         ? 8'hE9           :
    sd_cs                            ? sd_readdata     :
    osd_cs                           ? osd_readdata    :
    (dma_cs | page_cs)               ? dma_readdata    :
    sb_cs                            ? sb_readdata     :
    opl_cs                           ? opl_readdata    :
                                       8'hFF;

// ----------------------------------------------------------------------------
// Peripherals
// ----------------------------------------------------------------------------
wire irq_0, irq_1, irq_2, irq_7, irq_8, irq_12;

// ---------------------------------------------------------------- sound
wire        speaker_out;
wire        sb_dreq, sb_dack;
wire  [7:0] sb_ddata;
wire signed [15:0] sb_sample;

zx386_dma dma (
    .clk          (clk_sys),
    .reset        (rst[6]),
    .io_cs        (dma_cs),
    .page_cs      (page_cs),
    .io_address   (iobus_address[3:0]),
    .io_read      (iobus_read),
    .io_write     (iobus_write),
    .io_writedata (iobus_writedata),
    .io_readdata  (dma_readdata),
    .dreq1        (sb_dreq),
    .dack1        (sb_dack),
    .ddata        (sb_ddata),
    .tc1          (),
    .m_req        (dm_req),
    .m_addr       (dm_addr),
    .m_ack        (dm_ack),
    .m_rdata      (ar_rdata)
);

zx386_sb #(.CLK_PER_US(SYS_FREQ / 1_000_000)) sb (
    .clk          (clk_sys),
    .reset        (rst[6]),
    .io_cs        (sb_cs),
    .io_address   (iobus_address[3:0]),
    .io_read      (iobus_read),
    .io_write     (iobus_write),
    .io_writedata (iobus_writedata),
    .io_readdata  (sb_readdata),
    .irq          (irq_7),
    .dreq         (sb_dreq),
    .dack         (sb_dack),
    .ddata        (sb_ddata),
    .sample       (sb_sample)
);

// OPL2: clock enable at 3.58 MHz (the AdLib's crystal) from a phase accumulator
localparam [16:0] OPL_INC = 3579545 * 64 / (SYS_FREQ / 1024);  // 65536 * 3.58M / clk
reg  [15:0] opl_acc;
reg         opl_cen;
reg   [7:0] opl_rst_cnt;                // reset must last several cen cycles
wire        opl_rst = opl_rst_cnt != 8'd0;
always @(posedge clk_sys) begin
    {opl_cen, opl_acc} <= {1'b0, opl_acc} + OPL_INC;
    if (rst[6]) opl_rst_cnt <= 8'd255;
    else if (opl_rst) opl_rst_cnt <= opl_rst_cnt - 8'd1;
end

wire signed [15:0] opl_snd;
jtopl2 opl (
    .rst    (opl_rst),
    .clk    (clk_sys),
    .cen    (opl_cen),
    .din    (iobus_writedata),
    .addr   (iobus_address[0]),
    .cs_n   (!(opl_cs && iobus_write) || opl_rst),
    .wr_n   (1'b0),
    .dout   (opl_readdata),
    .irq_n  (),
    .snd    (opl_snd),
    .sample ()
);

// mix: PC speaker as a square wave of a quarter of full scale, DSP at half,
// FM at half; clamped
reg signed [17:0] mix;
reg signed [15:0] audio_r;
always @(posedge clk_sys) begin
    mix <= 18'(sb_sample) + 18'(opl_snd >>> 1) + (speaker_out ? 18'sd8192 : 18'sd0);
    audio_r <= mix > 18'sd32767 ? 16'sd32767 : mix < -18'sd32768 ? -16'sd32768 : mix[15:0];
end
assign audio_out = audio_r;

zx386_sd sd (
    .clk          (clk_sys),
    .reset        (rst[6]),
    .io_cs        (sd_cs),
    .io_address   (iobus_address[2:0]),
    .io_read      (iobus_read),
    .io_write     (iobus_write),
    .io_writedata (iobus_writedata),
    .io_readdata  (sd_readdata),
    .sd_sclk      (sd_sclk),
    .sd_mosi      (sd_mosi),
    .sd_miso      (sd_miso),
    .sd_cs0_n     (sd_cs0_n),
    .sd_cs1_n     (sd_cs1_n)
);

pit #(.CLOCK_RATE(SYS_FREQ)) pit (
    .clk          (clk_sys),
    .rst_n        (!rst[3]),
    .io_address   ({iobus_address[5], iobus_address[1:0]}),
    .io_writedata (iobus_writedata),
    .io_readdata  (pit_readdata),
    .io_read      (iobus_read & pit_cs),
    .io_write     (iobus_write & pit_cs),
    .speaker_out  (speaker_out),
    .irq          (irq_0)
);

wire ps2_reset_n;
assign software_reset = !ps2_reset_n;

wire ps2_port_kb;                       // OSD port 0x314 bit 0
wire ps2_kbclk_out, ps2_kbdat_out, ps2_mouseclk_out, ps2_mousedat_out;
assign ps2_clk_out = ps2_port_kb ? ps2_kbclk_out : ps2_mouseclk_out;
assign ps2_dat_out = ps2_port_kb ? ps2_kbdat_out : ps2_mousedat_out;

// The Next's keyboard as a second PS/2 keyboard on the same lines
wire nk_clk, nk_dat;
zx386_keys next_kb (
    .clk      (clk_sys),
    .rst_n    (!rst[4]),
    .keys     (next_keys),
    .host_clk (ps2_kbclk_out),
    .host_dat (ps2_kbdat_out),
    .kb_clk   (nk_clk),
    .kb_dat   (nk_dat)
);

ps2 ps2 (
    .clk              (clk_sys),
    .rst_n            (!rst[4]),
    .io_address       (iobus_address[3:0]),
    .io_writedata     (iobus_writedata),
    .io_read          (iobus_read),
    .io_write         (iobus_write),
    .io_readdata      (ps2_readdata),
    .io_cs            (ps2_io_cs),
    .ctl_cs           (ps2_ctl_cs),
    .ps2_kbclk        ((ps2_clk_in | !ps2_port_kb) & nk_clk),
    .ps2_kbdat        ((ps2_dat_in | !ps2_port_kb) & nk_dat),
    .ps2_kbclk_out    (ps2_kbclk_out),
    .ps2_kbdat_out    (ps2_kbdat_out),
    .ps2_mouseclk     (ps2_clk_in | ps2_port_kb),
    .ps2_mousedat     (ps2_dat_in | ps2_port_kb),
    .ps2_mouseclk_out (ps2_mouseclk_out),
    .ps2_mousedat_out (ps2_mousedat_out),
    .output_a20_enable(),
    .output_reset_n   (ps2_reset_n),
    .a20_enable       (a20_enable),
    .irq_keyb         (irq_1),
    .irq_mouse        (irq_12)
);

rtc #(
    .EXT_MEM_KB  (16'((RAM_TOP >> 10) - 1024)),
    .FPU_PRESENT (1'b0)
) rtc (
    .clk            (clk_sys),
    .rst_n          (!rst[5]),
    .clock_rate     (28'(SYS_FREQ)),
    .io_address     (iobus_address[0]),
    .io_writedata   (iobus_writedata),
    .io_read        (iobus_read & rtc_cs),
    .io_write       (iobus_write & rtc_cs),
    .io_readdata    (rtc_readdata),
    .mgmt_address   (8'h00),
    .mgmt_write     (1'b0),
    .mgmt_writedata (8'h00),
    .bootcfg        (6'b00_00_10),      // boot order: hard disk first
    .ram_size       (2'd0),
    .fpu_off        (1'b1),
    .irq            (irq_8)
);

wire        sl_req, sl_ready, sl_frame_start, sl_done;
wire [10:0] sl_y, sl_width, sl_height;
wire        vga_pix_ce, vga_pix_blank_n;
wire  [7:0] vga_pix_r, vga_pix_g, vga_pix_b;

vga #(
    .USE_URAM(1'b0),
    .ONDEMAND_SCANOUT(1'b1),
    .EXT_PLANES(1'b1),
    .FORCE_8DOT(1'b1)
) vga (
    .clk_sys             (clk_sys),
    .rst_n               (!rst[6]),
    .clk_vga             (clk_sys),
    .clock_rate_vga      (28'(SYS_FREQ)),
    .io_address          (iobus_address[3:0]),
    .io_read             (iobus_read),
    .io_readdata         (vga_io_readdata),
    .io_write            (iobus_write),
    .io_writedata        (iobus_writedata),
    .io_b_cs             (vga_b_cs),
    .io_c_cs             (vga_c_cs),
    .io_d_cs             (vga_d_cs),
    .mem_address         (vga_address),
    .mem_read            (vga_read),
    .mem_readdata        (vga_readdata),
    .mem_write           (vga_write),
    .mem_writedata       (vga_writedata),
    .mem_write_dword     (vga_write_dword),
    .mem_writedata_dword (vga_writedata_dword),
    .mem_dword_write_ok  (vga_dword_write_ok),
    .irq                 (irq_2),
    .vga_ce              (vga_pix_ce),
    .vga_f60             (1'b0),
    .vga_memmode         (vga_memmode),
    .vga_blank_n         (vga_pix_blank_n),
    .vga_off             (),
    .vga_horiz_sync      (),
    .vga_vert_sync       (),
    .vga_r               (vga_pix_r),
    .vga_g               (vga_pix_g),
    .vga_b               (vga_pix_b),
    .vga_pal_d           (),
    .vga_pal_a           (),
    .vga_pal_we          (),
    .vga_start_addr      (),
    .vga_wr_seg          (vga_wr_seg),
    .vga_rd_seg          (vga_rd_seg),
    .vga_width           (),
    .vga_stride          (),
    .vga_height          (),
    .vga_flags           (),
    .vga_chain4          (vga_chain4),
    .vga_map_mask        (vga_map_mask),
    .vga_read_plane      (vga_read_plane),
    .vga_write_mode      (vga_write_mode),
    .vga_lores           (1'b1),
    .vga_border          (1'b0),
    .scanline_req_valid  (sl_req),
    .scanline_req_ready  (sl_ready),
    .scanline_frame_start(sl_frame_start),
    .scanline_y          (sl_y),
    .scanline_width      (sl_width),
    .scanline_height     (sl_height),
    .scanline_native_frames(),
    .scanline_done       (sl_done),
    .ext_vid_req         (vv_req),
    .ext_vid_addr        (vv_addr),
    .ext_vid_ack         (vv_ack),
    .ext_vid_data        (ar_rdata),
    .ext_host_req        (vh_req),
    .ext_host_we         (vh_we),
    .ext_host_addr       (vh_addr),
    .ext_host_be         (vh_be),
    .ext_host_wdata      (vh_wdata),
    .ext_host_ack        (vh_ack),
    .ext_host_rdata      (ar_rdata),
    .mem_busy            (vga_ext_busy),
    .mem_read_done       (vga_ext_read_done)
);

wire       so_ce, so_de, so_hs, so_vs, so_frame;
wire [5:0] so_r, so_g, so_b;

zx386_scanout #(.FORCE_480(FORCE_480)) scanout (
    .clk            (clk_sys),
    .reset          (rst[6]),
    .sl_req         (sl_req),
    .sl_ready       (sl_ready),
    .sl_frame_start (sl_frame_start),
    .sl_y           (sl_y),
    .sl_width       (sl_width),
    .sl_height      (sl_height),
    .sl_done        (sl_done),
    .pix_ce         (vga_pix_ce),
    .pix_blank_n    (vga_pix_blank_n),
    .pix_r          (vga_pix_r),
    .pix_g          (vga_pix_g),
    .pix_b          (vga_pix_b),
    .out_ce         (so_ce),
    .out_de         (so_de),
    .out_hsync      (so_hs),
    .out_vsync      (so_vs),
    .out_r          (so_r),
    .out_g          (so_g),
    .out_b          (so_b),
    .out_frame      (so_frame)
);

// On-screen display (ports 0x310-0x317) over the picture
zx386_osd osd (
    .clk          (clk_sys),
    .reset        (rst[6]),
    .io_cs        (osd_cs),
    .io_address   (iobus_address[2:0]),
    .io_read      (iobus_read),
    .io_write     (iobus_write),
    .io_writedata (iobus_writedata),
    .io_readdata  (osd_readdata),
    .nmi_button   (nmi_s[1]),
    .reboot       (reboot_next),
    .ps2_port_kb  (ps2_port_kb),
    .in_ce        (so_ce),
    .in_de        (so_de),
    .in_hs        (so_hs),
    .in_vs        (so_vs),
    .in_r         (so_r),
    .in_g         (so_g),
    .in_b         (so_b),
    .in_frame     (so_frame),
    .out_ce       (video_ce),
    .out_de       (video_de),
    .out_hs       (video_hsync),
    .out_vs       (video_vsync),
    .out_r        (video_r),
    .out_g        (video_g),
    .out_b        (video_b),
    .out_frame    (video_frame)
);

reg [15:0] interrupt;
always @* begin
    interrupt     = 16'd0;
    interrupt[0]  = irq_0;
    interrupt[1]  = irq_1;
    interrupt[7]  = irq_7;
    interrupt[8]  = irq_8;
    interrupt[9]  = irq_2;
    interrupt[12] = irq_12;
end

pic pic (
    .clk              (clk_sys),
    .rst_n            (!rst[7]),
    .io_address       (iobus_address[0]),
    .io_writedata     (iobus_writedata),
    .io_read          (iobus_read),
    .io_write         (iobus_write),
    .io_readdata      (pic_readdata),
    .io_master_cs     (pic_master_cs),
    .io_slave_cs      (pic_slave_cs),
    .interrupt_vector (interrupt_vector),
    .interrupt_done   (interrupt_done),
    .interrupt_do     (interrupt_do),
    .interrupt_input  (interrupt)
);

endmodule
