// ZX386: the Next's RESET button, as on other Next cores. A short press
// resets the PC (on release); held for about a second it reboots the FPGA
// into the Next's own core (zx386_reboot.sv). The NMI button is debounced
// and passed on as a level (1 = pressed).

module zx386_buttons #(
    parameter int CLK_HZ = 50_000_000
) (
    input  logic clk,
    input  logic btn_reset_n,           // board pin, 0 = pressed
    input  logic btn_nmi_n,             // board pin, 0 = pressed
    output logic nmi,                   // debounced NMI button, 1 = pressed
    output logic reset_pulse,           // one clock: short press released
    output logic reboot                 // stays 1: long press
);

localparam int DB   = CLK_HZ / 100;     // 10 ms debounce period
localparam int LONG = 100;              // periods: 1 s

logic [2:0]  s = 3'b111;
logic [1:0]  h = 2'b11;
logic        pressed = 1'b0;
logic [$clog2(DB)-1:0] cnt = '0;
logic [6:0]  t = '0;
logic        rb = 1'b0;
assign reboot = rb;
logic [2:0]  ns = 3'b111;
logic [1:0]  nh = 2'b11;
logic        np = 1'b0;
assign nmi = np;

always_ff @(posedge clk) begin
    s <= {s[1:0], btn_reset_n};
    ns <= {ns[1:0], btn_nmi_n};
    reset_pulse <= 1'b0;
    cnt <= (cnt == DB - 1) ? '0 : cnt + 1'b1;
    if (cnt == DB - 1) begin
        h <= {h[0], s[2]};
        nh <= {nh[0], ns[2]};
        if (nh == 2'b00) np <= 1'b1;
        if (nh == 2'b11) np <= 1'b0;
        if (h == 2'b00) pressed <= 1'b1;
        if (h == 2'b11) pressed <= 1'b0;
        if (pressed) begin
            if (t != LONG) t <= t + 7'd1;
            else rb <= 1'b1;
        end else begin
            if (t != 0 && t != LONG) reset_pulse <= 1'b1;
            t <= '0;
        end
    end
end

endmodule
