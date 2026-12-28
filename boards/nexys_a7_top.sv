//
// nexys_a7_top
// TOP LEVEL FOR THE DIGILENT NEXYS A7 (ARTIX-7, FORMERLY NEXYS 4 DDR)
//
// IBM PS/1 Model 2011. This file holds what the FPGA board has to provide in place of the
// crystals and the power supply, and joins the parts of the system board: sb1 memory, sb2
// processor, sb3 keyboard and mouse, sb4 system I/O, sb5 clock, serial and parallel ports,
// sb6 video, and sb7 diskette.
//
//   clock      20 MHz: CLK of the 80286, which runs at 10 MHz. All of the
//              system board uses it
//   dot_clock  28.369 or 25 MHz, for the picture. The real ones are 28.322 and 25.175 MHz,
//              and monitors do not mind
//   pwr_good   POWER GOOD from the power supply; pressing CPU RESET drops it,
//              like switching the machine off and on again
//
// The ROM is a file made by scripts/download_roms.sh and scripts/rom_to_mem.sh.
//
// The keyboard is a USB one in the USB HOST connector. The board turns it into a PS/2
// keyboard. The mouse is a PS/2 one, on a Pmod PS2 in the top row of JA.
//
// The serial port goes to the USB connector that also loads the FPGA. It has no modem
// lines there: CTS, DSR and DCD are always on. The parallel port has no connector, and
// its lines read as if no cable were in it.
//
// The picture is on the VGA connector, with the four high bits of each color. The two
// diskette drives are images on the SD card, which scripts/make_sd_image.sh makes. The card
// is read once at the start, and may change while the PC runs: see sd_diskette.sv.
//
// Not here yet: the fixed disk controller, the audio card and the adapter card unit. Their
// interrupts and DMA requests are tied off, reads from them return FF, and writes to them do
// nothing.
//
// Block RAM: the ROM and the video memory take 64 each of the 135 in the A7-100T. The
// A7-50T has 75, so it has to do without the video: VIDEO = 0.
//
// RAM is in the DDR2 of the board, 2.5 MB of it, through the memory controller that
// scripts/create_mig.tcl makes in Vivado.
//
// Pins are in nexys_a7.xdc, but those of the DDR2 are in the memory controller. Benches:
// boards/TESTBENCH/run_tests.sh
//

`default_nettype none

module nexys_a7_top #(
    // POWER GOOD delay is 2^PWR_GOOD_BITS clocks: 210 ms, which also debounces
    // the button. The benches shorten it.
    parameter   PWR_GOOD_BITS   = 22,

    // The file in the ROM sockets, empty for empty sockets: DOS 4.01 and the BIOS of
    // 12/01/89, US
    parameter   ROM_FILE        = "fc0000_us.u23_u28.mem",

    // The RAM card in J5, in KB: 0, 512 or 2048. The board itself has 512 KB
    parameter   RAM_CARD_KB     = 2048,

    // 0 = no VGA. The BIOS then beeps and goes on without it
    parameter   VIDEO           = 1,

    // Crystal of the clock/calendar. The benches raise it.
    parameter   RTC_XTAL_HZ     = 32_768,

    // Diskette: clocks between bytes, for each step of the head, and in a millisecond of the
    // SD card's delays. The benches shorten them.
    parameter   DISKETTE_BYTE_CLOCKS    = 160,
    parameter   DISKETTE_STEP_CLOCKS    = 20_000,
    parameter   SD_CLOCKS_PER_MS        = 20_000
) (
    input   wire            CLK100MHZ,
    input   wire            CPU_RESETN,     // red button, low when pressed

    output  wire    [5:0]   LED,

    // Seven segment display: the POST code
    output  wire            CA, CB, CC, CD, CE, CF, CG, DP,
    output  logic   [7:0]   AN,

    // USB HOST connector: the keyboard
    inout   wire            PS2_CLK,
    inout   wire            PS2_DATA,

    // Pmod JA, pins 1 and 3: the mouse
    inout   wire            MOUSE_DATA,
    inout   wire            MOUSE_CLK,

    // VGA connector
    output  wire    [3:0]   VGA_R,
    output  wire    [3:0]   VGA_G,
    output  wire    [3:0]   VGA_B,
    output  wire            VGA_HS,
    output  wire            VGA_VS,

    // SD card, in SPI mode
    output  wire            SD_RESET,           // 1 = the card has no power
    output  wire            SD_SCK,
    output  wire            SD_CMD,             // to the card
    inout   wire    [3:0]   SD_DAT,             // [0] from the card, [3] card select

    // DDR2 memory
    inout   wire    [15:0]  ddr2_dq,
    inout   wire    [1:0]   ddr2_dqs_p,
    inout   wire    [1:0]   ddr2_dqs_n,
    output  wire    [12:0]  ddr2_addr,
    output  wire    [2:0]   ddr2_ba,
    output  wire            ddr2_ras_n,
    output  wire            ddr2_cas_n,
    output  wire            ddr2_we_n,
    output  wire    [0:0]   ddr2_ck_p,
    output  wire    [0:0]   ddr2_ck_n,
    output  wire    [0:0]   ddr2_cke,
    output  wire    [0:0]   ddr2_cs_n,
    output  wire    [1:0]   ddr2_dm,
    output  wire    [0:0]   ddr2_odt,

    // USB-UART: the serial port. The names are those of the USB side
    input   wire            UART_TXD_IN,
    output  wire            UART_RXD_OUT,

    // Headphone jack: the speaker
    output  wire            AUD_PWM,
    output  wire            AUD_SD
);

    localparam  CLOCK_HZ = 20_000_000;

    //
    // 100 MHz -> 20 MHz, 200 MHz for the DDR2 controller, and two for the picture. Only
    // CLKOUT0 can divide by a fraction.
    //
    wire            clkfb_out;
    wire            clkfb;
    wire            clock_mmcm;
    wire            clock;
    wire            clock_200_mmcm;
    wire            clock_200;
    wire            clock_28_mmcm;
    wire            clock_25_mmcm;
    wire            dot_clock;
    wire    [1:0]   dot_clock_select;
    wire            locked;

    MMCME2_BASE #(
        .CLKIN1_PERIOD      (10.0),
        .DIVCLK_DIVIDE      (1),
        .CLKFBOUT_MULT_F    (10.0),         // VCO at 1000 MHz
        .CLKOUT0_DIVIDE_F   (35.25),
        .CLKOUT1_DIVIDE     (5),
        .CLKOUT2_DIVIDE     (40),
        .CLKOUT3_DIVIDE     (50)
    ) u_mmcm (
        .CLKIN1     (CLK100MHZ),
        .CLKFBIN    (clkfb),
        .CLKFBOUT   (clkfb_out),
        .CLKFBOUTB  (),
        .CLKOUT0    (clock_28_mmcm),
        .CLKOUT0B   (),
        .CLKOUT1    (clock_200_mmcm),
        .CLKOUT1B   (),
        .CLKOUT2    (clock_25_mmcm),
        .CLKOUT2B   (),
        .CLKOUT3    (clock_mmcm),
        .CLKOUT3B   (),
        .CLKOUT4    (),
        .CLKOUT5    (),
        .CLKOUT6    (),
        .LOCKED     (locked),
        .PWRDWN     (1'b0),
        .RST        (1'b0)
    );

    BUFG u_bufg_fb      (.I(clkfb_out),  .O(clkfb));
    BUFG u_bufg_clock   (.I(clock_mmcm), .O(clock));
    BUFG u_bufg_200     (.I(clock_200_mmcm), .O(clock_200));

    BUFGMUX u_bufg_dot  (.I0(clock_25_mmcm), .I1(clock_28_mmcm), .S(dot_clock_select == 2'd1),
                         .O(dot_clock));


    //
    // POWER GOOD: goes high once the clock is locked, the DDR2 is ready and the button
    // has been up for the whole delay
    //
    (* ASYNC_REG = "TRUE" *)
    logic   [1:0]                   locked_sync = 2'b00;
    (* ASYNC_REG = "TRUE" *)
    logic   [1:0]                   button_n_sync = 2'b00;
    logic   [PWR_GOOD_BITS-1:0]     pwr_good_count = '0;
    logic                           pwr_good = 1'b0;
    wire                            ddr2_ready;

    always_ff @(posedge clock) begin
        locked_sync   <= {locked_sync[0], locked & ddr2_ready};
        button_n_sync <= {button_n_sync[0], CPU_RESETN};
    end

    always_ff @(posedge clock) begin
        if (~locked_sync[1] | ~button_n_sync[1]) begin
            pwr_good_count <= '0;
            pwr_good       <= 1'b0;
        end
        else if (&pwr_good_count)
            pwr_good       <= 1'b1;
        else
            pwr_good_count <= pwr_good_count + 1'b1;
    end


    //
    // Timer clock: 14.31818 MHz / 12 = 1.193182 MHz
    //
    // It toggles at twice that, 21/176 of 20 MHz, which is exact.
    //
    logic   [7:0]   timer_sum = 8'd0;
    logic           timer_clk = 1'b0;

    always_ff @(posedge clock) begin
        if (timer_sum >= 8'd176 - 8'd21) begin
            timer_sum <= timer_sum - (8'd176 - 8'd21);
            timer_clk <= ~timer_clk;
        end
        else
            timer_sum <= timer_sum + 8'd21;
    end


    //
    // System bus
    //
    // Released command lines read 1, so the drivers can be ANDed. Data that
    // nothing drives reads FF.
    //
    wire            reset;
    wire            hold;
    wire            hlda;
    wire            aen;
    wire            intr;
    wire            nmi;
    wire            hot_reset;
    wire            a20_gate;
    wire            password_lock;
    wire            rom_cs_n;
    wire            f16;
    wire            ram_cs_n;
    wire            ram_ready;
    wire    [15:0]  ram_d;
    wire    [2:0]   ram_sel;
    wire    [4:0]   bank_on;
    wire            planar_ram;
    wire            serial_on;
    wire            parallel_on;
    wire    [1:0]   parallel_select;
    wire            parallel_extended;
    wire            ale;
    wire            halted;
    wire            inta_n;

    wire    [23:0]  cpu_sa;
    wire            cpu_sbhe_n;
    wire    [15:0]  cpu_sd;
    wire            cpu_memr_n;
    wire            cpu_memw_n;
    wire            cpu_ior_n;
    wire            cpu_iow_n;

    wire    [23:0]  dma_sa;
    wire            dma_sbhe_n;
    wire            dma_memr_n;
    wire            dma_memw_n;
    wire            dma_ior_n;
    wire            dma_iow_n;
    wire    [7:0]   dack_n;
    wire            tc;

    wire    [15:0]  sb1_sd;
    wire            sb1_sd_oe;
    wire    [7:0]   sb3_sd;
    wire            sb3_sd_oe;
    wire    [7:0]   sb4_sd;
    wire            sb4_sd_oe;
    wire    [7:0]   sb5_sd;
    wire            sb5_sd_oe;
    wire    [7:0]   sb6_sd;
    wire            sb6_sd_oe;
    wire    [7:0]   sb7_sd;
    wire            sb7_sd_oe;

    wire    [23:0]  sa      = aen ? dma_sa : cpu_sa;
    wire            sbhe_n  = aen ? dma_sbhe_n : cpu_sbhe_n;
    wire            memr_n  = cpu_memr_n & (dma_memr_n | ~aen);
    wire            memw_n  = cpu_memw_n & (dma_memw_n | ~aen);
    wire            ior_n   = cpu_ior_n  & (dma_ior_n  | ~aen);
    wire            iow_n   = cpu_iow_n  & (dma_iow_n  | ~aen);

    // Adapter card unit, empty. The benches force these to be an adapter card.
    wire    [15:0]  slot_sd     = 16'hFFFF;
    wire            slot_sd_oe  = 1'b0;
    wire    [7:0]   slot_drq    = 8'h00;
    wire            io_ch_rdy   = 1'b1;
    wire            io_ch_ck_n  = 1'b1;

    // DMA 1 moves bytes on SD7-SD0, but odd bytes of memory are on SD15-SD8, so
    // they cross over
    wire            dma_byte    = aen & (dack_n[7:5] == 3'b111);
    wire            dma_odd     = dma_byte & sa[0];

    // Data that a card gets
    wire    [15:0]  read_sd     = sb1_sd_oe  ? sb1_sd :
                                  sb3_sd_oe  ? {8'hFF, sb3_sd} :
                                  sb4_sd_oe  ? {8'hFF, sb4_sd} :
                                  sb5_sd_oe  ? {8'hFF, sb5_sd} :
                                  sb6_sd_oe  ? {8'hFF, sb6_sd} :
                                  sb7_sd_oe  ? {8'hFF, sb7_sd} :
                                  slot_sd_oe ? slot_sd : 16'hFFFF;
    wire    [15:0]  sd          = ~aen & (~memw_n | ~iow_n) ? cpu_sd :
                                  dma_odd & sb1_sd_oe ? {sb1_sd[15:8], sb1_sd[15:8]} : read_sd;

    // Data that memory gets
    wire    [15:0]  dma_sd      = sb7_sd_oe ? {8'hFF, sb7_sd} : slot_sd;
    wire    [15:0]  write_sd    = ~aen    ? cpu_sd :
                                  dma_odd ? {dma_sd[7:0], dma_sd[7:0]} : dma_sd;


    //
    // sb1: RAM, ROM, port 61h and NMI
    //
    wire            refresh_req;
    wire            timer_2_out;
    wire            speaker;
    wire            kybd_cs_n;
    wire            rtc_as;
    wire            rtc_ds_n;
    wire            rtc_rw_n;

    sb1 #(
        .ROM_FILE       (ROM_FILE),
        .RAM_CARD_KB    (RAM_CARD_KB)
    ) u_sb1 (
        .clock          (clock),
        .reset          (reset),

        .sa             (sa),
        .sbhe_n         (sbhe_n),
        .aen            (aen),
        .sd_in          (write_sd),
        .sd_out         (sb1_sd),
        .sd_oe          (sb1_sd_oe),
        .memr_n         (memr_n),
        .memw_n         (memw_n),
        .ior_n          (ior_n),
        .iow_n          (iow_n),

        .ram_cs_n       (ram_cs_n),
        .md_in          (ram_d),

        .rom_cs_n       (rom_cs_n),
        .f16            (f16),
        .nmi            (nmi),

        .refresh_req    (refresh_req),
        .timer_2_out    (timer_2_out),
        .password_lock  (password_lock),
        .ram_sel        (ram_sel),
        .bank_on        (bank_on),
        .planar_ram     (planar_ram),

        .kybd_cs_n      (kybd_cs_n),

        .rtc_as         (rtc_as),
        .rtc_ds_n       (rtc_ds_n),
        .rtc_rw_n       (rtc_rw_n),

        .io_ch_ck_n     (io_ch_ck_n),
        .speaker        (speaker)
    );


    //
    // The RAM that sb1 selects, in the DDR2
    //
    wire            ui_clk;
    wire            ui_reset;
    wire    [26:0]  app_addr;
    wire    [2:0]   app_cmd;
    wire            app_en;
    wire            app_rdy;
    wire    [127:0] app_wdf_data;
    wire    [15:0]  app_wdf_mask;
    wire            app_wdf_wren;
    wire            app_wdf_end;
    wire            app_wdf_rdy;
    wire    [127:0] app_rd_data;
    wire            app_rd_data_valid;

    ddr2_ram u_ddr2_ram (
        .clock              (clock),
        .cs_n               (ram_cs_n),
        .a                  (sa[22:0]),
        .be_n               ({sbhe_n, sa[0]}),
        .rd_n               (memr_n),
        .wr_n               (memw_n),
        .d_in               (write_sd),
        .d_out              (ram_d),
        .ready              (ram_ready),

        .ui_clk             (ui_clk),
        .ui_reset           (ui_reset),
        .app_addr           (app_addr),
        .app_cmd            (app_cmd),
        .app_en             (app_en),
        .app_rdy            (app_rdy),
        .app_wdf_data       (app_wdf_data),
        .app_wdf_mask       (app_wdf_mask),
        .app_wdf_wren       (app_wdf_wren),
        .app_wdf_end        (app_wdf_end),
        .app_wdf_rdy        (app_wdf_rdy),
        .app_rd_data        (app_rd_data),
        .app_rd_data_valid  (app_rd_data_valid)
    );

    mig_ddr2 u_mig (
        .ddr2_dq                (ddr2_dq),
        .ddr2_dqs_p             (ddr2_dqs_p),
        .ddr2_dqs_n             (ddr2_dqs_n),
        .ddr2_addr              (ddr2_addr),
        .ddr2_ba                (ddr2_ba),
        .ddr2_ras_n             (ddr2_ras_n),
        .ddr2_cas_n             (ddr2_cas_n),
        .ddr2_we_n              (ddr2_we_n),
        .ddr2_ck_p              (ddr2_ck_p),
        .ddr2_ck_n              (ddr2_ck_n),
        .ddr2_cke               (ddr2_cke),
        .ddr2_cs_n              (ddr2_cs_n),
        .ddr2_dm                (ddr2_dm),
        .ddr2_odt               (ddr2_odt),

        // 200 MHz, which is its reference clock too
        .sys_clk_i              (clock_200),
        .sys_rst                (locked),           // active low
        .init_calib_complete    (ddr2_ready),

        .ui_clk                 (ui_clk),
        .ui_clk_sync_rst        (ui_reset),
        .app_addr               (app_addr),
        .app_cmd                (app_cmd),
        .app_en                 (app_en),
        .app_rdy                (app_rdy),
        .app_wdf_data           (app_wdf_data),
        .app_wdf_mask           (app_wdf_mask),
        .app_wdf_wren           (app_wdf_wren),
        .app_wdf_end            (app_wdf_end),
        .app_wdf_rdy            (app_wdf_rdy),
        .app_rd_data            (app_rd_data),
        .app_rd_data_valid      (app_rd_data_valid),
        .app_rd_data_end        (),
        .app_sr_req             (1'b0),
        .app_ref_req            (1'b0),
        .app_zq_req             (1'b0),
        .app_sr_active          (),
        .app_ref_ack            (),
        .app_zq_ack             ()
    );


    //
    // sb2: processor and bus control
    //
    // The RAM and ROM of the board have 16 bits. All I/O and the video have 8, and so does an
    // address with nothing there, as no card pulls MEM CS16 or I/O CS16.
    //
    wire            memory_cycle = ~cpu_memr_n | ~cpu_memw_n;

    sb2 u_sb2 (
        .clock          (clock),

        .pwr_good       (pwr_good),
        .reset          (reset),
        .hot_reset      (hot_reset),

        .intr           (intr),
        .nmi            (nmi),
        .hold           (hold),
        .hlda           (hlda),

        .a20_gate       (a20_gate),
        .cs16_n         (~(memory_cycle & f16)),
        .rom_cs_n       (rom_cs_n),
        .io_ch_rdy      (io_ch_rdy & ram_ready),

        .sa             (cpu_sa),
        .sbhe_n         (cpu_sbhe_n),
        .sa_oe          (),
        .sd_in          (read_sd),
        .sd_out         (cpu_sd),
        .sd_oe          (),
        .memr_n         (cpu_memr_n),
        .memw_n         (cpu_memw_n),
        .ior_n          (cpu_ior_n),
        .iow_n          (cpu_iow_n),
        .inta_n         (inta_n),
        .ale            (ale),

        .halted         (halted)
    );


    //
    // sb3: keyboard and mouse
    //
    wire            kb_clock_low;
    wire            kb_data_low;
    wire            ms_clock_low;
    wire            ms_data_low;
    wire            kbc_reset_n;
    wire            kbc_a20;
    wire            keyboard_irq;
    wire            mouse_irq;

    sb3 #(
        .RAM_CARD_KB    (RAM_CARD_KB),
        .CLOCK_HZ       (CLOCK_HZ)
    ) u_sb3 (
        .clock          (clock),
        .reset          (reset),

        .kybd_cs_n      (kybd_cs_n),
        .sa2            (cpu_sa[2]),
        .ior_n          (cpu_ior_n),
        .iow_n          (cpu_iow_n),
        .sd_in          (cpu_sd[7:0]),
        .sd_out         (sb3_sd),
        .sd_oe          (sb3_sd_oe),

        .kb_clock_in    (PS2_CLK),
        .kb_clock_low   (kb_clock_low),
        .kb_data_in     (PS2_DATA),
        .kb_data_low    (kb_data_low),
        .ms_clock_in    (MOUSE_CLK),
        .ms_clock_low   (ms_clock_low),
        .ms_data_in     (MOUSE_DATA),
        .ms_data_low    (ms_data_low),

        .kbc_reset_n    (kbc_reset_n),
        .kbc_a20        (kbc_a20),
        .keyboard_irq   (keyboard_irq),
        .mouse_irq      (mouse_irq)
    );

    // Open drain, with pull-ups in the FPGA
    assign  PS2_CLK    = kb_clock_low ? 1'b0 : 1'bz;
    assign  PS2_DATA   = kb_data_low  ? 1'b0 : 1'bz;
    assign  MOUSE_CLK  = ms_clock_low ? 1'b0 : 1'bz;
    assign  MOUSE_DATA = ms_data_low  ? 1'b0 : 1'bz;


    //
    // sb4: interrupts, DMA, timer and system control
    //
    wire            rtc_irq;
    wire            serial_irq;
    wire            parallel_irq;
    wire            diskette_irq;
    wire            diskette_drq;
    wire            video_irq;
    wire            vga_setup_n;
    wire    [7:0]   post_code;

    sb4 u_sb4 (
        .clock          (clock),
        .reset          (reset),

        .irq            ({3'b000, mouse_irq, 2'b00, video_irq, rtc_irq,
                          parallel_irq, diskette_irq, 1'b0, serial_irq,
                          2'b00, keyboard_irq, 1'b0}),
        .inta_n         (inta_n),
        .intr           (intr),

        .hold           (hold),
        .hlda           (hlda),
        .io_ch_rdy      (io_ch_rdy & ram_ready),
        .drq            (slot_drq | {5'b00000, diskette_drq, 2'b00}),
        .dack_n         (dack_n),
        .tc             (tc),
        .aen            (aen),

        .timer_clk      (timer_clk),
        .refresh_req    (refresh_req),
        .timer_2_out    (timer_2_out),

        .sa_in          (cpu_sa[9:0]),
        .sa_out         (dma_sa),
        .sbhe_n_out     (dma_sbhe_n),
        .ior_n          (cpu_ior_n),
        .iow_n          (cpu_iow_n),
        .ior_n_out      (dma_ior_n),
        .iow_n_out      (dma_iow_n),
        .memr_n_out     (dma_memr_n),
        .memw_n_out     (dma_memw_n),
        .sd_in          (cpu_sd[7:0]),
        .sd_out         (sb4_sd),
        .sd_oe          (sb4_sd_oe),

        .kbc_reset_n    (kbc_reset_n),
        .kbc_a20        (kbc_a20),
        .a20_gate       (a20_gate),
        .cpu_reset_req  (hot_reset),
        .password_lock  (password_lock),
        .ram_sel        (ram_sel),
        .bank_on        (bank_on),
        .planar_ram     (planar_ram),

        .serial_on          (serial_on),
        .parallel_on        (parallel_on),
        .parallel_select    (parallel_select),
        .parallel_extended  (parallel_extended),

        .vga_setup_n    (vga_setup_n),

        .card_selected  (1'b0),                 // no fixed disk controller

        .post_code      (post_code)
    );


    //
    // sb5: clock/calendar, serial and parallel ports
    //
    // Lines of the parallel port with nothing in it. The benches force them to be a printer.
    wire    [7:0]   printer_d = 8'hFF;
    wire            printer_ack_n = 1'b1;
    wire            printer_strobe_n;

    sb5 #(
        .CLOCK_HZ       (CLOCK_HZ),
        .RTC_XTAL_HZ    (RTC_XTAL_HZ)
    ) u_sb5 (
        .clock          (clock),
        .pwr_good       (pwr_good),
        .reset          (reset),

        .rtc_as         (rtc_as),
        .rtc_ds_n       (rtc_ds_n),
        .rtc_rw_n       (rtc_rw_n),

        .serial_on          (serial_on),
        .parallel_on        (parallel_on),
        .parallel_select    (parallel_select),
        .parallel_extended  (parallel_extended),

        .sa             (cpu_sa[9:0]),
        .aen            (aen),
        .ior_n          (cpu_ior_n),
        .iow_n          (cpu_iow_n),
        .sd_in          (cpu_sd[7:0]),
        .sd_out         (sb5_sd),
        .sd_oe          (sb5_sd_oe),

        .rtc_irq        (rtc_irq),
        .serial_irq     (serial_irq),
        .parallel_irq   (parallel_irq),

        .sin            (UART_TXD_IN),
        .sout           (UART_RXD_OUT),
        .cts_n          (1'b0),
        .dsr_n          (1'b0),
        .dcd_n          (1'b0),
        .ri_n           (1'b1),
        .rts_n          (),
        .dtr_n          (),

        .pd_in          (printer_d),
        .pd_out         (),
        .pd_oe          (),
        .busy           (1'b1),
        .ack_n          (printer_ack_n),
        .pe             (1'b1),
        .slct           (1'b1),
        .error_n        (1'b1),
        .strobe_n       (printer_strobe_n),
        .autofd_n       (),
        .init_n         (),
        .slctin_n       ()
    );


    //
    // sb6: video
    //
    generate
        if (VIDEO != 0) begin : video
            wire    [5:0]   red;
            wire    [5:0]   green;
            wire    [5:0]   blue;

            sb6 u_sb6 (
                .clock          (clock),
                .reset          (reset),

                .sa             (sa),
                .aen            (aen),
                .memr_n         (memr_n),
                .memw_n         (memw_n),
                .ior_n          (cpu_ior_n),
                .iow_n          (cpu_iow_n),
                .setup_n        (vga_setup_n),
                .sd_in          (write_sd[7:0]),
                .sd_out         (sb6_sd),
                .sd_oe          (sb6_sd_oe),
                .irq            (video_irq),

                .dot_clock      (dot_clock),
                .clock_select   (dot_clock_select),

                .red            (red),
                .green          (green),
                .blue           (blue),
                .hsync          (VGA_HS),
                .vsync          (VGA_VS)
            );

            assign  VGA_R = red[5:2];
            assign  VGA_G = green[5:2];
            assign  VGA_B = blue[5:2];
        end
        else begin : no_video
            assign  sb6_sd           = 8'hFF;
            assign  sb6_sd_oe        = 1'b0;
            assign  video_irq        = 1'b0;
            assign  dot_clock_select = 2'd0;
            assign  VGA_R            = 4'd0;
            assign  VGA_G            = 4'd0;
            assign  VGA_B            = 4'd0;
            assign  VGA_HS           = 1'b1;
            assign  VGA_VS           = 1'b1;
        end
    endgenerate


    //
    // sb7: diskette, with two drives on the SD card
    //
    wire    [1:0]   diskette_select_n;
    wire            diskette_step_n;
    wire            diskette_direction_n;
    wire            diskette_head_1_n;
    wire            diskette_track_0_n;
    wire            diskette_protect_n;
    wire            diskette_change_n;
    wire    [6:0]   diskette_track;
    wire    [7:0]   diskette_sectors;
    wire            diskette_start;
    wire            diskette_write;
    wire    [7:0]   diskette_sector;
    wire            diskette_busy;
    wire            diskette_done;
    wire            diskette_error;
    wire    [8:0]   buffer_address;
    wire    [7:0]   buffer_wdata;
    wire            buffer_write;
    wire    [7:0]   buffer_rdata;

    sb7 #(
        .BYTE_CLOCKS    (DISKETTE_BYTE_CLOCKS),
        .STEP_CLOCKS    (DISKETTE_STEP_CLOCKS)
    ) u_sb7 (
        .clock                  (clock),
        .reset                  (reset),

        .sa                     (sa[9:0]),
        .aen                    (aen),
        .ior_n                  (ior_n),
        .iow_n                  (iow_n),
        .sd_in                  (sd[7:0]),
        .sd_out                 (sb7_sd),
        .sd_oe                  (sb7_sd_oe),
        .irq                    (diskette_irq),
        .drq                    (diskette_drq),
        .dack_n                 (dack_n[2]),
        .tc                     (tc),

        .drive_select_n         (diskette_select_n),
        .step_n                 (diskette_step_n),
        .direction_n            (diskette_direction_n),
        .head_1_select_n        (diskette_head_1_n),
        .track_0_n              (diskette_track_0_n),
        .write_protect_n        (diskette_protect_n),
        .diskette_change_n      (diskette_change_n),
        .drive_2_installed_n    (1'b0),

        .track                  (diskette_track),
        .sectors                (diskette_sectors),
        .start                  (diskette_start),
        .write_sector           (diskette_write),
        .sector                 (diskette_sector),
        .busy                   (diskette_busy),
        .done                   (diskette_done),
        .error                  (diskette_error),
        .buffer_address         (buffer_address),
        .buffer_wdata           (buffer_wdata),
        .buffer_write           (buffer_write),
        .buffer_rdata           (buffer_rdata)
    );

    // The reset is the FPGA's own, so that resetting the PC does not cut a write short
    logic   [3:0]   sd_reset = 4'hF;
    wire            sd_ready;

    always_ff @(posedge clock)
        sd_reset <= {sd_reset[2:0], ~locked_sync[1]};

    sd_diskette #(
        .CLOCKS_PER_MS  (SD_CLOCKS_PER_MS)
    ) u_sd_diskette (
        .clock              (clock),
        .reset              (sd_reset[3]),

        .drive_select_n     (diskette_select_n),
        .step_n             (diskette_step_n),
        .direction_n        (diskette_direction_n),
        .select_head_1_n    (diskette_head_1_n),
        .track_0_n          (diskette_track_0_n),
        .write_protect_n    (diskette_protect_n),
        .diskette_change_n  (diskette_change_n),

        .track              (diskette_track),
        .sectors            (diskette_sectors),
        .start              (diskette_start),
        .write_sector       (diskette_write),
        .sector             (diskette_sector),
        .busy               (diskette_busy),
        .done               (diskette_done),
        .error              (diskette_error),
        .buffer_address     (buffer_address),
        .buffer_wdata       (buffer_wdata),
        .buffer_write       (buffer_write),
        .buffer_rdata       (buffer_rdata),

        .ready              (sd_ready),

        .sd_power_n         (SD_RESET),
        .sd_sck             (SD_SCK),
        .sd_cs_n            (SD_DAT[3]),
        .sd_mosi            (SD_CMD),
        .sd_miso            (SD_DAT[0])
    );

    assign  SD_DAT[2:0] = 3'bzzz;


    //
    // Speaker. The filter of the board pulls AUD_PWM up, so it is only ever pulled
    // low.
    //
    assign  AUD_PWM = speaker ? 1'bz : 1'b0;
    assign  AUD_SD  = 1'b1;


    //
    // POST code on the two right digits
    //
    logic   [15:0]  digit_count = 16'd0;    // 1.6 ms for each digit
    logic   [6:0]   segments_n;
    wire            digit = digit_count[15];
    wire    [3:0]   nibble = digit ? post_code[7:4] : post_code[3:0];

    always_ff @(posedge clock)
        digit_count <= digit_count + 1'b1;

    always_comb
        case (nibble)                       // GFEDCBA
            4'h0:       segments_n = 7'b1000000;
            4'h1:       segments_n = 7'b1111001;
            4'h2:       segments_n = 7'b0100100;
            4'h3:       segments_n = 7'b0110000;
            4'h4:       segments_n = 7'b0011001;
            4'h5:       segments_n = 7'b0010010;
            4'h6:       segments_n = 7'b0000010;
            4'h7:       segments_n = 7'b1111000;
            4'h8:       segments_n = 7'b0000000;
            4'h9:       segments_n = 7'b0010000;
            4'hA:       segments_n = 7'b0001000;
            4'hB:       segments_n = 7'b0000011;
            4'hC:       segments_n = 7'b1000110;
            4'hD:       segments_n = 7'b0100001;
            4'hE:       segments_n = 7'b0000110;
            default:    segments_n = 7'b0001110;
        endcase

    assign  {CG, CF, CE, CD, CC, CB, CA} = segments_n;
    assign  DP = 1'b1;
    assign  AN = {6'b111111, ~digit, digit};


    //
    // LEDs
    //
    //   0   POWER GOOD
    //   1   the 80286 is halted
    //   2   blinks at about 0.6 Hz, counted from clock
    //   3   blinks while the 80286 runs bus cycles, counted from ALE
    //   4   an SD card with diskettes is in the slot
    //   5   a diskette drive is selected
    //
    logic   [24:0]  blink_count = 25'd0;
    logic   [20:0]  ale_count = 21'd0;

    always_ff @(posedge clock) begin
        blink_count <= blink_count + 1'b1;
        if (ale)
            ale_count <= ale_count + 1'b1;
    end

    assign  LED = {~&diskette_select_n, sd_ready, ale_count[20], blink_count[24], halted, pwr_good};

endmodule

`default_nettype wire
