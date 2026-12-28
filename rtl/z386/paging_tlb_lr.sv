//
// ZX386: paging_tlb with the entries in distributed (LUT) RAM instead of
// flip-flops (CPU trim step 3, notes/cpu-trim-plan.md).
//
// Same ports and behaviour as paging_tlb: 32 entries, 4 ways x 8 sets, set
// index VPN[2:0], tag VPN[19:3], PLRU replacement per set, an existing entry
// for the same VPN is updated in place, and a CR3 write empties the TLB.
//
// What changes is the storage. Each way keeps its tags and its translations
// (PFN, writable, user, dirty) in small RAMs with one write port and an
// asynchronous read port per lookup (registered lookup, live lookup and the
// update's in-place match), which Vivado builds from RAM32M LUT RAM. The
// valid bits stay in flip-flops so reset and a CR3 write still clear every
// entry at once. paging_tlb's flip-flop array needs ~1,400 flip-flops and an
// 8-to-1 multiplexer per bit per lookup port.
//
// The accessed bit is not stored: nothing reads it back from the TLB.
//
`timescale 1ns/1ns

module paging_tlb_lr
    import z386_pkg::*;
(
    input               clk,
    input               reset_n,

    input        [31:0] linear_addr,
    output reg          hit,
    output reg   [31:0] physical_addr,
    output reg          writable,
    output reg          user,
    output reg          dirty,

    input        [31:0] linear_addr_live,
    output reg          live_hit,
    output reg   [31:0] live_physical_addr,
    output reg          live_writable,
    output reg          live_user,
    output reg          live_dirty,

    input               update_valid,
    input        [19:0] update_vpn,
    input        [19:0] update_pfn,
    input               update_writable,
    input               update_user,
    input               update_dirty,
    input               update_accessed,

    input               invalidate_all
);

// ---------------------------------------------------------------- storage
// Per way: tag (VPN[19:3]) and translation {dirty, user, writable, pfn}.
(* ram_style = "distributed" *) reg [16:0] tag_w0 [0:7];
(* ram_style = "distributed" *) reg [16:0] tag_w1 [0:7];
(* ram_style = "distributed" *) reg [16:0] tag_w2 [0:7];
(* ram_style = "distributed" *) reg [16:0] tag_w3 [0:7];
(* ram_style = "distributed" *) reg [22:0] xl_w0 [0:7];
(* ram_style = "distributed" *) reg [22:0] xl_w1 [0:7];
(* ram_style = "distributed" *) reg [22:0] xl_w2 [0:7];
(* ram_style = "distributed" *) reg [22:0] xl_w3 [0:7];

reg [3:0] valid [0:7];      // [set][way]
reg [2:0] plru  [0:7];      // as in paging_tlb

// ---------------------------------------------------------------- registered lookup
wire [2:0]  lookup_set = linear_addr[14:12];
wire [16:0] lookup_tag = linear_addr[31:15];
wire [3:0]  lookup_valid = valid[lookup_set];

wire hit0 = lookup_valid[0] && (tag_w0[lookup_set] == lookup_tag);
wire hit1 = lookup_valid[1] && (tag_w1[lookup_set] == lookup_tag);
wire hit2 = lookup_valid[2] && (tag_w2[lookup_set] == lookup_tag);
wire hit3 = lookup_valid[3] && (tag_w3[lookup_set] == lookup_tag);

wire [1:0] hit_way = hit0 ? 2'd0 : hit1 ? 2'd1 : hit2 ? 2'd2 : hit3 ? 2'd3 : 2'd0;

wire [22:0] lookup_xl0 = xl_w0[lookup_set];
wire [22:0] lookup_xl1 = xl_w1[lookup_set];
wire [22:0] lookup_xl2 = xl_w2[lookup_set];
wire [22:0] lookup_xl3 = xl_w3[lookup_set];

// ---------------------------------------------------------------- live lookup
// One copy of the live address per way, as in paging_tlb (it is a very
// high-fanout net on the core's slowest path).
(* keep *) wire [31:0] lal_w0 = linear_addr_live;
(* keep *) wire [31:0] lal_w1 = linear_addr_live;
(* keep *) wire [31:0] lal_w2 = linear_addr_live;
(* keep *) wire [31:0] lal_w3 = linear_addr_live;

wire live_hit0 = valid[lal_w0[14:12]][0] && (tag_w0[lal_w0[14:12]] == lal_w0[31:15]);
wire live_hit1 = valid[lal_w1[14:12]][1] && (tag_w1[lal_w1[14:12]] == lal_w1[31:15]);
wire live_hit2 = valid[lal_w2[14:12]][2] && (tag_w2[lal_w2[14:12]] == lal_w2[31:15]);
wire live_hit3 = valid[lal_w3[14:12]][3] && (tag_w3[lal_w3[14:12]] == lal_w3[31:15]);

wire [1:0] live_hit_way = live_hit0 ? 2'd0 : live_hit1 ? 2'd1 :
                          live_hit2 ? 2'd2 : live_hit3 ? 2'd3 : 2'd0;

wire [22:0] live_xl0 = xl_w0[lal_w0[14:12]];
wire [22:0] live_xl1 = xl_w1[lal_w1[14:12]];
wire [22:0] live_xl2 = xl_w2[lal_w2[14:12]];
wire [22:0] live_xl3 = xl_w3[lal_w3[14:12]];

// ---------------------------------------------------------------- outputs
always_comb begin : lookup_out
    reg [22:0] xl;
    hit = hit0 | hit1 | hit2 | hit3;
    case (hit_way)
        2'd0: xl = lookup_xl0;
        2'd1: xl = lookup_xl1;
        2'd2: xl = lookup_xl2;
        default: xl = lookup_xl3;
    endcase
    physical_addr = {xl[19:0], linear_addr[11:0]};
    writable = xl[20];
    user = xl[21];
    dirty = xl[22];
    if (!hit) begin
        physical_addr = linear_addr;
        writable = 1'b1;
        user = 1'b0;
        dirty = 1'b0;
    end
end

always_comb begin : live_out
    reg [22:0] xl;
    reg [11:0] off;
    live_hit = live_hit0 | live_hit1 | live_hit2 | live_hit3;
    case (live_hit_way)
        2'd0: begin xl = live_xl0; off = lal_w0[11:0]; end
        2'd1: begin xl = live_xl1; off = lal_w1[11:0]; end
        2'd2: begin xl = live_xl2; off = lal_w2[11:0]; end
        default: begin xl = live_xl3; off = lal_w3[11:0]; end
    endcase
    live_physical_addr = {xl[19:0], off};
    live_writable = xl[20];
    live_user = xl[21];
    live_dirty = xl[22];
    if (!live_hit) begin
        live_physical_addr = linear_addr_live;
        live_writable = 1'b1;
        live_user = 1'b0;
        live_dirty = 1'b0;
    end
end

// ---------------------------------------------------------------- update
wire [2:0]  update_set = update_vpn[2:0];
wire [16:0] update_tag = update_vpn[19:3];
wire [2:0]  update_plru = plru[update_set];
wire [3:0]  update_valid_set = valid[update_set];

// An entry already holding this VPN is updated in place (see paging_tlb).
wire match0 = update_valid_set[0] && (tag_w0[update_set] == update_tag);
wire match1 = update_valid_set[1] && (tag_w1[update_set] == update_tag);
wire match2 = update_valid_set[2] && (tag_w2[update_set] == update_tag);
wire match3 = update_valid_set[3] && (tag_w3[update_set] == update_tag);

wire [1:0] victim_way = match0 ? 2'd0 :
                        match1 ? 2'd1 :
                        match2 ? 2'd2 :
                        match3 ? 2'd3 :
                        update_plru[0] ? (update_plru[2] ? 2'd3 : 2'd2) :
                                          (update_plru[1] ? 2'd1 : 2'd0);

// The RAMs have no reset; an entry only counts once its valid bit is set, and
// the valid bit is only set together with the write. A write in the same
// cycle as a CR3 write leaves its valid bit clear, as in paging_tlb.
wire [22:0] update_xl = {update_dirty, update_user, update_writable, update_pfn};

always_ff @(posedge clk) begin
    if (update_valid) begin
        case (victim_way)
            2'd0: begin tag_w0[update_set] <= update_tag; xl_w0[update_set] <= update_xl; end
            2'd1: begin tag_w1[update_set] <= update_tag; xl_w1[update_set] <= update_xl; end
            2'd2: begin tag_w2[update_set] <= update_tag; xl_w2[update_set] <= update_xl; end
            default: begin tag_w3[update_set] <= update_tag; xl_w3[update_set] <= update_xl; end
        endcase
    end
end

localparam bit TRACE_PAGING_EN = 1'b0;

integer s;
always_ff @(posedge clk or negedge reset_n) begin
    if (!reset_n) begin
        for (s = 0; s < 8; s = s + 1) begin
            valid[s] <= 4'b0000;
            plru[s] <= 3'b000;
        end
    end else if (invalidate_all) begin
        for (s = 0; s < 8; s = s + 1) begin
            valid[s] <= 4'b0000;
            plru[s] <= 3'b000;
        end
    end else begin
        if (hit) begin
            case (hit_way)
                2'd0: begin plru[lookup_set][0] <= 1'b1; plru[lookup_set][1] <= 1'b1; end
                2'd1: begin plru[lookup_set][0] <= 1'b1; plru[lookup_set][1] <= 1'b0; end
                2'd2: begin plru[lookup_set][0] <= 1'b0; plru[lookup_set][2] <= 1'b1; end
                2'd3: begin plru[lookup_set][0] <= 1'b0; plru[lookup_set][2] <= 1'b0; end
            endcase
        end

        if (update_valid) begin
            valid[update_set][victim_way] <= 1'b1;
            case (victim_way)
                2'd0: begin plru[update_set][0] <= 1'b1; plru[update_set][1] <= 1'b1; end
                2'd1: begin plru[update_set][0] <= 1'b1; plru[update_set][1] <= 1'b0; end
                2'd2: begin plru[update_set][0] <= 1'b0; plru[update_set][2] <= 1'b1; end
                default: begin plru[update_set][0] <= 1'b0; plru[update_set][2] <= 1'b0; end
            endcase

            // synthesis translate_off
            if (TRACE_PAGING_EN)
                $display("TLB UPDATE: vpn=%05x pfn=%05x writable=%b user=%b set=%0d victim_way=%0d",
                         update_vpn, update_pfn, update_writable, update_user, update_set, victim_way);
            // synthesis translate_on
        end
    end
end

endmodule
