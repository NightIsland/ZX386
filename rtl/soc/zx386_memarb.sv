// ZX386: shares sram16_ctrl between the CPU (via main_memory), the VGA host
// port (CPU accesses to A0000-BFFFF after the VGA logic) and the VGA renderer.
//
// The four VGA planes are one 64K x 32-bit array at VGA_BASE: word n holds
// planes 3..0 of plane address n.
//
// Priority: renderer > VGA host > DMA (sound) > CPU. One request is in flight at a time
// (sram16_ctrl only accepts when idle), so read responses go to whoever was
// granted last.
module zx386_memarb #(
    parameter [31:0] VGA_BASE = 32'h003C_0000
) (
    input              clk,
    input              reset,

    // CPU side (main_memory's mem_* port, or the boot loader)
    input       [31:0] cpu_addr,
    input        [3:0] cpu_be,
    input        [7:0] cpu_burstcount,
    input       [31:0] cpu_wdata,
    input              cpu_valid,
    input              cpu_write,
    output             cpu_ready,
    output             cpu_resp_valid,

    // VGA host port: hold req until ack (write: accepted; read: data valid)
    input              vh_req,
    input              vh_we,
    input       [15:0] vh_addr,
    input        [3:0] vh_be,
    input       [31:0] vh_wdata,
    output             vh_ack,

    // VGA renderer reads: hold req until ack (data valid)
    input              vv_req,
    input       [15:0] vv_addr,
    output             vv_ack,

    // DMA reads (8237 channel 1): hold req until ack (data valid)
    input              dm_req,
    input       [23:2] dm_addr,
    output             dm_ack,

    output      [31:0] rdata,          // response data for all of them

    // sram16_ctrl CPU-side port
    output      [31:2] s_addr,
    output       [3:0] s_be,
    output       [7:0] s_burstcount,
    output      [31:0] s_wdata,
    output             s_valid,
    input              s_ready,
    output             s_write,
    input              s_resp_valid,
    input       [31:0] s_rdata
);

localparam [1:0] OWN_CPU = 2'd0, OWN_VH = 2'd1, OWN_VV = 2'd2, OWN_DM = 2'd3;

reg       vh_pending, vv_pending, dm_pending;        // read issued, waiting for its response
reg [1:0] owner;

wire vv_elig = vv_req && !vv_pending;
wire vh_elig = vh_req && !vh_pending;
wire dm_elig = dm_req && !dm_pending;

wire [1:0] sel = vv_elig ? OWN_VV : vh_elig ? OWN_VH : dm_elig ? OWN_DM : OWN_CPU;

assign s_valid      = vv_elig || vh_elig || dm_elig || cpu_valid;
assign s_addr       = (sel == OWN_VV) ? (VGA_BASE[31:2] + {14'd0, vv_addr}) :
                      (sel == OWN_VH) ? (VGA_BASE[31:2] + {14'd0, vh_addr}) :
                      (sel == OWN_DM) ? {8'd0, dm_addr} :
                                        cpu_addr[31:2];
assign s_be         = (sel == OWN_VH) ? vh_be : (sel == OWN_CPU) ? cpu_be : 4'hF;
assign s_burstcount = (sel == OWN_CPU) ? cpu_burstcount : 8'd1;
assign s_wdata      = (sel == OWN_VH) ? vh_wdata : cpu_wdata;
assign s_write      = (sel == OWN_VH) ? vh_we : (sel == OWN_CPU) ? cpu_write : 1'b0;

wire accept = s_valid && s_ready;

assign cpu_ready      = s_ready && (sel == OWN_CPU);
assign cpu_resp_valid = s_resp_valid && owner == OWN_CPU;
assign vh_ack         = (accept && sel == OWN_VH && vh_we) || (s_resp_valid && owner == OWN_VH);
assign vv_ack         = s_resp_valid && owner == OWN_VV;
assign dm_ack         = s_resp_valid && owner == OWN_DM;
assign rdata          = s_rdata;

always @(posedge clk) begin
    if (reset) begin
        vh_pending <= 1'b0;
        vv_pending <= 1'b0;
        dm_pending <= 1'b0;
        owner      <= OWN_CPU;
    end else begin
        if (accept) owner <= sel;
        if (accept && sel == OWN_VH && !vh_we) vh_pending <= 1'b1;
        else if (s_resp_valid && owner == OWN_VH) vh_pending <= 1'b0;
        if (accept && sel == OWN_VV) vv_pending <= 1'b1;
        else if (s_resp_valid && owner == OWN_VV) vv_pending <= 1'b0;
        if (accept && sel == OWN_DM) dm_pending <= 1'b1;
        else if (s_resp_valid && owner == OWN_DM) dm_pending <= 1'b0;
    end
end

endmodule
