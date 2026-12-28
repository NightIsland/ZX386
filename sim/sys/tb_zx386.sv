`timescale 1ns/1ps
// ZX386 system simulation: BIOS images preloaded into the SRAM model.
// Default: straight to F0000/C0000. +nextload: where the Next firmware puts
// them (0/0x10000) and zx386_boot copies them; +nextoffset: at 0x40000/0x50000
// (the loader's second probe).
module tb_zx386 #(parameter bit FORCE_480 = 1'b0, parameter CPU_CACHE = 1, parameter CPU_IREG = 0);   // run.sh: ZX386_FORCE480=1
    reg clk = 0; always #10 clk = ~clk;          // 50 MHz
    // reset: at start, from the 8042 reset command (FEh), and +resetat=<cycle>
    // (the RESET button; the ROMs are not reloaded, as on the board)
    reg reset0 = 1;
    int rst_cnt = 0;
    wire sw_rst;
    wire reset = reset0 || rst_cnt != 0;
    reg tb_boot_done = 0;
    bit use_loader = 0;
    wire boot_done, ldr_done, ldr_found, ldr_flat;
    wire [31:2] ldr_addr; wire [31:0] ldr_data, ldr_rdata;
    wire ldr_write, ldr_valid, ldr_ready, ldr_resp_valid;
    assign boot_done = use_loader ? ldr_done : tb_boot_done;

    zx386_boot boot (.clk(clk), .reset(reset), .skip(1'b0), .boot_done(ldr_done), .found(ldr_found), .flat(ldr_flat),
        .ldr_addr(ldr_addr), .ldr_data(ldr_data), .ldr_write(ldr_write), .ldr_valid(ldr_valid),
        .ldr_ready(ldr_ready), .ldr_rdata(ldr_rdata), .ldr_resp_valid(ldr_resp_valid));
    always @(posedge ldr_done) if (use_loader)
        $display("[%0d] boot loader done: found=%0d flat=%0d", cycles, ldr_found, ldr_flat);

    wire [20:0] a; wire [15:0] dq_o, dq_i; wire dq_oe, ce_n, oe_n, d1, d2, ub_n, lb_n;
    wire [7:0] dbg_char; wire dbg_char_valid;
    wire [15:0] dbg_cs; wire [31:0] dbg_eip;
    wire vce, vde, hs, vs, vframe; wire [5:0] vr, vg, vb;
    wire sd_sclk, sd_mosi, sd_miso, sd_cs0_n, sd_cs1_n;

    // SD cards: CS1 (the KS3's internal slot) +sdimg=<file>, default sd.img;
    // CS0 (external) +sdimg0=<file>, default none. +sdimg=none: CS1 empty.
    wire sd_miso1, sd_miso0;
    assign sd_miso = sd_miso1 & sd_miso0;
    sd_model #(.SIZE_MB(64)) sdcard (.sclk(sd_sclk), .mosi(sd_mosi), .cs_n(sd_cs1_n), .miso(sd_miso1));
    sd_model #(.SIZE_MB(64), .ARG("sdimg0=%s"), .DEFFILE("none")) sdcard0 (.sclk(sd_sclk), .mosi(sd_mosi), .cs_n(sd_cs0_n), .miso(sd_miso0));

    // PS/2 port: +ps2mouse or +ps2kbd puts a model device on it
    wire ps2_host_clk, ps2_host_dat, ps2_dev_clk, ps2_dev_dat;
    wire ps2_on = $test$plusargs("ps2mouse") || $test$plusargs("ps2kbd");
    wire ps2_clk = ps2_host_clk & (ps2_dev_clk | !ps2_on);
    wire ps2_dat = ps2_host_dat & (ps2_dev_dat | !ps2_on);
    ps2_dev_model ps2dev (.clk(clk), .host_clk(ps2_clk), .host_dat(ps2_dat),
        .clk_drv(ps2_dev_clk), .dat_drv(ps2_dev_dat));

    zx386_system #(.FORCE_480(FORCE_480), .CPU_CACHE(CPU_CACHE), .CPU_IREG(CPU_IREG)) dut (
        .clk_sys(clk), .reset(reset),
        .boot_done(boot_done), .ldr_addr(ldr_addr), .ldr_data(ldr_data), .ldr_write(ldr_write),
        .ldr_valid(use_loader && ldr_valid), .ldr_ready(ldr_ready), .ldr_rdata(ldr_rdata), .ldr_resp_valid(ldr_resp_valid),
        .sram_a(a), .sram_dq_o(dq_o), .sram_dq_oe(dq_oe), .sram_dq_i(dq_i), .sram_ce_n(ce_n),
        .sram_oe_n(oe_n), .sram_we_n_d1(d1), .sram_we_n_d2(d2), .sram_ub_n(ub_n), .sram_lb_n(lb_n),
        .video_ce(vce), .video_de(vde), .video_hsync(hs), .video_vsync(vs),
        .video_r(vr), .video_g(vg), .video_b(vb), .video_frame(vframe),
        .nmi_button(nmi_btn), .reboot_next(),
        .ps2_clk_in(ps2_clk), .ps2_dat_in(ps2_dat), .ps2_clk_out(ps2_host_clk), .ps2_dat_out(ps2_host_dat),
        .next_keys(next_keys),
        .audio_out(), .software_reset(sw_rst),
        .sd_sclk(sd_sclk), .sd_mosi(sd_mosi), .sd_miso(sd_miso), .sd_cs0_n(sd_cs0_n), .sd_cs1_n(sd_cs1_n),
        .dbg_char(dbg_char), .dbg_char_valid(dbg_char_valid), .dbg_cs(dbg_cs), .dbg_eip(dbg_eip));

    sram_model ram(.clk(clk), .a(a), .dq_from_fpga(dq_o), .dq_oe(dq_oe), .dq_to_fpga(dq_i),
        .ce_n(ce_n), .oe_n(oe_n), .we_n_d1(d1), .we_n_d2(d2), .ub_n(ub_n), .lb_n(lb_n));

    task automatic load_rom(input string fname, input int base);
        int fd, n; reg [7:0] b [0:65535];
        fd = $fopen(fname, "rb");
        if (fd == 0) begin $display("cannot open %s", fname); $finish; end
        n = $fread(b, fd); $fclose(fd);
        for (int i = 0; i < n; i += 2) ram.mem[(base + i) >> 1] = {b[i+1], b[i]};
        $display("loaded %s: %0d bytes at %h", fname, n, base);
    endtask

    longint cycles = 0, max_cycles;
    int opl_max = 0, opl_min = 0;     // +sbtrace: FM output range per 1M cycles

    // Next keyboard: with +keytest, type a fixed sequence of key chords from
    // cycle +keyat (default 6M) for keytest.asm (each chord held 1.5M cycles,
    // 1M apart; 'z' held 30M cycles for typematic repeat; 'q' ends).
    logic [55:0] next_keys = '0;
    // NMI button: +nmiat=<cycle> presses it there for 1M cycles
    logic nmi_btn = 1'b0;
    logic intatr_prev = 1'b0;
    longint nmi_at;
    initial if (!$value$plusargs("nmiat=%d", nmi_at)) nmi_at = -1;
    always @(posedge clk) nmi_btn <= script_nmi || nmi_at >= 0 && cycles >= nmi_at && cycles < nmi_at + 1000000;
    longint key_at, reset_at;
    initial if (!$value$plusargs("resetat=%d", reset_at)) reset_at = -1;
    always @(posedge clk)
        if (sw_rst || script_rst || cycles == reset_at) begin
            if (rst_cnt == 0) $display("[%0d] reset (%s)", cycles, sw_rst ? "8042" : "button");
            rst_cnt <= 1000;
        end else if (rst_cnt != 0) rst_cnt <= rst_cnt - 1;
    int key_step = 0;
    longint key_t = 0;
    initial if (!$value$plusargs("keyat=%d", key_at)) key_at = 6000000;
    function automatic logic [55:0] chord(input int n);
        logic [55:0] k = '0;
        case (n)
        0: k[5] = 1;                    // a
        1: k[39] = 1;                   // b
        2: k[15] = 1;                   // 1
        3: begin k[36] = 1; k[25] = 1; end  // SYM+P "
        4: begin k[0] = 1; k[5] = 1; end    // CAPS+A A
        5: begin k[40] = 1; k[15] = 1; end  // EXTEND+1 F1
        6: k[30] = 1;                   // ENTER
        7: k[52] = 1;                   // DELETE (Backspace)
        8: k[41] = 1;                   // UP
        9: begin k[36] = 1; k[1] = 1; end   // SYM+Z :
        10: begin k[44] = 1; k[3] = 1; end  // TRUE VIDEO+C Ctrl+C
        11: k[1] = 1;                   // z (held)
        12: k[10] = 1;                  // q
        default: k = '0;
        endcase
        return k;
    endfunction
    // +keymenu instead: keys for the NMI menu test (down, A, C, S, Esc)
    function automatic logic [55:0] chord_menu(input int n);
        logic [55:0] k = '0;
        case (n)
        0: k[55] = 1;                   // DOWN
        1: k[5] = 1;                    // A
        2: k[3] = 1;                    // C
        3: k[6] = 1;                    // S
        4: k[46] = 1;                   // BREAK (Esc)
        10: k[13] = 1;                  // R (+keyrestart: restart from the menu)
        default: k = '0;
        endcase
        return k;
    endfunction
    // +keyrestart: just R, once
    always @(posedge clk) if (($test$plusargs("keymenu") && key_step < 5 || $test$plusargs("keyrestart") && key_step < 1)
                              && cycles >= key_at) begin
        key_t <= key_t + 1;
        if (key_t == 0) next_keys <= chord_menu($test$plusargs("keyrestart") ? 10 : key_step);
        else if (key_t == 1500000) next_keys <= '0;
        else if (key_t == 2500000) begin key_t <= 0; key_step <= key_step + 1; end
    end
    always @(posedge clk) if ($test$plusargs("keytest") && cycles >= key_at && key_step < 13) begin
        key_t <= key_t + 1;
        if (key_t == 0) next_keys <= chord(key_step);
        else if (key_t == (key_step == 11 ? 30000000 : 1500000)) next_keys <= '0;
        else if (key_t == (key_step == 11 ? 31000000 : 2500000)) begin key_t <= 0; key_step <= key_step + 1; end
    end
    // +script=<keys>: one step every 2.5M cycles from +keyat. M K S R C D A B =
    // that key, / = ENTER, v = DOWN, @ = NMI button, ! = RESET, _ = nothing
    string script;
    logic script_nmi = 1'b0, script_rst = 1'b0;
    initial if (!$value$plusargs("script=%s", script)) script = "";
    always @(posedge clk) begin
        script_rst <= 1'b0;
        if (cycles >= key_at && key_step < script.len()) begin
            key_t <= key_t + 1;
            if (key_t == 0) begin
                next_keys <= '0;
                case (script[key_step])
                "M": next_keys[37] <= 1;  "K": next_keys[32] <= 1;  "S": next_keys[6] <= 1;
                "R": next_keys[13] <= 1;  "C": next_keys[3] <= 1;   "D": next_keys[7] <= 1;
                "A": next_keys[5] <= 1;   "B": next_keys[39] <= 1;  "/": next_keys[30] <= 1;
                "v": next_keys[55] <= 1;
                "@": script_nmi <= 1;
                "!": script_rst <= 1;
                default: ;
                endcase
            end else if (key_t == 1000000) script_nmi <= 0;
            else if (key_t == 1500000) next_keys <= '0;
            else if (key_t == 2500000) begin key_t <= 0; key_step <= key_step + 1; end
        end
    end
    string line = "";
    initial begin
        if (!$value$plusargs("cycles=%d", max_cycles)) max_cycles = 20_000_000;
        for (int i = 0; i < (1<<21); i++) ram.mem[i] = 16'h0;
        if ($test$plusargs("nextload")) begin
            use_loader = 1;
            load_rom("bios.rom", 32'h00000);
            load_rom("vgabios.rom", 32'h10000);
        end else if ($test$plusargs("nextoffset")) begin
            use_loader = 1;
            load_rom("bios.rom", 32'h40000);
            load_rom("vgabios.rom", 32'h50000);
        end else begin
            begin string bf; if (!$value$plusargs("bios=%s", bf)) bf = "bios.rom"; load_rom(bf, 32'hF0000); end
            load_rom("vgabios.rom", 32'hC0000);
        end
        // option ROM (e.g. sddisk.rom): at C8000, or in page 6 for the loader to copy
        begin string f; if ($value$plusargs("optrom=%s", f))
            load_rom(f, $test$plusargs("nextload") ? 32'h18000 : $test$plusargs("nextoffset") ? 32'h58000 : 32'hC8000); end
        begin string f; if ($value$plusargs("optrom2=%s", f)) load_rom(f, 32'hD0000); end
        repeat (10) @(posedge clk); reset0 <= 0;
        repeat (10) @(posedge clk); tb_boot_done <= 1;
    end

    always @(posedge clk) begin
        cycles++;
        if (dbg_char_valid) begin
            if (dbg_char == 8'h0A) begin $display("[%0d] BIOS: %s", cycles, line); line = ""; end
            else if (dbg_char != 8'h0D) line = {line, string'(dbg_char)};
        end
        if ($test$plusargs("kbctrace") && (dut.iobus_write && (dut.iobus_address == 16'h0060 || dut.iobus_address == 16'h0064 || dut.iobus_address == 16'h0314) || dut.iobus_read && dut.iobus_address == 16'h0060))
            $display("[%0d] KBC %s %h %h", cycles, dut.iobus_write ? "out" : "in", dut.iobus_address, dut.iobus_writedata);
        if ($test$plusargs("sbtrace")) begin
            if (dut.opl_snd > opl_max) opl_max = dut.opl_snd;
            if (dut.opl_snd < opl_min) opl_min = dut.opl_snd;
            if (cycles % 1_000_000 == 0 && opl_max != opl_min) begin
                $display("[%0d] OPL output range %0d..%0d", cycles, opl_min, opl_max);
                opl_max = 0; opl_min = 0;
            end
        end
        if ($test$plusargs("sbtrace") && dut.sb_dack)
            $display("[%0d] SB play %h (DMA %h)", cycles, dut.sb_ddata, {dut.dm_addr, 2'b00});
        if (dut.iobus_write && dut.iobus_address == 16'h0080 && dut.iobus_writedata != 8'h00)
            $display("[%0d] POST %02h", cycles, dut.iobus_writedata);
        if ($test$plusargs("nmitrace") && (dut.cpu.nmi_edge || dut.cpu.nmi_accept_boundary || dut.cpu.nmi_pending && cycles % 100000 == 0))
            $display("[%0d] NMI edge=%b acc=%b pend=%b blk=%b CS:EIP=%h:%h", cycles, dut.cpu.nmi_edge, dut.cpu.nmi_accept_boundary, dut.cpu.nmi_pending, dut.cpu.nmi_blocked, dbg_cs, dbg_eip);
        if ($test$plusargs("intatrace") && (dut.cpu.uc_exec && dut.cpu.uc_aluop == z386_pkg::ALUJMP_CINTLA || dut.cpu_inta != intatr_prev || dut.interrupt_done))
            $display("[%0d] INTA cintla=%b inta=%b done=%b intr=%b inh=%b pend=%b", cycles, dut.cpu.uc_exec && dut.cpu.uc_aluop == z386_pkg::ALUJMP_CINTLA, dut.cpu_inta, dut.interrupt_done, dut.cpu_intr, dut.cpu.intr_latch_inhibit, dut.cpu.intr_pending);
        intatr_prev <= dut.cpu_inta;
        if (cycles % 1_000_000 == 0) $display("[%0d] CS:EIP=%h:%h", cycles, dbg_cs, dbg_eip);
        if (cycles >= max_cycles) begin
            dump_text();
            if ($test$plusargs("osddump")) begin     // the NMI menu overlay's text
                string l;
                $display("---- OSD text ----");
                for (int r = 0; r < 20; r++) begin
                    l = "";
                    for (int c = 0; c < 40; c++) begin
                        byte ch = dut.osd.text[r * 40 + c] & 8'h7F;
                        l = {l, string'((ch < 32) ? 8'h20 : ch)};
                    end
                    $display("|%s|", l);
                end
            end
            $finish;
        end
    end

    // Frame capture from the video outputs: from +capture=<cycle>, the next
    // whole frame (video_frame to video_frame) of active pixels to frame.ppm.
    longint capture_at; int state_cap = 0; int x = 0, w = 0, rows = 0;
    reg de_d = 0;
    reg [17:0] frame [0:511][0:639];
    initial if (!$value$plusargs("capture=%d", capture_at)) capture_at = -1;
    always @(posedge clk) begin
        if (capture_at >= 0 && cycles >= capture_at && vce) begin
            de_d <= vde;
            if (state_cap == 0 && vframe) begin state_cap = 1; rows = 0; x = 0; end
            else if (state_cap == 1 && vframe) begin
                int fd; fd = $fopen("frame.ppm", "w");
                $fwrite(fd, "P3\n%0d %0d\n255\n", w, rows);
                for (int j = 0; j < rows; j++) for (int i = 0; i < w; i++)
                    $fwrite(fd, "%0d %0d %0d\n", {frame[j][i][17:12], frame[j][i][17:16]}, {frame[j][i][11:6], frame[j][i][11:10]}, {frame[j][i][5:0], frame[j][i][5:4]});
                $fclose(fd); $display("[%0d] captured %0dx%0d frame", cycles, w, rows);
                state_cap = 2; capture_at = -1;
            end
            if (state_cap == 1) begin
                if (vde) begin if (rows < 512 && x < 640) frame[rows][x] = {vr, vg, vb}; x++; end
                else if (de_d) begin w = x; x = 0; rows++; end
            end
        end
    end

    // +redwatch=<cycle>: from there on, count frames that show red pixels
    // (flip.asm: red is only ever drawn on the hidden page)
    longint red_at; int red_px = 0, red_frames = 0, all_frames = 0;
    initial if (!$value$plusargs("redwatch=%d", red_at)) red_at = -1;
    always @(posedge clk) if (red_at >= 0 && cycles >= red_at && vce) begin
        if (vframe) begin
            all_frames++;
            if (red_px != 0) red_frames++;
            red_px = 0;
            if (all_frames % 10 == 0) $display("[%0d] REDWATCH: %0d of %0d frames show red", cycles, red_frames, all_frames);
        end else if (vde && vr > 6'd30 && vg < 6'd10) red_px++;
    end

    // Video path probe (+vprobe)
    longint t_req = 0, t_max = 0, n_late = 0, n_req = 0, n_done = 0, n_pix = 0, n_nz = 0, n_vv = 0, n_stall = 0;
    always @(posedge clk) if ($test$plusargs("vprobe")) begin
        if (dut.sl_req) n_req++;
        if (cycles == 8_000_000) begin t_max = 0; n_late = 0; end
        if (dut.sl_req) t_req = cycles;
        if (dut.sl_done) begin n_done++; if (cycles - t_req > t_max) t_max = cycles - t_req; end
        if (dut.scanout.phase && dut.scanout.hc == 0 && dut.scanout.src_ok && dut.scanout.nl <= dut.scanout.src) n_late++;
        if (dut.vga_pix_ce && dut.vga_pix_blank_n) begin n_pix++; if (dut.vga_pix_r|dut.vga_pix_g|dut.vga_pix_b) n_nz++; end
        if (dut.vv_ack) n_vv++;
        if (dut.vga.vid_stall) n_stall++;
        if (cycles % 1_000_000 == 0)
            $display("[%0d] vprobe w=%0d h=%0d req=%0d done=%0d pix=%0d nz=%0d vv=%0d stall=%0d nl=%0d busy=%0d sdis=%0d tmax=%0d late=%0d",
                cycles, dut.sl_width, dut.sl_height, n_req, n_done, n_pix, n_nz, n_vv, n_stall,
                dut.scanout.nl, dut.scanout.busy, dut.vga.seq_screen_disable, t_max, n_late);
    end

    always @(posedge clk) if ($test$plusargs("vtrace") && cycles >= 8_000_000 && cycles < 8_040_000 && cycles % 250 == 0)
        $display("[%0d] vt busy=%0d rce=%0d stall=%0d dot=%0d h=%0d v=%0d htot=%0d hde=%0d blank_n=%0d timer=%0d sdis=%0d vgablank=%0d hdisp=%0d bstart=%0d",
            cycles, dut.vga.scanline_busy, dut.vga.render_ce, dut.vga.vid_stall, dut.vga.dot_cnt, dut.vga.horiz_cnt, dut.vga.vert_cnt,
            dut.vga.horiz_total, dut.vga.hde, dut.vga.vga_blank_n, dut.vga.scanline_timer, dut.vga.seq_screen_disable,
            dut.vga.vgareg_blank, dut.vga.crtc_horizontal_display_size, dut.vga.crtc_horizontal_blanking_start);

    // Text screen from the VGA planes (chars in plane 0, attributes in plane 1)
    task automatic dump_text();
        $display("---- text screen (plane 0 at B8000 odd/even) ----");
        for (int r = 0; r < 25; r++) begin
            string s = "";
            for (int c = 0; c < 80; c++) begin
                // plane word n is at SRAM byte 0x3C0000 + 4n: 16-bit words 2n and 2n+1
                reg [7:0] ch; ch = ram.mem[(32'h3C0000 >> 1) + 2*(2*(r*80 + c))][7:0];
                s = {s, (ch >= 8'h20 && ch < 8'h7F) ? string'(ch) : " "};
            end
            $display("|%s|", s);
        end
    endtask

    // CPU speed bench markers (port E4)
    longint bt=0, bi=0, bn=0, brd=0, bif=0, bvv=0, bq=0; int bid=-1; longint nrd=0,nif=0,nvv=0,nq=0,nwr=0,bwr=0;
    always @(posedge clk) begin
        if (dut.cpu.i_pop) bn++;
        if (dut.cpu.icache_req_valid && dut.cpu.icache_cpu_ready) nif++;
        if (dut.cpu.dcache_cpu_req && dut.cpu.dcache_cpu_ready) begin if (dut.cpu.dcache_req_write) nwr++; else nrd++; end
        if (dut.vv_ack) nvv++;
        if (dut.cpu.decq_empty) nq++;
        if (dut.iobus_write && dut.iobus_address == 16'h00E4) begin
            if (bid > 0 || dut.iobus_writedata >= 8'hFC) $display("BENCH %0d cyc=%0d ins=%0d rd=%0d wr=%0d if=%0d vv=%0d decempty=%0d", bid, cycles-bt, bn-bi, nrd-brd, nwr-bwr, nif-bif, nvv-bvv, nq-bq);
            bid = dut.iobus_writedata; bt = cycles; bi = bn; brd=nrd; bwr=nwr; bif=nif; bvv=nvv; bq=nq;
            if (bid >= 8'hFC) begin $display("DHRY end code %h", bid); $finish; end
        end
    end
endmodule
