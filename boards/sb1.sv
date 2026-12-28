//
// sb1
// PS/1 MODEL 2011 SYSTEM BOARD, PART 1: SYSTEM RAM AND ROM
//
// Source: IBM Personal System/1 Computer Technical Reference, 57F1970, called TR below,
// and the BIOS of 12/01/89, addresses in F000. There is no schematic, so the parts have
// the numbers of the ps2-25 repository, whose Model 25 286 has nearly the same design.
//
//   U17, U22, U27, U35   TMS44C256   512 KB of RAM on the board   ddr2_ram, in the top file
//   J5                   card with 512 KB or 2 MB more            ddr2_ram too
//   U23, U28             27C010      256 KB of ROM                rom128kx16
//   U2, U7               VL82C304    memory decode, port 61h and  in this file
//                                    NMI, among other things
//
//   000000-09FFFF   RAM
//   0E0000-0FFFFF   ROM, the BIOS. The same as FE0000-FFFFFF
//   100000-2DFFFF   RAM, as much as there is
//   F80000-FBFFFF   ROM in countries other than the US (U18, U36), not here
//   FC0000-FFFFFF   ROM: DOS 4.01, and the BIOS from FE0000. The 80286 starts here
//
// How much RAM answers comes from sb4, where the BIOS writes it to the setup registers:
//   ram_sel   103h   0  512 KB       1  640 KB
//                    2  640 KB, and 384 KB from 100000
//                    3  640 KB, and 1408 KB from 100000
//                    5  640 KB, and 1920 KB from 100000
//             from the tables at 0FFF, 1003 and 1416 of the BIOS. 4, 6 and 7 are not in
//             them, and are taken to be 1
//   bank_on   104h   a bit for each 128 KB below 640 KB, bit 0 the lowest: 0 = no RAM
//                    there (TR figure 3-159)
//   planar_ram       bit 3 of 105h: 0 = the RAM of the board is off and the card starts at 0.
//                    The BIOS does this when it finds the first 512 KB bad (0540). That
//                    the bit works like this is read from there
//
// What is behind an address does not change with ram_sel or planar_ram here, only
// whether it answers.
//
//   061       port B
//               write  0 timer 2 gate, 1 speaker data, 2 parity check off,
//                      3 channel check off
//               read   the same, 4 refresh toggle, 5 timer 2 out,
//                      6 channel check, 7 parity check
//   060, 064  8042, in sb3
//   070, 071  clock/calendar address and data, in sb5. Bit 7 of 70h masks NMI
//
// The DDR2 of the Nexys A7 stands in for the RAM, so there is no RAS and CAS timing. The
// real machine has no parity either.
//
// RAM and ROM have 16 bits. The address A0 and SBHE# choose the byte lanes of a write.
// A read always drives both.
//
// The A20 gate is in sb2, where the address is made.
//

`default_nettype none

module sb1 #(
    parameter   ROM_FILE    = "",
    parameter   RAM_CARD_KB = 2048              // card in J5: 0, 512 or 2048
) (
    input   wire            clock,
    input   wire            reset,

    // System bus
    input   wire    [23:0]  sa,
    input   wire            sbhe_n,
    input   wire            aen,
    input   wire    [15:0]  sd_in,
    output  wire    [15:0]  sd_out,
    output  wire            sd_oe,
    input   wire            memr_n,
    input   wire            memw_n,
    input   wire            ior_n,
    input   wire            iow_n,

    // RAM
    output  wire            ram_cs_n,
    input   wire    [15:0]  md_in,

    // sb2
    output  wire            rom_cs_n,
    output  wire            f16,                // RAM or ROM of this board, 16 bits
    output  wire            nmi,

    // sb3
    output  wire            kybd_cs_n,

    // sb4
    input   wire            refresh_req,
    input   wire            timer_2_out,
    input   wire            password_lock,
    input   wire    [2:0]   ram_sel,
    input   wire    [4:0]   bank_on,
    input   wire            planar_ram,

    // sb5: the strobes of the DS1287
    output  wire            rtc_as,
    output  wire            rtc_ds_n,           // read
    output  wire            rtc_rw_n,           // write

    input   wire            io_ch_ck_n,         // error on an adapter card
    output  wire            speaker
);

    //
    // Memory decode
    //
    assign  rom_cs_n = ~((sa[23:17] == 7'b0000_111) | (sa[23:18] == 6'b1111_11));

    // What is fitted, and how much of it ram_sel lets answer, in units of 128 KB. The
    // first five go below 640 KB and the others from 1 MB.
    wire    [4:0]   fitted = 5'(RAM_CARD_KB / 128) + (planar_ram ? 5'd4 : 5'd0);
    logic   [4:0]   selected;

    always_comb
        case (ram_sel)
            3'd0:       selected = 5'd4;
            3'd2:       selected = 5'd8;
            3'd3:       selected = 5'd16;
            3'd5:       selected = 5'd20;
            default:    selected = 5'd5;
        endcase

    wire    [6:0]   block = sa[23:17];
    wire            low   = (block < 7'd5);
    wire            high  = (block >= 7'd8) & (block < 7'd23);
    wire    [4:0]   index = low ? block[4:0] : block[4:0] - 5'd3;
    wire            ram_here = (low ? bank_on[block[2:0]] : high) &
                               (index < fitted) & (index < selected);

    assign  ram_cs_n = ~ram_here;

    assign  f16      = ~rom_cs_n | ~ram_cs_n;

    //
    // U23 and U28: ROM
    //
    wire    [15:0]  rom_d;
    wire            rom_oe;

    rom128kx16 #(
        .MEM_FILE       (ROM_FILE)
    ) u23_u28_rom (
        .clock          (clock),
        .ce_n           (rom_cs_n),
        .oe_n           (memr_n),
        .a              (sa[17:1]),
        .d              (rom_d),
        .d_oe           (rom_oe)
    );


    //
    // Port B and the NMI mask. A register takes the data as IOW# goes high.
    //
    logic           prev_iow_n = 1'b1;
    logic   [7:0]   prev_sd;
    logic   [3:0]   control_b;
    logic           nmi_off;
    logic           password;                   // 70h points at 38h-3Fh. Bit 6 does not count

    wire            port_61 = ~aen & (sa[9:0] == 10'h061);
    wire            port_70 = ~aen & (sa[9:0] == 10'h070);
    wire            port_71 = ~aen & (sa[9:0] == 10'h071);

    assign  kybd_cs_n = aen | ~(sa[9:0] == 10'h060 | sa[9:0] == 10'h064);

    always_ff @(posedge clock) begin
        prev_iow_n <= iow_n;
        prev_sd    <= sd_in[7:0];
        if (reset) begin
            control_b <= 4'b1100;               // checks off
            nmi_off   <= 1'b1;
            password  <= 1'b0;
        end
        else if (iow_n & ~prev_iow_n) begin
            if (port_61)
                control_b <= prev_sd[3:0];
            if (port_70) begin
                nmi_off  <= prev_sd[7];
                password <= (prev_sd[5:3] == 3'b111);
            end
        end
    end

    assign  speaker = control_b[1] & timer_2_out;

    // Changes with every refresh request of timer 1
    logic           refresh_toggle = 1'b0;
    logic           prev_refresh_req = 1'b0;

    always_ff @(posedge clock) begin
        prev_refresh_req <= refresh_req;
        if (refresh_req & ~prev_refresh_req)
            refresh_toggle <= ~refresh_toggle;
    end

    // The channel check holds until port 61h turns it off. There is no parity.
    logic           channel_check;

    always_ff @(posedge clock) begin
        if (reset | control_b[3])
            channel_check <= 1'b0;
        else if (~io_ch_ck_n)
            channel_check <= 1'b1;
    end

    assign  nmi = channel_check & ~nmi_off;


    //
    // Strobes of the clock/calendar
    //
    // The lock hides the password, in 38h-3Fh, until the machine is reset. CS# of
    // the DS1287 is grounded, so the lock works on the strobes here. TR says that POST
    // does not support a password, but it documents the lock.
    //
    wire            locked = password & password_lock;

    assign  rtc_as   = port_70 & ~iow_n;
    assign  rtc_ds_n = ~port_71 | ior_n | locked;
    assign  rtc_rw_n = ~port_71 | iow_n | locked;


    //
    // Data
    //
    wire            port_61_oe = port_61 & ~ior_n;

    assign  sd_out = port_61_oe ? {8'hFF, 1'b0, channel_check, timer_2_out, refresh_toggle, control_b} :
                     rom_oe     ? rom_d : md_in;
    assign  sd_oe  = port_61_oe | rom_oe | (~ram_cs_n & ~memr_n);

endmodule

`default_nettype wire
