`timescale 1ns/1ps
module tb_sram16;
    reg clk = 0; always #10 clk = ~clk;      // 50 MHz
    reg reset_n = 0;
    reg  [31:2] addr = 0; reg [3:0] be = 0; reg [7:0] burstcount = 1; reg [31:0] wdata = 0;
    reg  valid = 0, write = 0;
    wire [31:0] rdata; wire ready, resp_valid;
    wire [20:0] a; wire [15:0] dq_o, dq_i; wire dq_oe, ce_n, oe_n, d1, d2, ub_n, lb_n;

    sram16_ctrl dut(.clk, .reset_n, .addr, .be, .burstcount, .wdata, .rdata, .valid, .ready,
        .write, .resp_valid, .sram_a(a), .sram_dq_o(dq_o), .sram_dq_oe(dq_oe), .sram_dq_i(dq_i),
        .sram_ce_n(ce_n), .sram_oe_n(oe_n), .sram_we_n_d1(d1), .sram_we_n_d2(d2),
        .sram_ub_n(ub_n), .sram_lb_n(lb_n));
    sram_model ram(.clk, .a, .dq_from_fpga(dq_o), .dq_oe, .dq_to_fpga(dq_i),
        .ce_n, .oe_n, .we_n_d1(d1), .we_n_d2(d2), .ub_n, .lb_n);

    reg [7:0] ref_mem [0:(1<<22)-1];
    integer errors = 0, reads = 0, writes = 0, n = 0, cycles = 0, busy_rd = 0;
    reg [31:0] exp_q [$];

    initial begin
        for (int i = 0; i < (1<<21); i++) begin
            ram.mem[i] = 16'($urandom); ref_mem[2*i] = ram.mem[i][7:0]; ref_mem[2*i+1] = ram.mem[i][15:8];
        end
        repeat (3) @(posedge clk); reset_n <= 1;
    end

    // Synchronous master: random requests, held until accepted.
    always @(posedge clk) if (reset_n) begin
        cycles++;
        if (valid && ready) begin
            if (write) begin
                for (int b = 0; b < 4; b++) if (be[b]) ref_mem[{addr[21:2], 2'(b)}] = wdata[8*b +: 8];
                writes++;
            end else begin
                for (int k = 0; k < burstcount; k++) begin
                    reg [21:0] ba; ba = {addr[21:4], addr[3:2] + 2'(k), 2'b00};
                    exp_q.push_back({ref_mem[ba+3], ref_mem[ba+2], ref_mem[ba+1], ref_mem[ba]});
                end
                reads += burstcount;
            end
            n++;
        end
        if (!valid || ready) begin
            if (n >= 30000) valid <= 0;
            else if ($urandom_range(0, 3) == 0) valid <= 0;          // idle cycles
            else begin
                int kind; reg [21:2] wa;
                kind = $urandom_range(0, 9);
                wa = (kind < 8) ? 20'($urandom_range(0, 255)) : 20'($urandom);
                valid <= 1; addr <= {10'h0, wa};
                if (kind < 5) begin
                    write <= 1; be <= 4'($urandom_range(1, 15)); wdata <= $urandom; burstcount <= 1;
                end else begin
                    write <= 0; burstcount <= (kind == 9 || kind == 7) ? 8'd4 : 8'd1;
                end
            end
        end
        if (n >= 30000 && !valid && ready && exp_q.size() == 0) begin
            errors += ram.errors;
            $display("RESULT: %0d requests, %0d writes, %0d DWORD reads, %0d cycles, %0d errors",
                     n, writes, reads, cycles, errors);
            $finish;
        end
    end

    always @(posedge clk) if (resp_valid) begin
        if (exp_q.size() == 0) begin $display("%0t ERROR: unexpected response", $time); errors++; end
        else begin
            reg [31:0] e; e = exp_q.pop_front();
            if (rdata !== e) begin errors++; if (errors < 10) $display("%0t ERROR: read got %h expected %h", $time, rdata, e); end
        end
    end
endmodule
