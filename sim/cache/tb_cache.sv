`timescale 1ns/1ps
// Random test of l1_icache_dm and l1_dcache_dm against a reference memory.
//   * every data read must return the current contents (program order);
//   * an instruction line may only hold an old byte if that byte was stored
//     no earlier than the cycle before the fetch was accepted;
//   * addresses crowd into a few sets and tags, plus the VGA window, the BIOS
//     images (writes dropped) and both sides of the A20 gate.
module tb_cache #(parameter IREG = 0);
    reg clk = 0; always #5 clk = ~clk;
    reg reset = 1, a20 = 1;
    longint cyc = 0; int errors = 0, nrd = 0, nwr = 0, nif = 0, nifhit = 0;

    reg  [31:0] da = 0, dd = 0; reg [3:0] dbe = 0; reg dv = 0, dw = 0;
    wire [31:0] dq, dma, dmd; wire drdy, dresp, dmv, dmw; wire [3:0] dmbe; wire [7:0] dmbc;
    reg  [31:0] ia = 0; reg iv = 0;
    wire [127:0] iq; wire irdy, iresp, imv; wire [31:0] ima; wire [3:0] imbe; wire [7:0] imbc;
    reg  [31:0] mq = 0; reg dmr, imr, dmrv = 0, imrv = 0;
    reg  [31:0] mem [0:(1<<20)-1];               // 4 MB of DWORDs
    reg  [31:0] rf  [0:(1<<20)-1];               // reference
    longint     st  [0:(1<<20)-1];               // time of last store

    function automatic [31:0] pa(input [31:0] a); pa = {a[31:21], a[20] & a20, a[19:0]}; endfunction
    function automatic bit rom(input [31:0] a); rom = a[31:15] == 17'h18 || a[31:16] == 16'hF; endfunction

    // memory: one request at a time, data side first, like z386's arbiter
    int busy = 0, left = 0; reg srcd = 0; reg [31:0] ba = 0;
    wire idle = busy == 0 && left == 0;
    reg hold = 0;                                // request taken this cycle
    always_comb begin
        dmr = idle && hold && dmv; imr = idle && hold && !dmv && imv;
    end
    always @(posedge clk) begin
        dmrv <= 0; imrv <= 0; hold <= idle && !hold && (dmv || imv) && $urandom_range(3) != 0;
        if (dmr && dmw) begin
            if (!rom(pa(dma))) for (int b = 0; b < 4; b++) if (dmbe[b]) mem[pa(dma) >> 2][8*b+:8] <= dmd[8*b+:8];
            busy <= $urandom_range(5);
        end else if (dmr || imr) begin
            srcd <= dmr; ba <= pa(dmr ? dma : ima); left <= dmr ? dmbc : imbc; busy <= $urandom_range(5);
        end else if (busy != 0) busy <= busy - 1;
        else if (left != 0 && $urandom_range(1)) begin
            mq <= mem[ba >> 2]; ba <= {ba[31:4], ba[3:0] + 4'd4}; left <= left - 1;
            if (srcd) dmrv <= 1; else imrv <= 1;
        end
    end

    l1_dcache_dm #(.SET_BITS(5)) d (.clk, .reset, .a20, .cpu_addr(da), .cpu_din(dd), .cpu_dout(dq), .cpu_be(dbe),
        .cpu_valid(dv), .cpu_write(dw), .cpu_ready(drdy), .cpu_resp_valid(dresp),
        .mem_addr(dma), .mem_din(dmd), .mem_dout(mq), .mem_be(dmbe), .mem_burstcount(dmbc),
        .mem_valid(dmv), .mem_write(dmw), .mem_ready(dmr), .mem_resp_valid(dmrv));
    l1_icache_dm #(.SET_BITS(5), .OUT_REG(IREG)) i (.clk, .reset, .a20, .cpu_addr(ia), .cpu_line(iq),
        .cpu_valid(iv), .cpu_ready(irdy), .cpu_resp_valid(iresp),
        .mem_addr(ima), .mem_dout(mq), .mem_be(imbe), .mem_burstcount(imbc), .mem_busy(!idle || hold || dmv),
        .mem_valid(imv), .mem_ready(imr), .mem_resp_valid(imrv),
        .snoop_addr(da), .snoop_valid(dv && dw && drdy));

    function automatic [31:0] raddr();
        reg [31:0] a;
        a = {22'd0, 10'($urandom)} & 32'h1FC;    // few sets
        case ($urandom_range(9))
        0: a |= 32'hA0000; 1: a |= 32'hF0000; 2: a |= 32'hC0000; 3: a |= 32'h100000;
        4: a |= 32'h200; 5: a |= 32'h100200; 6: a |= 32'h3BFE00; default: ;
        endcase
        return a;
    endfunction

    reg rdwait = 0; reg [31:0] rda; reg iwait = 0; reg [31:0] iaa; longint it; reg ichk;
    reg sv = 0; reg [31:0] sa;
    int a20t = 0;
    always @(posedge clk) begin
        cyc <= cyc + 1;
        if (cyc == 5) reset <= 0;
        // data side
        if (dv && drdy) begin
            if (dw) begin
                nwr++;
                if (!rom(pa(da))) begin
                    for (int b = 0; b < 4; b++) if (dbe[b]) rf[pa(da) >> 2][8*b+:8] = dd[8*b+:8];
                    st[pa(da) >> 2] = cyc;
                end
            end else begin rdwait = 1; rda = pa(da); end
            dv <= 0;
        end
        if (dresp) begin
            nrd++;
            if (!rdwait) begin errors++; $display("%0d unexpected data response", cyc); end
            else if (dq !== rf[rda >> 2]) begin errors++; if (errors < 20) $display("%0d read %h: %h, want %h", cyc, rda, dq, rf[rda >> 2]); end
            rdwait = 0;
        end
        // A20 changes only while the data side is quiet (it takes an OUT)
        if (!dv && !rdwait && !dmv && $urandom_range(400) == 0) begin a20 <= !a20; a20t = 3; end
        else if (a20t != 0) a20t--;
        else if ((!dv || drdy) && !rdwait && !(dv && drdy && !dw) && $urandom_range(3) != 0) begin
            // often store next to the line being fetched
            da <= $urandom_range(2) == 0 ? {ia[31:4], 2'($urandom), 2'b00} : raddr();
            dw <= $urandom_range(1); dd <= $urandom; dbe <= 4'($urandom) | 4'(1 << $urandom_range(3)); dv <= 1;
        end
        // instruction side
        if (iresp) begin
            nif++; if (cyc - it <= 2) nifhit++;
            if (!iwait) begin errors++; $display("%0d unexpected line", cyc); end
            else if (ichk) for (int k = 0; k < 4; k++)
                if (iq[32*k+:32] !== rf[(iaa >> 2) + k] && st[(iaa >> 2) + k] < it - 1) begin
                    errors++; if (errors < 20) $display("%0d fetch %h word %0d: %h, want %h (stored %0d, accepted %0d)", cyc, iaa, k, iq[32*k+:32], rf[(iaa >> 2) + k], st[(iaa>>2)+k], it);
                end
            iwait = 0;
        end
        if (iwait && a20t != 0) ichk = 0;        // address itself may have moved
        if (iv && irdy) begin iwait = 1; iaa = pa(ia) & ~32'hF; it = cyc; ichk = a20t == 0; iv <= 0; end
        else if (!iv && !iwait && $urandom_range(3) != 0) begin ia <= raddr(); iv <= 1; end
        if (cyc == 3000000) begin
            $display("RESULT: %0d reads, %0d writes, %0d fetches (%0d quick), %0d errors", nrd, nwr, nif, nifhit, errors);
            $finish;
        end
    end
    initial for (int k = 0; k < (1<<20); k++) begin mem[k] = k * 32'h9E3779B1; rf[k] = mem[k]; st[k] = -10; end
endmodule
