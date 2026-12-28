// ZX386: the ZX Spectrum Next's own keyboard as a PC keyboard.
//
// keys[55:0] is the Next membrane (1 = pressed), as zx386_membrane.sv gives
// it: index r*5+c for Spectrum half-row r (A8+r) bit c, then 40+i for the
// Next's extra keys (ext bit i). Each key maps to a PC key, sent to the
// keyboard controller (ps2.v) as a PS/2 keyboard would: scan code set 2,
// E0/F0 prefixes, typematic repeat of the last key held. The output is a
// device-side PS/2 clock and data pair (1 = released) to AND with the real
// PS/2 port's lines, so a PS/2 keyboard still works alongside.
//
// Keys (see boards/zxnext/README.md):
//   letters, digits, SPACE, ENTER, ; " , .   same keys
//   CAPS SHIFT    Shift              SYMBOL SHIFT + key   its red legend
//   BREAK  Esc    EDIT  Tab          DELETE  Backspace    CAPS LOCK  Caps Lock
//   TRUE VIDEO    Ctrl               INV VIDEO, GRAPH     Alt
//   cursor keys   arrows
//   EXTEND + 1..9, 0    F1..F10      EXTEND + Q, W        F11, F12
//   EXTEND + UP / DOWN / LEFT / RIGHT     Page Up / Page Down / Home / End
//   EXTEND + DELETE  Del             EXTEND + EDIT        Insert

module zx386_keys #(
    parameter int CLK_HZ    = 50_000_000,
    parameter int REP_DELAY = CLK_HZ / 2,       // typematic delay (500 ms)
    parameter int REP_RATE  = CLK_HZ / 12       // then about 12 per second
) (
    input  logic        clk,
    input  logic        rst_n,
    input  logic [55:0] keys,
    input  logic        host_clk,               // ps2.v's clock output (0 = inhibit)
    input  logic        host_dat,               // ps2.v's data output (0 = pull low)
    output logic        kb_clk,                 // device clock (1 = released)
    output logic        kb_dat                  // device data (1 = released)
);

// ---------------------------------------------------------------------------
// PC keys

localparam int NV = 78;
typedef enum logic [6:0] {
    V_NONE = 7'd127,
    V_SHIFT = 7'd0, V_CTRL, V_ALT, V_ESC, V_BKSP, V_TAB, V_CAPS, V_ENTER, V_SPACE,
    V_A, V_B, V_C, V_D, V_E, V_F, V_G, V_H, V_I, V_J, V_K, V_L, V_M,
    V_N, V_O, V_P, V_Q, V_R, V_S, V_T, V_U, V_V, V_W, V_X, V_Y, V_Z,
    V_0, V_1, V_2, V_3, V_4, V_5, V_6, V_7, V_8, V_9,
    V_MINUS, V_EQUAL, V_GRAVE, V_LBR, V_RBR, V_BSLASH, V_SEMI, V_QUOTE,
    V_COMMA, V_DOT, V_SLASH,
    V_F1, V_F2, V_F3, V_F4, V_F5, V_F6, V_F7, V_F8, V_F9, V_F10, V_F11, V_F12,
    V_UP, V_DOWN, V_LEFT, V_RIGHT, V_HOME, V_END, V_PGUP, V_PGDN, V_INS, V_DEL
} vk_t;

// set 2 code, bit 8 = E0 prefix
function automatic logic [8:0] vk_code(input logic [6:0] v);
    case (v)
    V_SHIFT: vk_code = 9'h012;  V_CTRL:  vk_code = 9'h014;  V_ALT:   vk_code = 9'h011;
    V_ESC:   vk_code = 9'h076;  V_BKSP:  vk_code = 9'h066;  V_TAB:   vk_code = 9'h00D;
    V_CAPS:  vk_code = 9'h058;  V_ENTER: vk_code = 9'h05A;  V_SPACE: vk_code = 9'h029;
    V_A: vk_code = 9'h01C; V_B: vk_code = 9'h032; V_C: vk_code = 9'h021; V_D: vk_code = 9'h023;
    V_E: vk_code = 9'h024; V_F: vk_code = 9'h02B; V_G: vk_code = 9'h034; V_H: vk_code = 9'h033;
    V_I: vk_code = 9'h043; V_J: vk_code = 9'h03B; V_K: vk_code = 9'h042; V_L: vk_code = 9'h04B;
    V_M: vk_code = 9'h03A; V_N: vk_code = 9'h031; V_O: vk_code = 9'h044; V_P: vk_code = 9'h04D;
    V_Q: vk_code = 9'h015; V_R: vk_code = 9'h02D; V_S: vk_code = 9'h01B; V_T: vk_code = 9'h02C;
    V_U: vk_code = 9'h03C; V_V: vk_code = 9'h02A; V_W: vk_code = 9'h01D; V_X: vk_code = 9'h022;
    V_Y: vk_code = 9'h035; V_Z: vk_code = 9'h01A;
    V_0: vk_code = 9'h045; V_1: vk_code = 9'h016; V_2: vk_code = 9'h01E; V_3: vk_code = 9'h026;
    V_4: vk_code = 9'h025; V_5: vk_code = 9'h02E; V_6: vk_code = 9'h036; V_7: vk_code = 9'h03D;
    V_8: vk_code = 9'h03E; V_9: vk_code = 9'h046;
    V_MINUS: vk_code = 9'h04E; V_EQUAL: vk_code = 9'h055; V_GRAVE: vk_code = 9'h00E;
    V_LBR:   vk_code = 9'h054; V_RBR:   vk_code = 9'h05B; V_BSLASH: vk_code = 9'h05D;
    V_SEMI:  vk_code = 9'h04C; V_QUOTE: vk_code = 9'h052; V_COMMA: vk_code = 9'h041;
    V_DOT:   vk_code = 9'h049; V_SLASH: vk_code = 9'h04A;
    V_F1: vk_code = 9'h005; V_F2: vk_code = 9'h006; V_F3: vk_code = 9'h004; V_F4: vk_code = 9'h00C;
    V_F5: vk_code = 9'h003; V_F6: vk_code = 9'h00B; V_F7: vk_code = 9'h083; V_F8: vk_code = 9'h00A;
    V_F9: vk_code = 9'h001; V_F10: vk_code = 9'h009; V_F11: vk_code = 9'h078; V_F12: vk_code = 9'h007;
    V_UP:   vk_code = 9'h175; V_DOWN: vk_code = 9'h172; V_LEFT: vk_code = 9'h16B;
    V_RIGHT: vk_code = 9'h174; V_HOME: vk_code = 9'h16C; V_END:  vk_code = 9'h169;
    V_PGUP: vk_code = 9'h17D; V_PGDN: vk_code = 9'h17A; V_INS:  vk_code = 9'h170;
    V_DEL:  vk_code = 9'h171;
    default: vk_code = 9'h000;
    endcase
endfunction

// Next key -> PC key, no shift key held
function automatic logic [6:0] map_plain(input int i);
    case (i)
    1: map_plain = V_Z;  2: map_plain = V_X;  3: map_plain = V_C;  4: map_plain = V_V;
    5: map_plain = V_A;  6: map_plain = V_S;  7: map_plain = V_D;  8: map_plain = V_F;  9: map_plain = V_G;
    10: map_plain = V_Q; 11: map_plain = V_W; 12: map_plain = V_E; 13: map_plain = V_R; 14: map_plain = V_T;
    15: map_plain = V_1; 16: map_plain = V_2; 17: map_plain = V_3; 18: map_plain = V_4; 19: map_plain = V_5;
    20: map_plain = V_0; 21: map_plain = V_9; 22: map_plain = V_8; 23: map_plain = V_7; 24: map_plain = V_6;
    25: map_plain = V_P; 26: map_plain = V_O; 27: map_plain = V_I; 28: map_plain = V_U; 29: map_plain = V_Y;
    30: map_plain = V_ENTER; 31: map_plain = V_L; 32: map_plain = V_K; 33: map_plain = V_J; 34: map_plain = V_H;
    35: map_plain = V_SPACE; 37: map_plain = V_M; 38: map_plain = V_N; 39: map_plain = V_B;
    41: map_plain = V_UP;    42: map_plain = V_CAPS;  43: map_plain = V_ALT;   44: map_plain = V_CTRL;
    45: map_plain = V_ALT;   46: map_plain = V_ESC;   47: map_plain = V_TAB;   48: map_plain = V_SEMI;
    49: map_plain = V_QUOTE; 50: map_plain = V_COMMA; 51: map_plain = V_DOT;   52: map_plain = V_BKSP;
    53: map_plain = V_RIGHT; 54: map_plain = V_LEFT;  55: map_plain = V_DOWN;
    default: map_plain = V_NONE;        // CAPS SHIFT (0), SYMBOL SHIFT (36), EXTEND (40)
    endcase
endfunction

// with EXTEND held
function automatic logic [6:0] map_ext(input int i);
    case (i)
    15: map_ext = V_F1; 16: map_ext = V_F2; 17: map_ext = V_F3; 18: map_ext = V_F4; 19: map_ext = V_F5;
    24: map_ext = V_F6; 23: map_ext = V_F7; 22: map_ext = V_F8; 21: map_ext = V_F9; 20: map_ext = V_F10;
    10: map_ext = V_F11; 11: map_ext = V_F12;
    41: map_ext = V_PGUP; 55: map_ext = V_PGDN; 54: map_ext = V_HOME; 53: map_ext = V_END;
    52: map_ext = V_DEL;  47: map_ext = V_INS;
    default: map_ext = map_plain(i);
    endcase
endfunction

// with SYMBOL SHIFT held: {shift: 00 as is, 01 on, 10 off, 11 no key; key}
function automatic logic [8:0] map_sym(input int i);
    case (i)
    1:  map_sym = {2'b01, V_SEMI};      // Z  :
    2:  map_sym = {2'b01, V_3};         // X  pound sign -> #
    3:  map_sym = {2'b01, V_SLASH};     // C  ?
    4:  map_sym = {2'b10, V_SLASH};     // V  /
    5:  map_sym = {2'b01, V_GRAVE};     // A  ~
    6:  map_sym = {2'b01, V_BSLASH};    // S  |
    7:  map_sym = {2'b10, V_BSLASH};    // D  backslash
    8:  map_sym = {2'b01, V_LBR};       // F  {
    9:  map_sym = {2'b01, V_RBR};       // G  }
    13: map_sym = {2'b01, V_COMMA};     // R  <
    14: map_sym = {2'b01, V_DOT};       // T  >
    15: map_sym = {2'b01, V_1};         // 1  !
    16: map_sym = {2'b01, V_2};         // 2  @
    17: map_sym = {2'b01, V_3};         // 3  #
    18: map_sym = {2'b01, V_4};         // 4  $
    19: map_sym = {2'b01, V_5};         // 5  %
    24: map_sym = {2'b01, V_7};         // 6  &
    23: map_sym = {2'b10, V_QUOTE};     // 7  '
    22: map_sym = {2'b01, V_9};         // 8  (
    21: map_sym = {2'b01, V_0};         // 9  )
    20: map_sym = {2'b01, V_MINUS};     // 0  _
    25: map_sym = {2'b01, V_QUOTE};     // P  "
    26: map_sym = {2'b10, V_SEMI};      // O  ;
    28: map_sym = {2'b10, V_RBR};       // U  ]
    29: map_sym = {2'b10, V_LBR};       // Y  [
    31: map_sym = {2'b10, V_EQUAL};     // L  =
    32: map_sym = {2'b01, V_EQUAL};     // K  +
    33: map_sym = {2'b10, V_MINUS};     // J  -
    34: map_sym = {2'b01, V_6};         // H  ^
    37: map_sym = {2'b10, V_DOT};       // M  .
    38: map_sym = {2'b10, V_COMMA};     // N  ,
    39: map_sym = {2'b01, V_8};         // B  *
    10, 11, 12, 27: map_sym = {2'b11, V_NONE};  // <= <> >= (c): nothing on a PC
    default: map_sym = {2'b00, map_plain(i)};
    endcase
endfunction

// The PC keys the Next's keys hold down now
logic [NV-1:0] want;
always_comb begin
    logic caps, sym, ext, on, off;
    logic [8:0] m;
    logic [6:0] v;
    caps = keys[0];
    sym  = keys[36];
    ext  = keys[40];
    on   = 1'b0;
    off  = 1'b0;
    want = '0;
    for (int i = 0; i < 56; i++) begin
        if (keys[i]) begin
            if (ext)
                m = {2'b00, map_ext(i)};
            else if (sym)
                m = map_sym(i);
            else
                m = {2'b00, map_plain(i)};
            v = m[6:0];
            if (m[8:7] == 2'b01) on = 1'b1;
            if (m[8:7] == 2'b10) off = 1'b1;
            if (v != V_NONE && m[8:7] != 2'b11) want[v] = 1'b1;
        end
    end
    want[V_SHIFT] = (caps | on) & ~off;
end

// ---------------------------------------------------------------------------
// Send the differences between want and what the PC has been told (down),
// shift first, one key at a time; repeat the last key held.

logic [NV-1:0] down;
logic [6:0]    idx;
logic [6:0]    last;                    // last key made (typematic), V_NONE if none
logic [31:0]   rep_cnt;

// byte sender
logic [7:0]  tx_byte;
logic        tx_go, tx_busy;

typedef enum logic [2:0] { S_SCAN, S_E0, S_F0, S_CODE, S_WAIT } sst_t;

// host commands (from the receiver below) and the replies queued for them:
// a BIOS that sets the LEDs (ED) waits, interrupts off, for the FA forever
logic        rx_done;
logic [7:0]  rx_byte;
logic [23:0] resp_q;                    // next reply byte in [7:0]
logic [1:0]  resp_n;
logic        rx_arg;                    // next byte is a command's argument
sst_t        st;
logic [8:0]  code;
logic        brk;

// Shift, Ctrl and Alt changes go first, so that a symbol key that needs
// Shift (or none) is sent after it
wire [6:0] mod_i  = (want[V_SHIFT] != down[V_SHIFT]) ? V_SHIFT :
                    (want[V_CTRL]  != down[V_CTRL])  ? V_CTRL  :
                    (want[V_ALT]   != down[V_ALT])   ? V_ALT   : V_NONE;
wire [6:0] pick   = (mod_i != V_NONE) ? mod_i : idx;
wire [8:0] code_idx  = vk_code(pick);
wire [8:0] code_last = vk_code(last);

always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        down <= '0; idx <= '0; last <= V_NONE; rep_cnt <= '0;
        st <= S_SCAN; tx_go <= 1'b0; tx_byte <= '0; code <= '0; brk <= 1'b0;
        resp_q <= '0; resp_n <= '0; rx_arg <= 1'b0;
    end else begin
        tx_go <= 1'b0;
        if (last != V_NONE && rep_cnt != 0) rep_cnt <= rep_cnt - 1;
        case (st)
        S_SCAN: if (!tx_busy && !tx_go) begin
            if (resp_n != 0) begin
                tx_byte <= resp_q[7:0]; tx_go <= 1'b1;
                resp_q <= {8'h00, resp_q[23:8]}; resp_n <= resp_n - 2'd1;
            end else if (last != V_NONE && !(want[last] && down[last]))
                last <= V_NONE;
            if (last != V_NONE && want[last] && down[last] && rep_cnt == 0) begin
                // typematic: the last key's make code again
                code <= code_last; brk <= 1'b0; rep_cnt <= REP_RATE;
                st <= code_last[8] ? S_E0 : S_CODE;
            end else if (want[pick] != down[pick]) begin
                code <= code_idx;
                brk  <= down[pick];
                down[pick] <= want[pick];
                if (!down[pick] && pick > V_ALT) begin
                    last <= pick; rep_cnt <= REP_DELAY;
                end
                st <= code_idx[8] ? S_E0 : (down[pick] ? S_F0 : S_CODE);
            end else
                idx <= (idx == NV - 1) ? 7'd0 : idx + 7'd1;
        end
        S_E0: if (!tx_busy && !tx_go) begin
            tx_byte <= 8'hE0; tx_go <= 1'b1; st <= brk ? S_F0 : S_CODE;
        end
        S_F0: if (!tx_busy && !tx_go) begin
            tx_byte <= 8'hF0; tx_go <= 1'b1; st <= S_CODE;
        end
        S_CODE: if (!tx_busy && !tx_go) begin
            tx_byte <= code[7:0]; tx_go <= 1'b1; st <= S_SCAN;
        end
        default: st <= S_SCAN;
        endcase
        if (rx_done) begin
            rx_arg <= 1'b0;
            resp_q <= 24'h0000FA; resp_n <= 2'd1;           // ACK
            if (!rx_arg)
                case (rx_byte)
                8'hED, 8'hF0, 8'hF3: rx_arg <= 1'b1;        // LEDs, scan set, rate
                8'hFF: begin resp_q <= 24'h00AAFA; resp_n <= 2'd2; end   // reset: self test ok
                8'hF2: begin resp_q <= 24'h83ABFA; resp_n <= 2'd3; end   // ID: MF2
                8'hEE: resp_q <= 24'h0000EE;                // echo
                default: ;
                endcase
        end
    end
end

// ---------------------------------------------------------------------------
// PS/2 device transmitter: 11 bits (start, 8 data LSB first, odd parity,
// stop) at about 12.5 kHz. Waits while the host holds the clock low and
// starts the byte again if the host pulls it low part-way.

localparam int HALF = CLK_HZ / 25_000;      // 40 us
localparam int QTR  = HALF / 2;

logic [10:0] frame;
logic [3:0]  bitn;
logic [15:0] tmr;
logic [1:0]  ph;                            // 0 set data, 1 clock low, 2 clock high
logic        sending, pending;
logic [7:0]  held;
logic [2:0]  host_s, hdat_s;
// receiver (host to device): the host pulls the clock low, then the data
// (start bit), and lets the clock go; we clock 8 data bits, parity and stop
// in, sampling while the clock is high, then clock the ACK (data low) out.
logic        rx_on;
logic [2:0]  rx_ph;
logic [3:0]  rx_n;
logic [9:0]  rx_sh;
logic [15:0] rx_tmr;

assign tx_busy = pending || sending;

always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        kb_clk <= 1'b1; kb_dat <= 1'b1; sending <= 1'b0; pending <= 1'b0;
        frame <= '0; bitn <= '0; tmr <= '0; ph <= '0; held <= '0; host_s <= 3'b111;
        hdat_s <= 3'b111; rx_on <= 1'b0; rx_ph <= '0; rx_n <= '0; rx_sh <= '0; rx_tmr <= '0;
        rx_done <= 1'b0; rx_byte <= '0;
    end else begin
        host_s <= {host_s[1:0], host_clk};
        hdat_s <= {hdat_s[1:0], host_dat};
        rx_done <= 1'b0;
        if (tx_go) begin
            held <= tx_byte; pending <= 1'b1;
        end
        if (tmr != 0) tmr <= tmr - 1;
        if (rx_tmr != 0) rx_tmr <= rx_tmr - 1;
        if (!rx_on && !host_s[2] && host_s[1] && !hdat_s[2]) begin
            // host lets the clock go with the data low: a command byte comes
            kb_clk <= 1'b1; kb_dat <= 1'b1; sending <= 1'b0;
            pending <= 1'b0;                // a command clears the output
            rx_on <= 1'b1; rx_ph <= 3'd0; rx_n <= 4'd0; rx_tmr <= 16'(HALF);
        end else if (rx_on) begin
            if (!host_s[2] && kb_clk) begin
                rx_on <= 1'b0; kb_clk <= 1'b1; kb_dat <= 1'b1;    // host gave up
            end else if (rx_tmr == 0)
                case (rx_ph)
                3'd0: begin kb_clk <= 1'b0; rx_tmr <= 16'(HALF); rx_ph <= 3'd1; end
                3'd1: begin kb_clk <= 1'b1; rx_tmr <= 16'(QTR);  rx_ph <= 3'd2; end
                3'd2: begin                 // clock high: the host's bit is steady
                    rx_sh[rx_n] <= hdat_s[2];
                    rx_n <= rx_n + 4'd1;
                    rx_tmr <= 16'(QTR);
                    rx_ph <= (rx_n == 4'd9) ? 3'd3 : 3'd0;
                end
                3'd3: begin kb_dat <= 1'b0; rx_tmr <= 16'(QTR);  rx_ph <= 3'd4; end
                3'd4: begin kb_clk <= 1'b0; rx_tmr <= 16'(HALF); rx_ph <= 3'd5; end
                3'd5: begin kb_clk <= 1'b1; rx_tmr <= 16'(QTR);  rx_ph <= 3'd6; end
                default: begin
                    kb_dat <= 1'b1; rx_on <= 1'b0;
                    tmr <= 16'(HALF * 3);   // before any reply
                    if (^rx_sh[8:0]) begin  // odd parity ok
                        rx_byte <= rx_sh[7:0]; rx_done <= 1'b1;
                    end
                end
                endcase
        end else if (!sending) begin
            kb_clk <= 1'b1; kb_dat <= 1'b1;
            if (!host_s[2])
                tmr <= 16'(HALF * 3);       // host inhibit: wait until it lets go
            else if (pending && tmr == 0) begin
                frame <= {1'b1, ~^held, held, 1'b0};
                bitn <= 4'd0; ph <= 2'd0; sending <= 1'b1; pending <= 1'b0;
            end
        end else if (!host_s[2]) begin
            // host took the bus: give it back and send this byte again
            kb_clk <= 1'b1; kb_dat <= 1'b1; sending <= 1'b0; pending <= 1'b1;
            held <= frame[8:1]; tmr <= 16'(HALF * 3);
        end else if (tmr == 0) begin
            case (ph)
            2'd0: begin kb_dat <= frame[bitn]; tmr <= 16'(QTR);  ph <= 2'd1; end
            2'd1: begin kb_clk <= 1'b0;        tmr <= 16'(HALF); ph <= 2'd2; end
            default: begin
                kb_clk <= 1'b1; tmr <= 16'(QTR); ph <= 2'd0;
                if (bitn == 4'd10) begin
                    sending <= 1'b0; kb_dat <= 1'b1;
                    tmr <= 16'(HALF * 2);   // gap before the next byte
                end else
                    bitn <= bitn + 4'd1;
            end
            endcase
        end
    end
end

endmodule
