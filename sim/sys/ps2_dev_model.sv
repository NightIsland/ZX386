// Behavioural PS/2 device for the system simulation: a mouse (KEYBOARD=0) or
// a keyboard (KEYBOARD=1) on the board's PS/2 port. Open drain: the lines seen
// are clk = clk_drv & host_clk, dat = dat_drv & host_dat (done in the tb).
//
// Mouse: FF -> FA AA 00, F2 -> FA 00, E9 -> FA + 3 status bytes, EB -> FA +
// packet, F3/E8 take an argument byte, everything else FA. After F4 (enable
// reporting) it sends a movement packet every MOVE_EVERY cycles: dx +5,
// dy +3 (up), left button down in every other packet.
// +ps2rate=<cycles> changes MOVE_EVERY; +ps2still=<cycle> +ps2until=<cycle>:
// not moved between these.
// Keyboard: FF -> FA AA, F2 -> FA AB 83, ED/F3 take an argument, others FA.
// Bit time is 2 * HALF cycles (60 us at 50 MHz: 16.7 kHz).
module ps2_dev_model #(
    parameter int HALF       = 1500,
    parameter int BAT_CYCLES = 200_000,       // reset self test (500 ms on real mice)
    parameter longint MOVE_EVERY = 2_000_000
) (
    input  logic clk,
    input  logic host_clk,                    // the lines as they are (wired AND)
    input  logic host_dat,
    output logic clk_drv = 1'b1,
    output logic dat_drv = 1'b1
);

bit KEYBOARD = 1'b0;                          // +ps2kbd: a keyboard
initial KEYBOARD = $test$plusargs("ps2kbd");
logic [7:0] q[$];                             // bytes to send
logic       streaming = 1'b0;
logic       want_arg  = 1'b0;
logic       lbutton   = 1'b0;
int         npackets  = 0;
longint     now       = 0;
always @(posedge clk) now <= now + 1;

task automatic wait_cycles(input int n);
    repeat (n) @(posedge clk);
endtask

// device -> host, one byte; returns 0 if the host inhibited us part way
task automatic send(input logic [7:0] b, output bit ok);
    logic [10:0] f;
    f = {1'b1, ~^b, b, 1'b0};
    ok = 1;
    for (int i = 0; i < 11; i++) begin
        if (!host_clk) begin ok = 0; dat_drv = 1'b1; return; end
        dat_drv = f[i];
        wait_cycles(HALF / 2);
        clk_drv = 1'b0;
        wait_cycles(HALF);
        clk_drv = 1'b1;
        wait_cycles(HALF / 2);
    end
    dat_drv = 1'b1;
    wait_cycles(HALF * 2);
endtask

// host -> device: called once the host has released clk with dat low
task automatic receive(output logic [7:0] b);
    logic [8:0] r;
    for (int i = 0; i < 9; i++) begin         // 8 data bits + parity
        wait_cycles(HALF / 2);
        clk_drv = 1'b0;
        wait_cycles(HALF);
        clk_drv = 1'b1;
        wait_cycles(HALF / 2);
        r[i] = host_dat;
    end
    wait_cycles(HALF / 2);                    // stop bit
    clk_drv = 1'b0;
    wait_cycles(HALF);
    clk_drv = 1'b1;
    wait_cycles(HALF / 2);
    dat_drv = 1'b0;                           // ack
    wait_cycles(HALF / 2);
    clk_drv = 1'b0;
    wait_cycles(HALF);
    clk_drv = 1'b1;
    dat_drv = 1'b1;
    b = r[7:0];
    if (^r != 1'b1) $display("PS2DEV: parity error on %02x", b);
endtask

task automatic command(input logic [7:0] c);
    $display("PS2DEV: %s got %02x", KEYBOARD ? "keyboard" : "mouse", c);
    q.push_back(8'hFA);
    if (want_arg) begin want_arg = 1'b0; return; end
    case (c)
    8'hFF: begin
        streaming = 1'b0;
        q.push_back(8'h01);                   // marker: BAT delay (not sent)
        q.push_back(8'hAA);
        if (!KEYBOARD) q.push_back(8'h00);
    end
    8'hF2: if (KEYBOARD) begin q.push_back(8'hAB); q.push_back(8'h83); end
           else q.push_back(8'h00);
    8'hF4: if (!KEYBOARD) streaming = 1'b1;
    8'hF5: if (!KEYBOARD) streaming = 1'b0;
    8'hF6: if (!KEYBOARD) streaming = 1'b0;
    8'hE9: if (!KEYBOARD) begin q.push_back(streaming ? 8'h20 : 8'h00); q.push_back(8'h02); q.push_back(8'h64); end
    8'hEB: if (!KEYBOARD) begin q.push_back(8'h08); q.push_back(8'h00); q.push_back(8'h00); end
    8'hF3, 8'hE8, 8'hED: want_arg = 1'b1;
    default: ;
    endcase
endtask

initial begin
    logic [7:0] b;
    bit ok;
    longint next_move, move_every, still_from, still_to;
    if (!$value$plusargs("ps2still=%d", still_from)) still_from = 0;
    if (!$value$plusargs("ps2until=%d", still_to)) still_to = 0;
    if (!$value$plusargs("ps2rate=%d", move_every)) move_every = MOVE_EVERY;
    next_move = move_every;
    forever begin
        @(posedge clk);
        if (next_move > 0) next_move--;
        if (!host_clk) begin
            if ($test$plusargs("ps2trace")) $display("PS2DEV: host clk low, dat %0d", host_dat);
            // host request to send: clk held low, then dat low and clk released
            while (!host_clk) @(posedge clk);
            if (!host_dat) begin
                q.delete();
                receive(b);
                command(b);
            end
        end else if (q.size() != 0) begin
            if (q[0] == 8'h01) begin
                void'(q.pop_front());
                wait_cycles(BAT_CYCLES);
            end else begin
                send(q[0], ok);
                if (ok) void'(q.pop_front());
            end
        end else if (streaming && next_move == 0 && !(now >= still_from && now < still_to)) begin
            next_move = move_every;
            lbutton = !lbutton;
            npackets++;
            $display("PS2DEV: mouse packet %0d (dx 5, dy 3, left %0d)", npackets, lbutton);
            q.push_back({4'b0000, 1'b1, 2'b00, lbutton});
            q.push_back(8'd5);
            q.push_back(8'd3);
        end
    end
end

endmodule
