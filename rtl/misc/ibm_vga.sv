//
// ibm_vga
// IBM VIDEO GRAPHICS ARRAY (90X8941 in the PS/1 Model 2011)
//
// Source: IBM Personal System/1 Computer Technical Reference, 57F1970, pages 3-14 to 3-110,
// called TR below, and the BIOS of 12/01/89.
//
// The CRT controller, sequencer, graphics controller and attribute controller. The 256 KB of
// memory (video_ram.sv) and the DAC (imsg171.sv) are outside, as on the board.
//
//   102          option select, only while setup_n is low. Bit 0 = 0 puts the VGA to sleep
//   3C0, 3C1     attribute controller       3C2, 3CC, 3CA  miscellaneous output, feature
//   3C3          bit 0 = VGA enable         3C4, 3C5       sequencer
//   3C6-3C9      the DAC, through dac_cs    3CE, 3CF       graphics controller
//   3x4, 3x5     CRT controller             3xA            input status 1
//                x is D, or B if bit 0 of the miscellaneous output register is 0
//
// Clocks
//   The registers and the processor's side of the memory run on clock. The picture runs on
//   dot_clock, 25.175 or 28.322 MHz as clock_select says, and has its own copy of the
//   registers. The memory has two ports, so nothing ever waits.
//
// Differences from the chip
//   - Shift load and shift 4 (clocking mode bits 2 and 4) do nothing. No BIOS mode sets them.
//   - The skew of display enable (end horizontal blanking bits 6-5) does nothing.
//   - A sequencer reset blanks the screen, but does not stop the counters.
//   - Test bits and refresh cycles are only stored.
//
// Where TR is wrong or not clear
//   - It says that bit 5 of the miscellaneous output register = 1 selects the high page of
//     64 KB. The BIOS sets it in all modes and shows the low page, so it is the other way.
//   - The BIOS never writes 102h of the VGA, so a reset wakes the VGA. It writes 3C3h only
//     after it has set the first modes, so a reset enables the VGA too.
//   - TR does not say how long a character takes from the memory to the screen. The syncs do
//     not wait for it, so the picture is later than the registers say: two characters, and
//     three for text, which has the font to read as well. The register values of the BIOS
//     give the usual timing of each mode only with this.
//   - The interrupt comes at the start of the vertical retrace (page 3-57), not at the end
//     of the picture (page 3-73).
//
// Bench: rtl/misc/TESTBENCH/ibm_vga_tb.sv
//

`default_nettype none

module ibm_vga (
    input   wire            clock,
    input   wire            reset,

    // Processor. DMA may use the memory, and aen keeps it away from the ports
    input   wire    [23:0]  a,
    input   wire            aen,
    input   wire            memr_n,
    input   wire            memw_n,
    input   wire            ior_n,
    input   wire            iow_n,
    input   wire            setup_n,
    input   wire    [7:0]   d_in,
    output  logic   [7:0]   d_out,
    output  wire            d_oe,
    output  wire            irq,

    // DAC
    output  wire            dac_cs,             // 3C6-3C9
    input   wire            sense,              // no color is above its threshold

    // Video memory, processor's port. One byte for each map, map 0 at the right
    output  wire    [15:0]  ram_a,
    output  wire    [3:0]   ram_we,
    output  logic   [31:0]  ram_d_out,
    input   wire    [31:0]  ram_d_in,           // one clock after ram_a

    // Video memory, picture's port
    input   wire            dot_clock,
    output  wire    [1:0]   clock_select,       // 0 = 25.175 MHz, 1 = 28.322 MHz
    output  wire    [15:0]  display_a,
    input   wire    [31:0]  display_d,          // one dot_clock after display_a

    // Picture
    output  logic   [7:0]   p,
    output  logic           blank_n,
    output  logic           hsync,
    output  logic           vsync
);

    // ------------------------------------------------------------------------
    // Registers
    // ------------------------------------------------------------------------

    logic           awake;                      // 102h bit 0
    logic           enable;                     // 3C3h bit 0
    logic   [7:0]   misc;
    logic   [2:0]   seq_index;
    logic   [7:0]   seq     [0:4];
    logic   [5:0]   crtc_index;
    logic   [7:0]   crtc    [0:24];
    logic   [3:0]   gfx_index;
    logic   [7:0]   gfx     [0:8];
    logic   [5:0]   attr_index;                 // bit 5: the picture has the palette
    logic           attr_data;                  // the next write to 3C0h is data
    logic   [5:0]   palette [0:15];
    logic   [7:0]   attr    [0:4];              // 10h to 14h

    wire            on       = awake & enable & setup_n;
    wire            io       = ~aen & on;
    wire            port_3c  = io & (a[9:4] == 6'h3C);
    wire            port_3x  = io & (a[9:4] == (misc[0] ? 6'h3D : 6'h3B));
    wire            port_102 = ~aen & ~setup_n & (a[9:0] == 10'h102);
    wire            port_3c3 = ~aen & setup_n & (a[9:0] == 10'h3C3);
    wire            port_status = port_3x & (a[3:0] == 4'hA);

    assign  dac_cs       = port_3c & (a[3:0] >= 4'h6) & (a[3:0] <= 4'h9);
    assign  clock_select = misc[3:2];

    // A register takes the data as IOW# goes high
    logic           prev_iow_n = 1'b1;
    logic           prev_read_status = 1'b0;
    logic   [7:0]   prev_d;
    wire            write       = iow_n & ~prev_iow_n;
    wire            read_status = port_status & ~ior_n;

    always_ff @(posedge clock) begin
        prev_iow_n       <= iow_n;
        prev_read_status <= read_status;
        prev_d           <= d_in;
    end

    always_ff @(posedge clock) begin
        if (reset) begin
            awake      <= 1'b1;
            enable     <= 1'b1;
            misc       <= 8'h00;
            seq_index  <= '0;
            crtc_index <= '0;
            gfx_index  <= '0;
            attr_index <= '0;
            attr_data  <= 1'b0;
            for (int i = 0; i < 5;  i++) seq[i]     <= 8'h00;
            for (int i = 0; i < 25; i++) crtc[i]    <= 8'h00;
            for (int i = 0; i < 9;  i++) gfx[i]     <= 8'h00;
            for (int i = 0; i < 16; i++) palette[i] <= 6'h00;
            for (int i = 0; i < 5;  i++) attr[i]    <= 8'h00;
        end
        else if (write) begin
            if (port_102) awake  <= prev_d[0];
            if (port_3c3) enable <= prev_d[0];

            if (port_3c)
                case (a[3:0])
                    4'h0: begin
                        attr_data <= ~attr_data;
                        if (~attr_data)
                            attr_index <= prev_d[5:0];
                        else if (~attr_index[4])
                            palette[attr_index[3:0]] <= prev_d[5:0];
                        else
                            case (attr_index[3:0])
                                4'h0:    attr[0] <= prev_d & 8'hEF;
                                4'h1:    attr[1] <= prev_d;
                                4'h2:    attr[2] <= prev_d & 8'h3F;
                                4'h3:    attr[3] <= prev_d & 8'h0F;
                                4'h4:    attr[4] <= prev_d & 8'h0F;
                                default: ;
                            endcase
                    end
                    4'h2: misc      <= prev_d & 8'hEF;
                    4'h4: seq_index <= prev_d[2:0];
                    4'h5:
                        case (seq_index)
                            3'd0:    seq[0] <= prev_d & 8'h03;
                            3'd1:    seq[1] <= prev_d & 8'h3D;
                            3'd2:    seq[2] <= prev_d & 8'h0F;
                            3'd3:    seq[3] <= prev_d & 8'h3F;
                            3'd4:    seq[4] <= prev_d & 8'h0E;
                            default: ;
                        endcase
                    4'hE: gfx_index <= prev_d[3:0];
                    4'hF:
                        case (gfx_index)
                            4'd3:    gfx[3] <= prev_d & 8'h1F;
                            4'd4:    gfx[4] <= prev_d & 8'h03;
                            4'd5:    gfx[5] <= prev_d & 8'h7B;
                            4'd8:    gfx[8] <= prev_d;
                            4'd0, 4'd1, 4'd2, 4'd6, 4'd7:
                                     gfx[gfx_index] <= prev_d & 8'h0F;
                            default: ;
                        endcase
                    default: ;
                endcase

            if (port_3x & a[3:0] == 4'h4)
                crtc_index <= prev_d[5:0];

            // Bit 7 of register 11h protects registers 0 to 7, but not bit 4 of the last one
            if (port_3x & a[3:0] == 4'h5 & crtc_index < 6'd25) begin
                if (~crtc[17][7] | crtc_index > 6'd7)
                    crtc[crtc_index[4:0]] <= prev_d;
                else if (crtc_index == 6'd7)
                    crtc[7][4] <= prev_d[4];
            end
        end
        else if (prev_read_status & ~read_status)
            attr_data <= 1'b0;
    end


    //
    // Status from the picture's side
    //
    logic           status_blank;               // not in the displayed part
    logic           status_retrace;
    logic   [1:0]   status_video;

    (* ASYNC_REG = "TRUE" *) logic [4:0] status_meta;
    (* ASYNC_REG = "TRUE" *) logic [4:0] status;
    logic           prev_retrace;
    logic           interrupt;

    always_ff @(posedge clock) begin
        status_meta  <= {sense, status_video, status_retrace, status_blank};
        status       <= status_meta;
        prev_retrace <= status[1];
        if (reset | ~crtc[17][4])
            interrupt <= 1'b0;
        else if (status[1] & ~prev_retrace)
            interrupt <= 1'b1;
    end

    assign  irq = interrupt & ~crtc[17][5];


    //
    // Reading the ports
    //
    logic   [7:0]   port_d;
    logic           port_oe;

    always_comb begin
        port_d  = 8'h00;
        port_oe = 1'b1;
        if (port_102)
            port_d = {7'h00, awake};
        else if (port_3c3)
            port_d = {7'h00, enable};
        else if (port_status)
            port_d = {2'b00, status[3:2], status[1], 2'b00, status[0]};
        else if (port_3x & a[3:0] == 4'h4)
            port_d = {2'b00, crtc_index};
        else if (port_3x & a[3:0] == 4'h5)
            port_d = (crtc_index < 6'd25) ? crtc[crtc_index[4:0]] : 8'h00;
        else if (port_3c)
            case (a[3:0])
                4'h0:       port_d = {2'b00, attr_index};
                4'h1:       port_d = ~attr_index[4]          ? {2'b00, palette[attr_index[3:0]]} :
                                     (attr_index[3:0] < 4'd5) ? attr[attr_index[2:0]] : 8'h00;
                4'h2:       port_d = {interrupt, 2'b00, status[4], 4'h0};
                4'h4:       port_d = {5'h00, seq_index};
                4'h5:       port_d = (seq_index < 3'd5) ? seq[seq_index] : 8'h00;
                4'hA:       port_d = 8'h00;
                4'hC:       port_d = misc;
                4'hE:       port_d = {4'h0, gfx_index};
                4'hF:       port_d = (gfx_index < 4'd9) ? gfx[gfx_index] : 8'h00;
                default:    port_oe = 1'b0;
            endcase
        else
            port_oe = 1'b0;
    end


    // ------------------------------------------------------------------------
    // The processor and the video memory
    // ------------------------------------------------------------------------

    wire    [1:0]   window   = gfx[6][3:2];
    wire            odd_even = gfx[6][1];
    wire            chain_4  = seq[4][3];
    wire            extended = seq[4][1];

    logic           in_window;

    always_comb
        case (window)
            2'd0:       in_window = 1'b1;                   // A0000, 128 KB
            2'd1:       in_window = ~a[16];                 // A0000, 64 KB
            2'd2:       in_window = a[16] & ~a[15];         // B0000, 32 KB
            default:    in_window = a[16] & a[15];          // B8000, 32 KB
        endcase

    wire            select = on & misc[1] & (a[23:17] == 7'b0000_101) & in_window;

    // The address in the maps. In chain 4 mode the picture takes MA13 and MA12 of its counter
    // for the two low bits (TR figure 3-63), and here the same bits have to go there.
    wire            a15 = a[15] & ~window[1];
    logic   [15:0]  map_a;

    always_comb begin
        if (chain_4)
            map_a = {a15, a[14:2], a15, a[14]};
        else if (odd_even)
            map_a = {a15, a[14:1], (window == 2'd0) ? a[16] : ~misc[5]};
        else
            map_a = {a15, a[14:0]};
        if (~extended)
            map_a[15:14] = 2'b00;
    end

    // As it was one clock ago, for the end of a write
    logic           prev_write;
    logic   [15:0]  prev_map_a;
    logic   [1:0]   prev_a;
    logic   [7:0]   prev_data;

    always_ff @(posedge clock) begin
        prev_write <= select & ~memw_n;
        prev_map_a <= map_a;
        prev_a     <= a[1:0];
        prev_data  <= d_in;
    end

    wire            write_end = prev_write & memw_n;

    // The latches fill with each read
    wire            reading = select & ~memr_n;
    logic   [2:0]   read_age;                   // clocks since the read began
    logic   [31:0]  latches;

    always_ff @(posedge clock) begin
        read_age <= reading ? {read_age[1:0], 1'b1} : 3'b000;
        if (read_age[0] & ~read_age[1])
            latches <= ram_d_in;
    end

    logic   [1:0]   read_map;
    logic   [7:0]   compare;
    logic   [7:0]   memory_d;

    always_comb begin
        read_map = chain_4   ? a[1:0] :
                   gfx[5][4] ? {gfx[4][1], a[0]} : gfx[4][1:0];
        compare = 8'hFF;
        for (int i = 0; i < 4; i++)
            if (gfx[7][i])
                compare &= ~(latches[8*i +: 8] ^ {8{gfx[2][i]}});
        memory_d = gfx[5][3] ? compare : latches[8*read_map +: 8];
    end

    // Writing
    wire    [15:0]  twice   = {prev_data, prev_data} >> gfx[3][2:0];
    wire    [7:0]   rotated = twice[7:0];
    logic   [7:0]   source;
    logic   [7:0]   mixed;
    logic   [7:0]   mask;
    logic   [3:0]   maps;

    always_comb begin
        mask = (gfx[5][1:0] == 2'd3) ? gfx[8] & rotated : gfx[8];
        for (int i = 0; i < 4; i++) begin
            case (gfx[5][1:0])
                2'd0:       source = gfx[1][i] ? {8{gfx[0][i]}} : rotated;
                2'd2:       source = {8{prev_data[i]}};
                default:    source = {8{gfx[0][i]}};
            endcase
            case (gfx[3][4:3])
                2'd0:       mixed = source;
                2'd1:       mixed = source & latches[8*i +: 8];
                2'd2:       mixed = source | latches[8*i +: 8];
                default:    mixed = source ^ latches[8*i +: 8];
            endcase
            ram_d_out[8*i +: 8] = (gfx[5][1:0] == 2'd1) ? latches[8*i +: 8]
                                    : (mixed & mask) | (latches[8*i +: 8] & ~mask);
        end

        maps = chain_4    ? 4'b0001 << prev_a :
               ~seq[4][2] ? (prev_a[0] ? 4'b1010 : 4'b0101) : 4'b1111;
    end

    assign  ram_we = write_end ? maps & seq[2][3:0] : 4'b0000;
    assign  ram_a  = write_end ? prev_map_a : map_a;

    assign  d_out = reading ? memory_d : port_d;
    assign  d_oe  = reading | (port_oe & ~ior_n);


    // ------------------------------------------------------------------------
    // The picture
    // ------------------------------------------------------------------------

    //
    // The registers, copied to dot_clock. They change one byte at a time, so a wrong value
    // lasts one clock at most
    //
    logic   [7:0]   v_misc;
    logic   [7:0]   v_seq       [0:4];
    logic   [7:0]   v_crtc      [0:24];
    logic   [7:0]   v_gfx_5;
    logic   [5:0]   v_palette   [0:15];
    logic   [7:0]   v_attr      [0:4];
    logic           v_palette_on;

    always_ff @(posedge dot_clock) begin
        v_misc       <= misc;
        v_seq        <= seq;
        v_crtc       <= crtc;
        v_gfx_5      <= gfx[5];
        v_palette    <= palette;
        v_attr       <= attr;
        v_palette_on <= attr_index[5];
    end

    wire    [8:0]   h_last       = {1'b0, v_crtc[0]} + 9'd4;
    wire    [5:0]   h_blank_end  = {v_crtc[5][7], v_crtc[3][4:0]};
    wire    [9:0]   v_total      = {v_crtc[7][5], v_crtc[7][0], v_crtc[6]};
    wire    [9:0]   v_sync_start = {v_crtc[7][7], v_crtc[7][2], v_crtc[16]};
    wire    [9:0]   v_show_end   = {v_crtc[7][6], v_crtc[7][1], v_crtc[18]};
    wire    [9:0]   v_blank_start= {v_crtc[9][5], v_crtc[7][3], v_crtc[21]};
    wire    [9:0]   line_compare = {v_crtc[9][6], v_crtc[7][4], v_crtc[24]};
    wire            text         = ~v_attr[0][0];
    wire            eight_dots   = v_seq[1][0];


    //
    // Dots and characters
    //
    logic           half = 1'b0;
    logic   [3:0]   dot = 4'd0;
    logic   [8:0]   h = 9'd0;

    wire            dot_on   = ~v_seq[1][3] | half;
    wire            char_end = dot_on & (dot >= (eight_dots ? 4'd7 : 4'd8));
    wire            line_end = char_end & (h >= h_last);
    wire    [8:0]   next_h   = (h >= h_last) ? 9'd0 : h + 1'b1;

    logic           h_show  = 1'b0;
    logic           h_blank = 1'b0;
    logic           h_sync  = 1'b0;
    logic   [2:0]   h_sync_late = 3'b000;

    always_ff @(posedge dot_clock) begin
        half <= ~half;
        if (dot_on)
            dot <= char_end ? 4'd0 : dot + 1'b1;
        if (char_end) begin
            h <= next_h;

            if (next_h == 9'd0)
                h_show <= 1'b1;
            else if (h == {1'b0, v_crtc[1]})
                h_show <= 1'b0;

            if (next_h == {1'b0, v_crtc[2]})
                h_blank <= 1'b1;
            else if (next_h[5:0] == h_blank_end)
                h_blank <= 1'b0;

            if (next_h == {1'b0, v_crtc[4]})
                h_sync <= 1'b1;
            else if (next_h[4:0] == v_crtc[5][4:0])
                h_sync <= 1'b0;

            h_sync_late <= {h_sync_late[1:0], h_sync};
        end
    end

    wire    [3:0]   h_sync_choice = {h_sync_late, h_sync};


    //
    // Lines
    //
    logic   [9:0]   v = 10'd0;
    logic           v_half = 1'b0;
    logic           v_show = 1'b0;
    logic           v_blank = 1'b0;
    logic           v_sync = 1'b0;
    logic   [4:0]   frames = 5'd0;              // for blinking
    logic   [15:0]  start;

    wire            v_step  = line_end & (~v_crtc[23][2] | v_half);
    wire            v_last  = (v >= v_total + 10'd1) & (v_total != 10'h3FF);
    wire    [9:0]   next_v  = v_last ? 10'd0 : v + 1'b1;

    always_ff @(posedge dot_clock) begin
        if (line_end)
            v_half <= ~v_half;
        if (v_step) begin
            v <= next_v;

            if (next_v == 10'd0)
                v_show <= 1'b1;
            else if (v == v_show_end)
                v_show <= 1'b0;

            if (next_v == v_blank_start)
                v_blank <= 1'b1;
            else if (next_v[7:0] == v_crtc[22])
                v_blank <= 1'b0;

            if (next_v == v_sync_start) begin
                v_sync <= 1'b1;
                frames <= frames + 1'b1;
                start  <= {v_crtc[12], v_crtc[13]};
            end
            else if (next_v[3:0] == v_crtc[17][3:0])
                v_sync <= 1'b0;
        end
    end


    //
    // Memory address and row of the character
    //
    logic   [15:0]  row_start = 16'd0;
    logic   [15:0]  ma = 16'd0;
    logic   [4:0]   row = 5'd0;
    logic           second = 1'b0;              // double scan: the line comes again
    logic           split = 1'b0;               // below the line compare

    wire    [15:0]  next_row_start = row_start + {7'd0, v_crtc[19], 1'b0};
    wire            count_now = v_crtc[20][5] ? (h[1:0] == 2'd3) :
                                v_crtc[23][3] ? h[0] : 1'b1;

    always_ff @(posedge dot_clock) begin
        if (line_end) begin
            ma <= row_start;
            if (v_step & v_last) begin
                row_start <= start + {14'd0, v_crtc[8][6:5]};
                ma        <= start + {14'd0, v_crtc[8][6:5]};
                row       <= v_crtc[8][4:0];
                second    <= 1'b0;
                split     <= 1'b0;
            end
            else if (v_step & v == line_compare) begin
                row_start <= 16'd0;
                ma        <= 16'd0;
                row       <= 5'd0;
                second    <= 1'b0;
                split     <= 1'b1;
            end
            else if (v_crtc[9][7] & ~second)
                second    <= 1'b1;
            else begin
                second    <= 1'b0;
                if (row == v_crtc[9][4:0]) begin
                    row       <= 5'd0;
                    row_start <= next_row_start;
                    ma        <= next_row_start;
                end
                else
                    row <= row + 1'b1;
            end
        end
        else if (char_end & count_now)
            ma <= ma + 1'b1;
    end

    // To the pins (TR figure 3-63)
    logic   [15:0]  fetch_a;

    always_comb begin
        if (v_crtc[20][6])
            fetch_a = {ma[13:0], ma[13:12]};
        else if (~v_crtc[23][6])
            fetch_a = {ma[14:0], v_crtc[23][5] ? ma[15] : ma[13]};
        else
            fetch_a = ma;
        if (~v_crtc[23][0])
            fetch_a[13] = row[0];
        if (~v_crtc[23][1])
            fetch_a[14] = row[1];
    end


    //
    // One character is fetched while the one before it is on its way to the screen. For
    // text, the character and its attribute come first and then a line of its dots, from
    // map 2
    //
    logic   [31:0]  fetched;
    wire    [7:0]   code      = fetched[7:0];
    wire    [7:0]   attribute = fetched[15:8];
    wire    [2:0]   font      = ~v_seq[4][1]  ? 3'd0 :
                                attribute[3]  ? {v_seq[3][3:2], v_seq[3][5]}
                                              : {v_seq[3][1:0], v_seq[3][4]};
    wire            font_time = text & (dot >= 4'd3);

    assign  display_a = font_time ? {font, code, row} : fetch_a;

    always_ff @(posedge dot_clock)
        if (dot_on & dot == 4'd2)
            fetched <= display_d;

    wire            cursor_blink = frames[3];
    wire            text_blink   = frames[4];
    wire            cursor_here  = (ma == {v_crtc[14], v_crtc[15]} + {14'd0, v_crtc[11][6:5]}) &
                                   ~v_crtc[10][5] & ~cursor_blink &
                                   (row >= v_crtc[10][4:0]) & (row <= v_crtc[11][4:0]);
    wire            underline    = (attribute[6:4] == 3'd0) & (attribute[2:0] == 3'd1) &
                                   (row == v_crtc[20][4:0]);

    logic   [31:0]  maps_now;                   // graphics
    logic   [8:0]   dots_now;                   // text, the first dot at the left
    logic   [3:0]   ink;
    logic   [3:0]   paper;
    logic   [3:0]   flags_now;                  // show, not blank, horizontal and vertical sync
    logic   [8:0]   glyph;

    always_comb begin
        glyph = {display_d[23:16], display_d[16] & v_attr[0][2] & (code[7:5] == 3'b110)};
        if (underline)
            glyph = {8'hFF, v_attr[0][2] & (code[7:5] == 3'b110)};
        if (v_attr[0][3] & attribute[7] & text_blink)
            glyph = 9'h000;
        if (cursor_here)
            glyph = 9'h1FF;
    end

    always_ff @(posedge dot_clock)
        if (char_end) begin
            maps_now  <= fetched;
            dots_now  <= glyph;
            ink       <= attribute[3:0];
            paper     <= {attribute[7] & ~v_attr[0][3], attribute[6:4]};
            flags_now <= {h_show & v_show,
                          ~(h_blank | v_blank | v_seq[1][5] | v_seq[0][1:0] != 2'b11),
                          h_sync_choice[v_crtc[5][6:5]], v_sync};
        end


    //
    // The color of each dot, before the palette
    //
    wire    [2:0]   bit_now = ~dot[2:0];
    logic   [7:0]   color;                      // eight bits in 256-color mode, else four

    always_comb begin
        color = 8'h00;
        if (text)
            color[3:0] = dots_now[4'd8 - dot] ? ink : paper;
        else if (v_gfx_5[6]) begin              // two dots for each byte
            color = maps_now[8*dot[2:1] +: 8];
            if (~v_attr[0][6])
                color = {4'h0, dot[0] ? color[3:0] : color[7:4]};
        end
        else if (v_gfx_5[5]) begin              // two bits together, as in the CGA
            color[0] = maps_now[{1'b0, dot[2], ~dot[1:0], 1'b0}];
            color[1] = maps_now[{1'b0, dot[2], ~dot[1:0], 1'b1}];
            color[2] = maps_now[{1'b1, dot[2], ~dot[1:0], 1'b0}];
            color[3] = maps_now[{1'b1, dot[2], ~dot[1:0], 1'b1}];
        end
        else
            for (int i = 0; i < 4; i++)
                color[i] = maps_now[8*i + bit_now];
    end


    //
    // Panning: everything is nine dots late, and the colors less than that by as much as
    // the picture shifts to the left
    //
    logic   [7:0]   colors  [0:8];
    logic   [3:0]   flags   [0:8];
    logic   [3:0]   shift;

    always_comb
        if (split & v_attr[0][5])
            shift = 4'd0;
        else if (text & ~eight_dots)
            shift = v_attr[3][3] ? 4'd0 : {1'b0, v_attr[3][2:0]} + 4'd1;
        else
            shift = {1'b0, v_attr[3][2:0]};

    always_ff @(posedge dot_clock)
        if (dot_on) begin
            colors[0] <= color;
            flags[0]  <= flags_now;
            for (int i = 1; i < 9; i++) begin
                colors[i] <= colors[i-1];
                flags[i]  <= flags[i-1];
            end
        end

    wire    [7:0]   panned = colors[4'd8 - shift];


    //
    // The picture is later than the syncs, by two characters or by three for text
    //
    logic   [9:0]   late    [0:26];
    logic   [4:0]   late_by;

    always_ff @(posedge dot_clock) begin
        late_by <= ~text ? 5'd16 : eight_dots ? 5'd24 : 5'd27;
        if (dot_on) begin
            late[0] <= {flags[8][3:2], panned};
            for (int i = 1; i < 27; i++)
                late[i] <= late[i-1];
        end
    end

    wire            late_show;
    wire            late_blank_n;
    wire    [7:0]   late_color;

    assign  {late_show, late_blank_n, late_color} = late[late_by - 5'd1];


    //
    // Palette. Its low four bits are the color itself in 256-color mode, twice
    //
    logic   [3:0]   low;
    logic   [3:0]   high;
    logic   [7:0]   looked_up;

    always_comb begin
        low  = late_color[3:0] ^ {~text & v_attr[0][3] & text_blink, 3'b000};
        low  = low         & v_attr[2][3:0];
        high = late_color[7:4] & v_attr[2][3:0];
        if (v_attr[0][6])
            looked_up = {v_palette[high][3:0], v_palette[late_color[3:0] & v_attr[2][3:0]][3:0]};
        else
            looked_up = {v_attr[4][3:2], v_attr[0][7] ? v_attr[4][1:0] : v_palette[low][5:4],
                         v_palette[low][3:0]};
    end

    always_ff @(posedge dot_clock) begin
        p       <= (late_show & v_palette_on) ? looked_up : v_attr[1];
        blank_n <= late_blank_n;
        hsync   <= (flags[8][1] & v_crtc[23][7]) ^ v_misc[6];
        vsync   <= (flags[8][0] & v_crtc[23][7]) ^ v_misc[7];
    end

    always_ff @(posedge dot_clock) begin
        // With the picture, as the BIOS reads the monitor sense right after this goes low
        status_blank   <= ~late_show;
        status_retrace <= v_sync;
        case (v_attr[2][5:4])
            2'd0:       status_video <= {p[2], p[0]};
            2'd1:       status_video <= {p[5], p[4]};
            2'd2:       status_video <= {p[3], p[1]};
            default:    status_video <= {p[7], p[6]};
        endcase
    end

endmodule

`default_nettype wire
