//
// sb7
// PS/1 MODEL 2011 SYSTEM BOARD, PART 7: DISKETTE
//
// Source: IBM Personal System/1 Computer Technical Reference, 57F1970, pages 3-111 to 3-134,
// called TR below, and the BIOS of 12/01/89, addresses in F000.
//
//   N82077AA       diskette controller                  i82077aa
//   connector for two drives                            the ports from drive_select_n on
//
//   3F0-3F5, 3F7   see i82077aa.sv. 3F6 belongs to the fixed disk
//   interrupt 6, DMA channel 2
//
// The drives are 3.5-inch ones of 1.44 MB: pin P16 of the 8042 says so (sb3). TR does not say
// whether a bit of the setup registers turns the controller off, so it is always on.
//
// Data rate: a diskette of 1.44 MB can be read at 500 kbps and one of 720 KB at 250 kbps only.
// The BIOS tries one after the other to find out what is in the drive, so the wrong rate must
// find nothing.
//

`default_nettype none

module sb7 #(
    parameter   int         BYTE_CLOCKS = 160,          // see i82077aa
    parameter   int         STEP_CLOCKS = 20000
) (
    input   wire            clock,
    input   wire            reset,

    // System bus
    input   wire    [9:0]   sa,
    input   wire            aen,
    input   wire            ior_n,
    input   wire            iow_n,
    input   wire    [7:0]   sd_in,
    output  wire    [7:0]   sd_out,
    output  wire            sd_oe,
    output  wire            irq,
    output  wire            drq,
    input   wire            dack_n,
    input   wire            tc,

    // Diskette connector
    output  wire    [1:0]   drive_select_n,             // only while the motor is on
    output  wire            step_n,
    output  wire            direction_n,                // 0 = away from track 0
    output  wire            head_1_select_n,
    input   wire            track_0_n,
    input   wire            write_protect_n,
    input   wire            diskette_change_n,
    input   wire            drive_2_installed_n,

    // Sectors in place of the read and write data: see i82077aa
    input   wire    [6:0]   track,
    input   wire    [7:0]   sectors,
    output  wire            start,
    output  wire            write_sector,
    output  wire    [7:0]   sector,
    input   wire            busy,
    input   wire            done,
    input   wire            error,
    output  wire    [8:0]   buffer_address,
    output  wire    [7:0]   buffer_wdata,
    output  wire            buffer_write,
    input   wire    [7:0]   buffer_rdata
);

    wire            cs_n = ~(~aen & (sa[9:3] == 7'b1111_110) & (sa[2:0] != 3'd6));
    wire            step;
    wire            direction;
    wire            head;
    wire            irq_out;
    wire            irq_oe;
    wire    [1:0]   rate;
    wire    [1:0]   select_n;
    wire    [1:0]   motor_n;

    wire            right_rate = (rate == (sectors > 8'd9 ? 2'd0 : 2'd2));

    i82077aa #(
        .BYTE_CLOCKS    (BYTE_CLOCKS),
        .STEP_CLOCKS    (STEP_CLOCKS)
    ) u_i82077aa (
        .clock                  (clock),
        .reset                  (reset),

        .cs_n                   (cs_n),
        .a                      (sa[2:0]),
        .rd_n                   (ior_n),
        .wr_n                   (iow_n),
        .d_in                   (sd_in),
        .d_out                  (sd_out),
        .int_out                (irq_out),
        .int_oe                 (irq_oe),

        .drq                    (drq),
        .dack_n                 (dack_n),
        .tc                     (tc),

        .drive_select_n         (select_n),
        .motor_enable_n         (motor_n),
        .data_rate              (rate),
        .drive_2_installed_n    (drive_2_installed_n),
        .diskette_change_n      (diskette_change_n),
        .step                   (step),
        .direction              (direction),
        .head                   (head),
        .track0                 (~track_0_n),
        .write_protect          (~write_protect_n),
        .track                  (track),
        .sectors                (right_rate ? sectors : 8'd0),

        .start                  (start),
        .write_sector           (write_sector),
        .sector                 (sector),
        .busy                   (busy),
        .done                   (done),
        .error                  (error),
        .buffer_address         (buffer_address),
        .buffer_wdata           (buffer_wdata),
        .buffer_write           (buffer_write),
        .buffer_rdata           (buffer_rdata)
    );

    assign  sd_oe           = ~ior_n & (~cs_n | ~dack_n);
    assign  irq             = irq_out & irq_oe;
    assign  drive_select_n  = select_n | motor_n;
    assign  step_n          = ~step;
    assign  direction_n     = ~direction;
    assign  head_1_select_n = ~head;

endmodule

`default_nettype wire
