// zx386_tmds check: decodes every symbol and tracks the line's DC balance.
// Run: sh run.sh
module tb_tmds;
    reg clk = 0; always #5 clk = ~clk;
    reg de = 0; reg [7:0] d = 0; reg [1:0] c = 0;
    wire [9:0] q;
    zx386_tmds dut (.clk(clk), .de(de), .d(d), .c(c), .q(q));
    reg de_d = 0; reg [7:0] d_d = 0; reg [1:0] c_d = 0;
    integer errs = 0, disp = 0, maxdisp = 0, n = 0;
    reg [7:0] dec; reg [7:0] t;
    always @(posedge clk) begin
        de <= ($random & 63) != 0; d <= (n % 3 == 0) ? 8'hFF : $random; c <= $random;
        de_d <= de; d_d <= d; c_d <= c;
        n = n + 1;
        if (n > 2) begin
            if (de_d) begin
                t = q[9] ? ~q[7:0] : q[7:0];
                dec[0] = t[0];
                for (int k = 1; k < 8; k++) dec[k] = q[8] ? (t[k] ^ t[k-1]) : ~(t[k] ^ t[k-1]);
                if (dec != d_d) begin errs++; if (errs < 5) $display("data %h -> %b -> %h", d_d, q, dec); end
                disp = disp + $countones(q) - (10 - $countones(q));
                if (disp > maxdisp) maxdisp = disp; if (-disp > maxdisp) maxdisp = -disp;
            end else begin
                disp = 0;
                if (q != (c_d == 0 ? 10'b1101010100 : c_d == 1 ? 10'b0010101011 : c_d == 2 ? 10'b0101010100 : 10'b1010101011)) errs++;
            end
        end
        if (n == 200000) begin $display("TMDS: %0d errors, max |disparity| %0d bits", errs, maxdisp); $finish; end
    end
endmodule
