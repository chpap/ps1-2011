//
// sb4
// PS/1 MODEL 2011 SYSTEM BOARD, PART 4: SYSTEM I/O
//
// Source: IBM Personal System/1 Computer Technical Reference, 57F1970, called TR below,
// and the BIOS of 12/01/89, addresses in F000. There is no schematic, so the parts have
// the numbers of the ps2-25 repository, whose Model 25 286 has nearly the same design.
//
//   U2, U7  VL82C304    DMA, interrupts and timer     vl82c100
//                       system control and setup      in this file
//
// There is no data sheet for the VL82C304. Its DMA, interrupts and timer are compatible with
// the PC/AT (TR page 12-12), so the VL82C100 of the ps2-25 repository does them. Which of
// the two chips does what is not known.
//
//   080, 190  POST code display, write only here. The BIOS of this machine
//             uses 190h, software for the PC/AT 80h
//   091       card select feedback: bit 0 is 1 if the fixed disk controller answered
//             since the last read
//   092       system control port A: 1 gate A20, 3 lock the password in the
//             clock/calendar until a reset
//   094       setup enable: bit 7 low opens the setup registers of the system board,
//             bit 5 low those of the VGA
//   102-105   setup registers of the system board
//               102  0 board on            4 parallel port on
//                    2 serial port on      6-5 its address: 0 3BCh, 1 378h, 2 278h
//                    3 always 1: COM1      7 0 = it works in both directions
//               103  2-0 size of the RAM, see sb1     3 fixed disk on
//               104  4-0 banks of RAM on, see sb1
//               105  3 RAM of the board on, see sb1   2-0 not known
//
// TR describes bits 7-5 of 102h and all of 104h. The others are what POST writes, tests
// and reads back (0229-02AF, 0540, 1047, 1A8A, 4F79). What they are after a reset is a
// guess, but POST writes all of them before it needs them.
//
// Interrupts (TR page 2-29)
//   1 keyboard   4 serial     6 diskette     7 parallel and audio card
//   8 clock     12 mouse     14 fixed disk   9 what slots call IRQ2
// DMA channel 2 is the diskette, 3 the fixed disk.
//

`default_nettype none

module sb4 (
    input   wire            clock,
    input   wire            reset,

    // Interrupts. 0 and 2 are used in u_peripherals.
    input   wire    [15:0]  irq,
    input   wire            inta_n,
    output  wire            intr,

    // DMA
    output  wire            hold,
    input   wire            hlda,
    input   wire            io_ch_rdy,
    input   wire    [7:0]   drq,
    output  wire    [7:0]   dack_n,
    output  wire            tc,
    output  wire            aen,                // a DMA controller has the bus

    // Timer
    input   wire            timer_clk,          // 1.193182 MHz
    output  wire            refresh_req,        // timer 1
    output  wire            timer_2_out,

    // System bus. sa_out and the _out commands count while aen is high.
    input   wire    [9:0]   sa_in,
    output  wire    [23:0]  sa_out,
    output  wire            sbhe_n_out,
    input   wire            ior_n,
    input   wire            iow_n,
    output  wire            ior_n_out,
    output  wire            iow_n_out,
    output  wire            memr_n_out,
    output  wire            memw_n_out,
    input   wire    [7:0]   sd_in,
    output  logic   [7:0]   sd_out,
    output  wire            sd_oe,

    // System control. The 8042 in sb3 gates A20 too.
    input   wire            kbc_reset_n,        // P20
    input   wire            kbc_a20,            // P21
    output  wire            a20_gate,
    output  wire            cpu_reset_req,
    output  wire            password_lock,

    // RAM, in sb1
    output  wire    [2:0]   ram_sel,
    output  wire    [4:0]   bank_on,
    output  wire            planar_ram,

    // Serial and parallel ports, in sb5
    output  wire            serial_on,
    output  wire            parallel_on,
    output  wire    [1:0]   parallel_select,
    output  wire            parallel_extended,

    // VGA setup, for sb6
    output  wire            vga_setup_n,

    // The fixed disk controller was addressed. For port 91h
    input   wire            card_selected,

    output  logic   [7:0]   post_code
);

    //
    // DMA, interrupts and timer
    //
    // The page registers would answer at 090h-09Fh too, where the system control ports
    // are, so A9 keeps them out of there.
    //
    wire            control_range = (sa_in[9:4] == 6'h09);
    wire    [7:0]   peripheral_d;
    wire            peripheral_oe;

    vl82c100 u_peripherals (
        .clock          (clock),
        .reset          (reset),
        .irq            (irq),
        .inta_n         (inta_n),
        .intr           (intr),
        .hold           (hold),
        .hlda           (hlda),
        .io_ch_rdy      (io_ch_rdy),
        .drq            (drq),
        .dack_n         (dack_n),
        .tc             (tc),
        .aen            (aen),
        .timer_clk      (timer_clk),
        .refresh_req    (refresh_req),
        .timer_2_out    (timer_2_out),
        .sa_in          ({sa_in[9] | control_range, sa_in[8:0]}),
        .sa_out         (sa_out),
        .sbhe_n_out     (sbhe_n_out),
        .ior_n          (ior_n),
        .iow_n          (iow_n),
        .ior_n_out      (ior_n_out),
        .iow_n_out      (iow_n_out),
        .memr_n_out     (memr_n_out),
        .memw_n_out     (memw_n_out),
        .sd_in          (sd_in),
        .sd_out         (peripheral_d),
        .sd_oe          (peripheral_oe)
    );


    //
    // Decode. A register takes the data as IOW# goes high.
    //
    logic           prev_iow_n = 1'b1;
    logic   [7:0]   prev_sd;

    always_ff @(posedge clock) begin
        prev_iow_n <= iow_n;
        prev_sd    <= sd_in;
    end

    wire            write     = iow_n & ~prev_iow_n;

    wire            port_92   = ~aen & (sa_in == 10'h092);
    wire            port_94   = ~aen & (sa_in == 10'h094);
    wire            port_91   = ~aen & (sa_in == 10'h091);
    wire            port_post = ~aen & (sa_in == 10'h080 | sa_in == 10'h190);


    //
    // System control port A. Bit 0 does nothing: it does not reset the CPU, as it does in a
    // PS/2 (TR page 3-167).
    //
    logic   [7:0]   control_a;

    always_ff @(posedge clock) begin
        if (reset) begin
            control_a <= 8'h00;
            post_code <= 8'h00;
        end
        else if (write) begin
            if (port_post)  post_code <= prev_sd;
            // The lock can only be set. Only a reset of the whole machine clears it
            if (port_92)    control_a <= {4'h0, prev_sd[3] | control_a[3], 1'b0, prev_sd[1], 1'b0};
        end
    end

    assign  cpu_reset_req = ~kbc_reset_n;
    assign  a20_gate      = control_a[1] | kbc_a20;
    assign  password_lock = control_a[3];


    //
    // Card select feedback: a card was addressed since the last read
    //
    logic           feedback;
    logic           prev_read_91 = 1'b0;
    wire            read_91 = port_91 & ~ior_n;

    always_ff @(posedge clock) begin
        prev_read_91 <= read_91;
        if (reset)
            feedback <= 1'b0;
        else if (card_selected)
            feedback <= 1'b1;
        else if (prev_read_91 & ~read_91)
            feedback <= 1'b0;
    end


    //
    // Setup. Bit 3 of 102h always reads 1.
    //
    logic   [1:0]   setup_n;                    // bits 7 and 5 of 94h
    logic   [7:0]   setup_102;
    logic   [3:0]   setup_103;
    logic   [4:0]   setup_104;
    logic   [3:0]   setup_105;

    wire            port_setup = ~aen & ~setup_n[1] & (sa_in >= 10'h102) & (sa_in <= 10'h105);

    always_ff @(posedge clock) begin
        if (reset) begin
            setup_n   <= 2'b11;
            setup_102 <= 8'h00;
            setup_103 <= 4'h0;
            setup_104 <= 5'h1F;
            setup_105 <= 4'hF;
        end
        else if (write) begin
            if (port_94)
                setup_n <= {prev_sd[7], prev_sd[5]};
            if (port_setup)
                case (sa_in[2:0])
                    3'd2:       setup_102 <= prev_sd;
                    3'd3:       setup_103 <= prev_sd[3:0];
                    3'd4:       setup_104 <= prev_sd[4:0];
                    default:    setup_105 <= prev_sd[3:0];
                endcase
        end
    end

    assign  vga_setup_n         = setup_n[0];
    assign  serial_on           = setup_102[0] & setup_102[2];
    assign  parallel_on         = setup_102[0] & setup_102[4];
    assign  parallel_select     = setup_102[6:5];
    assign  parallel_extended   = ~setup_102[7];
    assign  ram_sel             = setup_103[2:0];
    assign  bank_on             = setup_104;
    assign  planar_ram          = setup_105[3];


    //
    // Data
    //
    always_comb
        if (peripheral_oe)
            sd_out = peripheral_d;
        else if (port_91)
            sd_out = {7'h00, feedback};
        else if (port_94)
            sd_out = {setup_n[1], 1'b1, setup_n[0], 5'b11111};
        else if (port_setup)
            case (sa_in[2:0])
                3'd2:       sd_out = setup_102 | 8'h08;
                3'd3:       sd_out = {4'h0, setup_103};
                3'd4:       sd_out = {3'b000, setup_104};
                default:    sd_out = {4'h0, setup_105};
            endcase
        else
            sd_out = control_a;

    assign  sd_oe = peripheral_oe | (~ior_n & (port_91 | port_92 | port_94 | port_setup));

endmodule

`default_nettype wire
