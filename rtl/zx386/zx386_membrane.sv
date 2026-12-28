// ZX386: scan the ZX Spectrum Next's keyboard membrane (8 rows x 7 columns).
//
// Drives one row low at a time (open drain, pulled up on the board) for
// about 20 us and reads the columns at the end of it, as the official Next
// scanner (membrane.vhd, with i_cancel_extended_entries = 1) does. The whole
// matrix is sampled into keys about every 5 ms, which also debounces it.
//
// keys[r*5+c] = row r (Spectrum half-row A8+r) column c, c = 0..4;
// keys[40+2r] = row r column 5, keys[41+2r] = row r column 6 (the Next's
// extra keys, in membrane.vhd's o_extended_keys order). 1 = pressed.

module zx386_membrane #(
    parameter int ROW_CLKS = 1024,          // per row
    parameter int SAMPLE_BITS = 18          // keys updated every 2^18 clocks
) (
    input  logic        clk,
    input  logic        rst_n,
    output logic [7:0]  row_n,              // 0 = drive this row low, 1 = Z
    input  logic [6:0]  col_n,              // 0 = key pressed in the driven row
    output logic [55:0] keys
);

logic [$clog2(ROW_CLKS)-1:0] div;
logic [3:0]  ph;                            // row 0..7, 8 = gap
logic [6:0]  col_s1, col_s2;
logic [6:0]  work [8];
logic [6:0]  mat  [8];
logic [SAMPLE_BITS-1:0] smp;

always_comb
    for (int r = 0; r < 8; r++) row_n[r] = !(ph == 4'(r));

always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        div <= '0; ph <= 4'd0; col_s1 <= '1; col_s2 <= '1; smp <= '0; keys <= '0;
        for (int r = 0; r < 8; r++) begin work[r] <= '1; mat[r] <= '1; end
    end else begin
        col_s1 <= col_n;
        col_s2 <= col_s1;
        div <= div + 1'b1;
        if (div == '1) begin
            if (ph == 4'd8) begin
                for (int r = 0; r < 8; r++) mat[r] <= work[r];
                ph <= 4'd0;
            end else begin
                work[ph[2:0]] <= col_s2;
                ph <= ph + 4'd1;
            end
        end
        smp <= smp + 1'b1;
        if (smp == '1)
            for (int r = 0; r < 8; r++) begin
                for (int c = 0; c < 5; c++) keys[r*5+c] <= !mat[r][c];
                keys[40+2*r] <= !mat[r][5];
                keys[41+2*r] <= !mat[r][6];
            end
    end
end

endmodule
