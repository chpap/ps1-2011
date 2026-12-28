//
// sb5
// PS/1 MODEL 2011 SYSTEM BOARD, PART 5: CLOCK, SERIAL AND PARALLEL PORTS
//
// Source: IBM Personal System/1 Computer Technical Reference, 57F1970, called TR below,
// and the BIOS of 12/01/89, addresses in F000. There is no schematic, so the parts have
// the numbers of the ps2-25 repository, whose Model 25 286 has nearly the same design.
//
//   clock, calendar and 64 bytes of setup RAM           ds1287
//   VL16C451A    serial and parallel ports              vl16c451
//   J2           serial port, for the modem or RS-232C card
//   J6           parallel port
//
//   070, 071       clock/calendar. The strobes come from sb1
//   3F8-3FF        serial port, always COM1, interrupt 4
//   3BC-3BE        parallel port, or 378-37A or 278-27A, interrupt 7
//
// sb4 has the setup registers that turn the ports on. The clock/calendar is compatible with
// the MC146818A. Its reset is POWER GOOD.
//

`default_nettype none

module sb5 #(
    parameter   CLOCK_HZ        = 20_000_000,
    parameter   RTC_XTAL_HZ     = 32_768        // A bench raises it
) (
    input   wire            clock,
    input   wire            pwr_good,
    input   wire            reset,

    // sb1
    input   wire            rtc_as,
    input   wire            rtc_ds_n,
    input   wire            rtc_rw_n,

    // Setup, from sb4
    input   wire            serial_on,
    input   wire            parallel_on,
    input   wire    [1:0]   parallel_select,
    input   wire            parallel_extended,

    // System bus
    input   wire    [9:0]   sa,
    input   wire            aen,
    input   wire            ior_n,
    input   wire            iow_n,
    input   wire    [7:0]   sd_in,
    output  wire    [7:0]   sd_out,
    output  wire            sd_oe,

    // Interrupts, to sb4
    output  wire            rtc_irq,            // IRQ8
    output  wire            serial_irq,         // IRQ4
    output  wire            parallel_irq,       // IRQ7

    // J2: serial port, TTL levels
    input   wire            sin,
    output  wire            sout,
    input   wire            cts_n,
    input   wire            dsr_n,
    input   wire            dcd_n,
    input   wire            ri_n,
    output  wire            rts_n,
    output  wire            dtr_n,

    // J6: parallel port
    input   wire    [7:0]   pd_in,
    output  wire    [7:0]   pd_out,
    output  wire            pd_oe,
    input   wire            busy,
    input   wire            ack_n,
    input   wire            pe,
    input   wire            slct,
    input   wire            error_n,
    output  wire            strobe_n,
    output  wire            autofd_n,
    output  wire            init_n,
    output  wire            slctin_n
);

    //
    // Clock/calendar. It has 64 bytes, so bit 6 of the address does not count.
    //
    // The Nexys A7 has no battery for it, so it starts as a machine that is already set up.
    // With an empty one the BIOS stops at POST 6F (161, 162 and 163), and it also hides the
    // type of the diskette drives from DOS, which then cannot read 1.44 MB diskettes. The
    // BIOS fills in the drives and the size of the RAM by itself. It needs a right check
    // code, 32h and 33h over 10h to 31h (2367), and the century in 37h.
    //
    // 2Eh is the start order. With 0 in its bits 1-0 the BIOS always starts the DOS in the
    // ROM. With 1 it first tries a diskette with a system on it (30FA to 3342).
    //
    // The date is 1 January 1990, a Monday, each time the FPGA is configured
    //
    localparam  logic   [1023:0]    SETTINGS = (1024'h01 << (8 * 'h2E)) |
                                               (1024'hDF << (8 * 'h32)) |
                                               (1024'h0C << (8 * 'h33)) |
                                               (1024'h19 << (8 * 'h37));

    wire            rtc_irq_n;
    wire    [7:0]   rtc_d;
    wire            rtc_oe;
    wire    [7:0]   rtc_ad = rtc_as ? {sd_in[7], 1'b0, sd_in[5:0]} : sd_in;

    ds1287 #(
        .CLOCK_HZ       (CLOCK_HZ),
        .XTAL_HZ        (RTC_XTAL_HZ),
        .SET_UP         (1'b1),
        .RAM_START      (SETTINGS),
        .YEAR           (8'h90),
        .WEEKDAY        (8'h02)
    ) u_clock (
        .clock          (clock),
        .reset_n        (pwr_good),
        .cs_n           (1'b0),
        .as             (rtc_as),
        .rd_n           (rtc_ds_n),
        .wr_n           (rtc_rw_n),
        .ad_in          (rtc_ad),
        .ad_out         (rtc_d),
        .ad_oe          (rtc_oe),
        .irq_n          (rtc_irq_n)
    );

    assign  rtc_irq = ~rtc_irq_n;


    //
    // Baud rate clock: 48 MHz / 26 = 1.846154 MHz, which is 6/65 of 20 MHz exactly
    //
    localparam  BAUD_STEP = 48_000_000 / 1_000;
    localparam  BAUD_WRAP = 26 * (CLOCK_HZ / 1_000);

    localparam  SUM_BITS  = $clog2(BAUD_WRAP);

    logic   [SUM_BITS-1:0]  baud_sum = '0;
    logic                   baud_ce = 1'b0;

    always_ff @(posedge clock)
        if (baud_sum >= SUM_BITS'(BAUD_WRAP - BAUD_STEP)) begin
            baud_sum <= baud_sum - SUM_BITS'(BAUD_WRAP - BAUD_STEP);
            baud_ce  <= 1'b1;
        end
        else begin
            baud_sum <= baud_sum + SUM_BITS'(BAUD_STEP);
            baud_ce  <= 1'b0;
        end


    //
    // Serial and parallel ports
    //
    logic   [9:0]   parallel_base;

    always_comb
        case (parallel_select)
            2'd0:       parallel_base = 10'h3BC;
            2'd1:       parallel_base = 10'h378;
            default:    parallel_base = 10'h278;
        endcase

    // 3BFh, 37Bh and 27Bh are not part of the port
    wire            serial_cs_n   = aen | ~serial_on | (sa[9:3] != 7'h7F);
    wire            parallel_cs_n = aen | ~parallel_on | (sa[9:2] != parallel_base[9:2]) | (sa[1:0] == 2'd3);
    wire    [7:0]   ports_d;
    wire            ports_oe;

    vl16c451 u_ports (
        .clock          (clock),
        .reset          (reset),
        .cs0_n          (serial_cs_n),
        .cs2_n          (parallel_cs_n),
        .a              ({serial_cs_n ? 1'b0 : sa[2], sa[1:0]}),
        .rd_n           (ior_n),
        .wr_n           (iow_n),
        .d_in           (sd_in),
        .d_out          (ports_d),
        .d_oe           (ports_oe),
        .int1           (serial_irq),
        .int2           (parallel_irq),
        .baud_ce        (baud_ce),
        .sin            (sin),
        .sout           (sout),
        .cts_n          (cts_n),
        .dsr_n          (dsr_n),
        .dcd_n          (dcd_n),
        .ri_n           (ri_n),
        .rts_n          (rts_n),
        .dtr_n          (dtr_n),
        .extended       (parallel_extended),
        .pd_in          (pd_in),
        .pd_out         (pd_out),
        .pd_oe          (pd_oe),
        .busy           (busy),
        .ack_n          (ack_n),
        .pe             (pe),
        .slct           (slct),
        .error_n        (error_n),
        .strobe_n       (strobe_n),
        .autofd_n       (autofd_n),
        .init_n         (init_n),
        .slctin_n       (slctin_n)
    );

    assign  sd_out = rtc_oe ? rtc_d : ports_d;
    assign  sd_oe  = rtc_oe | ports_oe;

endmodule

`default_nettype wire
