// Behavioural SD card (SPI mode) for the system simulation: an SDHC card
// whose blocks come from a file (+sdimg=<file>, default sd.img, up to
// SIZE_MB; ARG and DEFFILE change the option's name and the default). Commands: CMD0, CMD8, CMD55/ACMD41, CMD58, CMD16, CMD17, CMD24.
// Writes change the copy in memory only. No CRC checks.
module sd_model #(
    parameter integer SIZE_MB = 64,
    parameter string  ARG = "sdimg=%s",
    parameter string  DEFFILE = "sd.img"
) (
    input      sclk,
    input      mosi,
    input      cs_n,
    output reg miso = 1'b1
);
    localparam integer BYTES = SIZE_MB * 1024 * 1024;
    reg [7:0] mem [0:BYTES-1];
    bit present = 0;

    initial begin
        string f; int fd, n;
        if (!$value$plusargs(ARG, f)) f = DEFFILE;
        fd = $fopen(f, "rb");
        if (fd != 0) begin
            n = $fread(mem, fd);
            $fclose(fd);
            present = 1;
            $display("sd_model: %s, %0d bytes", f, n);
        end else
            $display("sd_model: no %s, card absent", f);
    end

    // response queue
    byte unsigned q[$];
    reg [7:0] rx = 8'hFF, out = 8'hFF;
    int  nbit = 0, obit = 7;
    byte unsigned cmd[6];
    int  ncmd = 0;
    bit  idle = 1, app = 0;
    int  acmd41_n = 0;
    // write state: 0 none, 1 waiting for the start token, 2 data
    int  wstate = 0, wcount = 0;
    longint waddr = 0;

    function automatic void respond_r1(byte unsigned r1);
        q.push_back(8'hFF);                         // NCR
        q.push_back(r1);
    endfunction

    function automatic void do_cmd();
        int unsigned arg = {cmd[1], cmd[2], cmd[3], cmd[4]};
        int c = cmd[0] & 6'h3F;
        bit was_app = app;
        app = 0;
        case (c)
        0:  begin idle = 1; respond_r1(8'h01); end
        8:  begin respond_r1(8'h01); q.push_back(0); q.push_back(0); q.push_back(8'h01); q.push_back(cmd[4]); end
        55: begin app = 1; respond_r1(idle ? 8'h01 : 8'h00); end
        41: if (was_app) begin
                acmd41_n++;
                if (acmd41_n >= 3) idle = 0;
                respond_r1(idle ? 8'h01 : 8'h00);
            end else respond_r1(8'h05);
        58: begin respond_r1(idle ? 8'h01 : 8'h00); q.push_back(8'hC0); q.push_back(8'hFF); q.push_back(8'h80); q.push_back(8'h00); end
        16: respond_r1(8'h00);
        17: begin
                longint a = longint'(arg) * 512;
                respond_r1(8'h00);
                q.push_back(8'hFF); q.push_back(8'hFF);
                q.push_back(8'hFE);
                for (int i = 0; i < 512; i++) q.push_back((a + i < BYTES) ? mem[a + i] : 8'h00);
                q.push_back(8'h12); q.push_back(8'h34);
            end
        24: begin
                waddr = longint'(arg) * 512;
                respond_r1(8'h00);
                wstate = 1;
            end
        default: respond_r1(8'h05);                 // illegal command
        endcase
    endfunction

    always @(posedge cs_n) begin
        nbit = 0; ncmd = 0; obit = 7; out = 8'hFF; miso <= 1'b1;
    end

    always @(posedge sclk) if (!cs_n && present) begin
        rx = {rx[6:0], mosi};
        nbit++;
        if (nbit == 8) begin
            nbit = 0;
            if (wstate == 1) begin
                if (rx == 8'hFE) begin wstate = 2; wcount = 0; end
            end else if (wstate == 2) begin
                if (wcount < 512) begin if (waddr + wcount < BYTES) mem[waddr + wcount] = rx; end
                wcount++;
                if (wcount == 514) begin                // data + CRC
                    wstate = 0;
                    if ($test$plusargs("sdtrace")) begin        // the block's text
                        string t; t = "";
                        for (int i = 0; i < 510; i++)
                            if (mem[waddr + i] > 8'h20 && mem[waddr + i] < 8'h7F) t = {t, string'(mem[waddr + i])};
                            else if (mem[waddr + i] == 8'h0A) t = {t, "|"};
                        $display("%s write block %0d: %s", (ARG == "sdimg=%s") ? "INT" : "EXT", waddr / 512, t);
                    end
                    q.push_back(8'h05);                 // accepted
                    for (int i = 0; i < 8; i++) q.push_back(8'h00);   // busy
                end
            end else if (ncmd == 0) begin
                if (rx[7:6] == 2'b01) begin cmd[0] = rx; ncmd = 1; end
            end else begin
                cmd[ncmd] = rx; ncmd++;
                if (ncmd == 6) begin ncmd = 0; q.delete(); do_cmd(); end
            end
        end
    end

    always @(negedge sclk) if (!cs_n && present) begin
        if (nbit == 0) begin
            out = (q.size() > 0) ? q.pop_front() : 8'hFF;
            obit = 6;
            miso <= out[7];
        end else begin
            miso <= out[obit];
            obit--;
        end
    end
endmodule
