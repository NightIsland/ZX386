// DVI 1.0 TMDS encoder for one channel: 8b/10b with DC balance in the active
// picture, the four control codes in blanking. q bit 0 is sent first.
// One symbol per clock (the pixel clock).
module zx386_tmds (
    input            clk,
    input            de,
    input      [7:0] d,
    input      [1:0] c,         // {C1, C0}: blue carries {VSYNC, HSYNC}
    output reg [9:0] q
);

function automatic [3:0] ones8(input [7:0] v);
    ones8 = v[0] + v[1] + v[2] + v[3] + v[4] + v[5] + v[6] + v[7];
endfunction

// Stage 1: transition-minimised 9-bit word
wire [3:0] n1d = ones8(d);
wire       use_xnor = (n1d > 4'd4) || (n1d == 4'd4 && !d[0]);
wire [8:0] qm;
assign qm[0] = d[0];
genvar i;
generate for (i = 1; i < 8; i = i + 1) begin : g_qm
    assign qm[i] = use_xnor ? ~(qm[i-1] ^ d[i]) : (qm[i-1] ^ d[i]);
end endgenerate
assign qm[8] = ~use_xnor;

// Stage 2: DC balance (DVI 1.0 figure 3-5); cnt is the running disparity
wire signed [4:0] n1 = {1'b0, ones8(qm[7:0])};
wire signed [4:0] n0 = 5'sd8 - n1;
reg  signed [4:0] cnt = 5'sd0;

always @(posedge clk) begin
    if (!de) begin
        cnt <= 5'sd0;
        case (c)
        2'b00:   q <= 10'b1101010100;
        2'b01:   q <= 10'b0010101011;
        2'b10:   q <= 10'b0101010100;
        default: q <= 10'b1010101011;
        endcase
    end else if (cnt == 0 || n1 == n0) begin
        q   <= {~qm[8], qm[8], qm[8] ? qm[7:0] : ~qm[7:0]};
        cnt <= qm[8] ? cnt + (n1 - n0) : cnt + (n0 - n1);
    end else if ((cnt > 0 && n1 > n0) || (cnt < 0 && n0 > n1)) begin
        q   <= {1'b1, qm[8], ~qm[7:0]};
        cnt <= cnt + (qm[8] ? 5'sd2 : 5'sd0) + (n0 - n1);
    end else begin
        q   <= {1'b0, qm[8], qm[7:0]};
        cnt <= cnt - (qm[8] ? 5'sd0 : 5'sd2) + (n1 - n0);
    end
end

endmodule
