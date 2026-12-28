// Behavioural async SRAM (2M x 16), with WE# rebuilt from the ODDR halves
// and a simple access-time model. Writes commit when WE# rises.
module sram_model #(parameter integer AW = 21, parameter real TAA = 10.0) (
    input            clk,
    input   [AW-1:0] a,
    input     [15:0] dq_from_fpga,
    input            dq_oe,
    output    [15:0] dq_to_fpga,
    input            ce_n, oe_n, we_n_d1, we_n_d2, ub_n, lb_n
);
    reg [15:0] mem [0:(1<<AW)-1];
    // ODDR (SAME_EDGE): D1/D2 sampled at the rising edge; Q = D1 while the
    // clock is high, D2 while low. 0.5 ns output delay avoids zero-time glitches.
    reg q1 = 1'b1, q2 = 1'b1, we_n = 1'b1;
    always @(posedge clk) begin q1 <= we_n_d1; q2 <= we_n_d2; end
    always @(clk) #0.5 we_n = clk ? q1 : q2;
    // Address and byte lanes must be stable for the whole WE# pulse.
    always @(a or ub_n or lb_n) if (!we_n) begin
        $display("SRAM ERROR: address/byte lanes changed during WE# pulse, a=%h", a); errors++;
    end

    integer errors = 0;
    always @(negedge we_n) begin
        if (!dq_oe) begin $display("SRAM ERROR: WE# low while FPGA not driving DQ, a=%h", a); errors++; end
    end
    always @(posedge we_n) begin
        if (!ce_n) begin
            if (!lb_n) mem[a][7:0]  = dq_from_fpga[7:0];
            if (!ub_n) mem[a][15:8] = dq_from_fpga[15:8];
        end
    end
    // Contention: SRAM drives when OE# low and WE# high.
    wire sram_drives = !ce_n && !oe_n && we_n;
    always @(posedge clk) if (sram_drives && dq_oe) begin
        $display("SRAM ERROR: bus contention at a=%h", a); errors++;
    end
    // Read data appears TAA after the address (modelled as at the next negedge,
    // i.e. half a clock, then held). Value captured at the next posedge.
    assign dq_to_fpga = sram_drives ? mem[a] : 16'hzzzz;
endmodule
