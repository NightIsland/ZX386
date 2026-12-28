// ZX386 SD card port: an SPI master with a 512-byte sector buffer, driven by
// the disk option ROM (sw/sdrom). I/O ports (base 0x300):
//
//   +0 DATA  write: send the byte, read the answer into DATA (one SPI byte)
//            read:  the last byte received
//   +1 CTRL  bit 0: CS0 asserted, bit 1: CS1 asserted (the two card slots;
//            on a KS3 the boot card is CS1). Read: bit 7 busy, bits 1:0 as
//            written
//   +2 CMD   write 0: buffer pointer to 0; 1: receive 512 bytes into the
//            buffer (sending FF); 2: send the 512 buffer bytes. Both start
//            with the pointer at 0 and leave it at 0. Read: as CTRL
//   +3 DIV   SPI clock half period - 1, in system clocks: 62 (reset value)
//            is 397 kHz at 50 MHz for card start-up, 0 is 25 MHz
//   +4..+7   BUF  read / write the buffer byte at the pointer, then advance
//            it. All four ports are the buffer, so INSW / INSD / OUTSD on
//            port +4 move 2 or 4 bytes in order.
//
// SPI mode 0: MOSI changes after the falling edge, MISO is sampled one
// system clock after the rising edge (MISO is registered every clock and the
// bit is taken at the next falling edge).
module zx386_sd (
    input             clk,
    input             reset,

    input             io_cs,            // registered select for ports 0x300-0x307
    input       [2:0] io_address,
    input             io_read,
    input             io_write,
    input       [7:0] io_writedata,
    output reg  [7:0] io_readdata,

    output reg        sd_sclk,
    output reg        sd_mosi,
    input             sd_miso,
    output            sd_cs0_n,
    output            sd_cs1_n
);

reg  [1:0] cs_r;
reg  [7:0] div;
reg  [7:0] dcnt;
reg  [7:0] tx, rx, data_r;
reg  [3:0] bits;            // falling edges still to come in this byte
reg        xfer;            // a byte is on the wire
reg  [1:0] burst;           // 0 none, 1 receive, 2 send
reg  [9:0] bcount;          // bytes left in the burst
reg  [8:0] ptr;
reg        miso_r;
reg        gap;             // one clock for buf_q to follow ptr before a burst byte

reg  [7:0] buf_mem [0:511];
reg  [7:0] buf_q;           // buf_mem[ptr], one clock behind ptr

assign sd_cs0_n = !cs_r[0];
assign sd_cs1_n = !cs_r[1];

wire busy = xfer || (burst != 2'd0);
wire tick = (dcnt == 8'd0);

wire cpu_rd  = io_read  && io_cs;
wire cpu_wr  = io_write && io_cs;
wire buf_acc = io_address[2];

// Buffer RAM: one write port (CPU or burst receive), read at ptr.
reg        bw_en;
reg  [8:0] bw_addr;
reg  [7:0] bw_data;
always @(posedge clk) begin
    if (bw_en) buf_mem[bw_addr] <= bw_data;
    buf_q <= buf_mem[ptr];
end

always @(posedge clk) begin
    miso_r <= sd_miso;
    bw_en <= 1'b0;
    if (reset) begin
        cs_r <= 2'b00; div <= 8'd62; dcnt <= 8'd0;
        sd_sclk <= 1'b0; sd_mosi <= 1'b1;
        xfer <= 1'b0; burst <= 2'd0; bcount <= 10'd0; ptr <= 9'd0;
        bits <= 4'd0; tx <= 8'hFF; rx <= 8'hFF; data_r <= 8'hFF;
        io_readdata <= 8'hFF; gap <= 1'b0;
    end else begin
        gap <= 1'b0;
        // ---- CPU side
        if (cpu_rd) begin
            if (buf_acc) begin
                io_readdata <= buf_q;
                ptr <= ptr + 9'd1;
            end else case (io_address[1:0])
                2'd0: io_readdata <= data_r;
                2'd3: io_readdata <= div;
                default: io_readdata <= {busy, 5'd0, cs_r};
            endcase
        end
        if (cpu_wr && !busy) begin
            if (buf_acc) begin
                bw_en <= 1'b1; bw_addr <= ptr; bw_data <= io_writedata;
                ptr <= ptr + 9'd1;
            end else case (io_address[1:0])
                2'd0: begin                     // one byte
                    tx <= io_writedata; sd_mosi <= io_writedata[7];
                    bits <= 4'd8; xfer <= 1'b1; dcnt <= div;
                end
                2'd1: cs_r <= io_writedata[1:0];
                2'd2: begin
                    ptr <= 9'd0;
                    gap <= 1'b1;
                    if (io_writedata[1:0] == 2'd1 || io_writedata[1:0] == 2'd2) begin
                        burst <= io_writedata[1:0];
                        bcount <= 10'd512;
                    end
                end
                2'd3: div <= io_writedata;
            endcase
        end

        // ---- burst: start the next byte when the wire is free
        if (burst != 2'd0 && !xfer) begin
            if (bcount == 10'd0) begin
                burst <= 2'd0;
                ptr <= 9'd0;
            end else if (!gap) begin
                // buf_q holds buf_mem[ptr] (ptr has been stable for a clock)
                tx <= (burst == 2'd2) ? buf_q : 8'hFF;
                sd_mosi <= (burst == 2'd2) ? buf_q[7] : 1'b1;
                bits <= 4'd8; xfer <= 1'b1; dcnt <= div;
            end
        end

        // ---- SPI engine
        if (xfer) begin
            if (!tick)
                dcnt <= dcnt - 8'd1;
            else begin
                dcnt <= div;
                if (!sd_sclk) begin
                    sd_sclk <= 1'b1;            // rising: the card samples MOSI
                end else begin
                    sd_sclk <= 1'b0;            // falling: take MISO, next MOSI bit
                    rx <= {rx[6:0], miso_r};
                    tx <= {tx[6:0], 1'b1};
                    sd_mosi <= tx[6];
                    bits <= bits - 4'd1;
                    if (bits == 4'd1) begin
                        xfer <= 1'b0;
                        sd_mosi <= 1'b1;
                        data_r <= {rx[6:0], miso_r};
                        if (burst != 2'd0) begin
                            gap <= 1'b1;
                            bcount <= bcount - 10'd1;
                            ptr <= ptr + 9'd1;
                            if (burst == 2'd1) begin
                                bw_en <= 1'b1; bw_addr <= ptr; bw_data <= {rx[6:0], miso_r};
                            end
                        end
                    end
                end
            end
        end
    end
end

endmodule
