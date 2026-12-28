// ZX386 boot loader: copies the BIOS images, which the Spectrum Next firmware
// has already put in SRAM, to where the PC expects them, then lets the CPU go.
//
// The Next's core menu loads files listed in the core's core.cfg into SRAM
// before it starts the core ("resource=FILE,PAGE", 16K pages 0-31; see
// boards/zxnext/core.cfg). We ask for:
//   resource=bios.rom,0      64 KB, pages 0-3
//   resource=vgabios.rom,4   32 KB, pages 4-5
//   resource=sddisk.rom,6    16 KB, page 6 (the SD disk option ROM, sw/sdrom)
// In config mode the Next core forms the SRAM byte address as
// page * 0x4000 + offset (zxnext.vhd, nextreg 0x04; measured on a KS3 by the
// D32Next project), so the images are at 0 and 0x10000. Pages 0-15 (the first
// 256 KB) are the ones kept across a core reboot. An earlier reading of the
// docs put page 0 at 0x40000 instead, so the loader looks for the VGA BIOS
// signature (55 AA) at 0x10000 first, then at 0x50000, and uses whichever has
// it (0x10000 if neither does).
//
// It then copies 64 KB to F0000 (system BIOS) and 48 KB to C0000 (VGA BIOS,
// then the disk ROM at C8000), one DWORD at a time through the system's loader port, which takes about
// 5 ms at 50 MHz. Those SRAM addresses are the PC's physical addresses.
// After a reset (RESET button, Ctrl+Alt+Del) the images at 0 have been
// overwritten by the PC, so with skip set the loader copies nothing.
module zx386_boot #(
    parameter [31:0] SRC_FLAT = 32'h0000_0000,  // page 0 (first probe)
    parameter [31:0] SRC_NEXT = 32'h0004_0000,  // page 0 if offset by 256 KB (second probe)
    parameter [31:0] VGA_OFS  = 32'h0001_0000,  // page 4 relative to page 0
    parameter [31:0] DST_BIOS = 32'h000F_0000,
    parameter [31:0] DST_VGA  = 32'h000C_0000,
    parameter integer BIOS_DW = 16384,          // 64 KB
    parameter integer VGA_DW  = 12288           // 48 KB: VGA BIOS (pages 4-5) + disk ROM (page 6)
) (
    input             clk,
    input             reset,
    input             skip,         // ROMs already copied (a later reset): just let the CPU go

    output reg        boot_done,
    output reg        found,        // a VGA BIOS signature was seen (for status)
    output reg        flat,         // it was at the SRC_FLAT position

    output reg [31:2] ldr_addr,
    output reg [31:0] ldr_data,
    output reg        ldr_write,
    output reg        ldr_valid,
    input             ldr_ready,
    input      [31:0] ldr_rdata,
    input             ldr_resp_valid
);

localparam [2:0] S_PROBE  = 3'd0,   // read the first DWORD of a VGA BIOS position
                 S_PWAIT  = 3'd1,
                 S_READ   = 3'd2,   // copy loop: read a DWORD
                 S_RWAIT  = 3'd3,
                 S_WRITE  = 3'd4,   // write it to its destination
                 S_DONE   = 3'd5;

reg  [2:0]  state;
reg         probe2;         // second probe (SRC_NEXT)
reg         part_vga;       // copying the VGA BIOS (else the system BIOS)
reg  [13:0] idx;            // DWORD index within the image
reg  [31:0] base;           // where page 0 is

wire [31:0] src = base + (part_vga ? VGA_OFS : 32'h0) + {idx, 2'b00};
wire [31:0] dst = (part_vga ? DST_VGA : DST_BIOS) + {idx, 2'b00};
wire        last = part_vga ? (idx == VGA_DW - 1) : (idx == BIOS_DW - 1);

always @(posedge clk) begin
    if (reset) begin
        state <= skip ? S_DONE : S_PROBE;
        boot_done <= 1'b0;
        found <= 1'b0;
        flat <= 1'b0;
        probe2 <= 1'b0;
        part_vga <= 1'b0;
        idx <= 14'd0;
        base <= SRC_FLAT;
        ldr_valid <= 1'b0;
        ldr_write <= 1'b0;
        ldr_addr <= 30'h0;
        ldr_data <= 32'h0;
    end else begin
        if (ldr_valid && ldr_ready)
            ldr_valid <= 1'b0;

        case (state)
            S_PROBE: begin
                ldr_addr <= (probe2 ? (SRC_NEXT + VGA_OFS) : (SRC_FLAT + VGA_OFS)) >> 2;
                ldr_write <= 1'b0;
                ldr_valid <= 1'b1;
                state <= S_PWAIT;
            end
            S_PWAIT: if (ldr_resp_valid) begin
                if (ldr_rdata[15:0] == 16'hAA55) begin
                    found <= 1'b1;
                    flat <= !probe2;
                    base <= probe2 ? SRC_NEXT : SRC_FLAT;
                    state <= S_READ;
                end else if (!probe2) begin
                    probe2 <= 1'b1;
                    state <= S_PROBE;
                end else begin
                    base <= SRC_FLAT;       // nothing found: use page 0 at 0
                    state <= S_READ;
                end
            end
            S_READ: begin
                ldr_addr <= src[31:2];
                ldr_write <= 1'b0;
                ldr_valid <= 1'b1;
                state <= S_RWAIT;
            end
            S_RWAIT: if (ldr_resp_valid) begin
                ldr_addr <= dst[31:2];
                ldr_data <= ldr_rdata;
                ldr_write <= 1'b1;
                ldr_valid <= 1'b1;
                state <= S_WRITE;
            end
            S_WRITE: if (ldr_valid && ldr_ready) begin
                idx <= idx + 1'b1;
                state <= S_READ;
                if (last) begin
                    idx <= 14'd0;
                    if (part_vga)
                        state <= S_DONE;
                    else
                        part_vga <= 1'b1;
                end
            end
            S_DONE: begin
                // Let the last write reach the SRAM before the CPU starts.
                if (!ldr_valid)
                    boot_done <= 1'b1;
            end
            default: state <= S_DONE;
        endcase
    end
end

endmodule
