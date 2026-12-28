//
// sb3
// PS/1 MODEL 2011 SYSTEM BOARD, PART 3: KEYBOARD AND MOUSE
//
// Source: IBM Personal System/1 Computer Technical Reference, 57F1970, called TR below,
// and the BIOS of 12/01/89, addresses in F000. There is no schematic, so the parts have
// the numbers of the ps2-25 repository, whose Model 25 286 has nearly the same design.
//
//   U3    P8042AH     keyboard and mouse controller    i8042
//   U2,   VL82C304    interrupt latches                ls74 (twice). That they are in one
//   U7                                                 of these chips is a guess
//   J4    keyboard
//   J3    mouse
//
//   060  data
//   064  status and commands. A0 of U3 is address line 2
//
// Inputs of U3 that are not lines, read with command C0h:
//   P12  fuse of the keyboard supply, 1 = good. The BIOS tests it at 1795
//   P14, P15  the RAM card in J5, as the BIOS uses them at 0D2D and 0FFF:
//               P15 P14   0 0  2 MB     1 0  512 KB     1 1  none
//        A 0 on P14 means a card is there. 0 1 makes the BIOS stay at 512 KB
//   P16  taken to be 1 for a 5.25-inch diskette drive, as 86Box has it
//   P13, P17  not known, 1 here
//

`default_nettype none

module sb3 #(
    parameter   RAM_CARD_KB = 2048,             // card in J5: 0, 512 or 2048
    parameter   CLOCK_HZ    = 20_000_000
) (
    input   wire            clock,
    input   wire            reset,

    // System bus
    input   wire            kybd_cs_n,          // sb1
    input   wire            sa2,
    input   wire            ior_n,
    input   wire            iow_n,
    input   wire    [7:0]   sd_in,
    output  wire    [7:0]   sd_out,
    output  wire            sd_oe,

    // Keyboard and mouse. _low pulls the line down.
    input   wire            kb_clock_in,
    output  wire            kb_clock_low,
    input   wire            kb_data_in,
    output  wire            kb_data_low,
    input   wire            ms_clock_in,
    output  wire            ms_clock_low,
    input   wire            ms_data_in,
    output  wire            ms_data_low,

    // sb4
    output  wire            kbc_reset_n,        // P20
    output  wire            kbc_a20,            // P21
    output  wire            keyboard_irq,       // IRQ1
    output  wire            mouse_irq           // IRQ12
);

    //
    // U3
    //
    wire    [7:0]   p2;

    wire    [1:0]   ram_card = (RAM_CARD_KB == 2048) ? 2'b00 : (RAM_CARD_KB == 512) ? 2'b10 : 2'b11;

    i8042 #(
        .CLOCK_HZ       (CLOCK_HZ)
    ) u3_8042 (
        .clock          (clock),
        .reset_n        (~reset),
        .cs_n           (kybd_cs_n),
        .a0             (sa2),
        .rd_n           (ior_n),
        .wr_n           (iow_n),
        .d_in           (sd_in),
        .d_out          (sd_out),
        .d_oe           (sd_oe),
        .test0          (kb_clock_in),
        .test1          (ms_clock_in),
        .p1_in          ({1'b1, 1'b0, ram_card, 1'b1, 1'b1, ms_data_in, kb_data_in}),
        .p2_out         (p2)
    );

    assign  kbc_reset_n  = p2[0];
    assign  kbc_a20      = p2[1];

    assign  ms_data_low  = p2[2];
    assign  ms_clock_low = p2[3];
    assign  kb_clock_low = p2[6];
    assign  kb_data_low  = p2[7];


    //
    // Interrupt latches. A read of port 60h clears both.
    //
    wire            clear_n = (kybd_cs_n | sa2 | ior_n) & ~reset;

    ls74 u_keyboard_latch (
        .clock  (clock),
        .pr_n   (1'b1),
        .clr_n  (clear_n),
        .clk    (p2[4]),
        .d      (1'b1),
        .q      (keyboard_irq),
        .q_n    ()
    );

    ls74 u_mouse_latch (
        .clock  (clock),
        .pr_n   (1'b1),
        .clr_n  (clear_n),
        .clk    (p2[5]),
        .d      (1'b1),
        .q      (mouse_irq),
        .q_n    ()
    );

endmodule

`default_nettype wire
