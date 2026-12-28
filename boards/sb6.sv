//
// sb6
// PS/1 MODEL 2011 SYSTEM BOARD, PART 6: VIDEO
//
// Source: IBM Personal System/1 Computer Technical Reference, 57F1970, pages 3-14 to 3-110.
//
//   90X8941        IBM VGA                              ibm_vga
//   8 x KM41C464   256 KB of video memory               video_ram
//   IMSG171P-35    colors and DAC                       imsg171
//
//   0A0000-0BFFFF  video memory, 8 bits wide
//   102            VGA sleep, while bit 5 of port 94h is 0
//   3B4-3DA        see ibm_vga.sv
//
// The BIOS for it is in the ROM of the board. Its interrupt goes to IRQ9, which slots call
// IRQ2 (page 3-73).
//

`default_nettype none

module sb6 (
    input   wire            clock,
    input   wire            reset,

    // System bus
    input   wire    [23:0]  sa,
    input   wire            aen,
    input   wire            memr_n,
    input   wire            memw_n,
    input   wire            ior_n,
    input   wire            iow_n,
    input   wire            setup_n,            // bit 5 of port 94h, from sb4
    input   wire    [7:0]   sd_in,
    output  wire    [7:0]   sd_out,
    output  wire            sd_oe,
    output  wire            irq,

    // Dot clock: the FPGA board makes the one that clock_select asks for
    input   wire            dot_clock,
    output  wire    [1:0]   clock_select,       // 0 = 25.175 MHz, 1 = 28.322 MHz

    // Display connector
    output  wire    [5:0]   red,
    output  wire    [5:0]   green,
    output  wire    [5:0]   blue,
    output  logic           hsync,
    output  logic           vsync
);

    wire    [15:0]  ram_a;
    wire    [3:0]   ram_we;
    wire    [31:0]  ram_wdata;
    wire    [31:0]  ram_rdata;
    wire    [15:0]  display_a;
    wire    [31:0]  display_d;
    wire    [7:0]   p;
    wire            blank_n;
    wire            vga_hsync;
    wire            vga_vsync;
    wire            sense;
    wire            dac_cs;
    wire    [7:0]   vga_d;
    wire            vga_oe;
    wire    [7:0]   dac_d;
    wire            dac_oe = dac_cs & ~ior_n;

    ibm_vga u_vga (
        .clock          (clock),
        .reset          (reset),
        .a              (sa),
        .aen            (aen),
        .memr_n         (memr_n),
        .memw_n         (memw_n),
        .ior_n          (ior_n),
        .iow_n          (iow_n),
        .setup_n        (setup_n),
        .d_in           (sd_in),
        .d_out          (vga_d),
        .d_oe           (vga_oe),
        .irq            (irq),
        .dac_cs         (dac_cs),
        .sense          (sense),
        .ram_a          (ram_a),
        .ram_we         (ram_we),
        .ram_d_out      (ram_wdata),
        .ram_d_in       (ram_rdata),
        .dot_clock      (dot_clock),
        .clock_select   (clock_select),
        .display_a      (display_a),
        .display_d      (display_d),
        .p              (p),
        .blank_n        (blank_n),
        .hsync          (vga_hsync),
        .vsync          (vga_vsync)
    );

    video_ram u_video_ram (
        .clock          (clock),
        .a              (ram_a),
        .we             (ram_we),
        .d_in           (ram_wdata),
        .d_out          (ram_rdata),
        .dot_clock      (dot_clock),
        .display_a      (display_a),
        .display_d      (display_d)
    );

    imsg171 u_dac (
        .clock          (clock),
        .cs             (dac_cs),
        .rs             (sa[1:0]),
        .rd_n           (ior_n),
        .wr_n           (iow_n),
        .d_in           (sd_in),
        .d_out          (dac_d),
        .dot_clock      (dot_clock),
        .p              (p),
        .blank_n        (blank_n),
        .red            (red),
        .green          (green),
        .blue           (blue),
        .sense          (sense)
    );

    assign  sd_out = dac_oe ? dac_d : vga_d;
    assign  sd_oe  = dac_oe | vga_oe;

    // The syncs wait for the DAC
    logic   [1:0]   hsync_late;
    logic   [1:0]   vsync_late;

    always_ff @(posedge dot_clock) begin
        {hsync, hsync_late} <= {hsync_late, vga_hsync};
        {vsync, vsync_late} <= {vsync_late, vga_vsync};
    end

endmodule

`default_nettype wire
