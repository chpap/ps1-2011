//
// sb6: the VGA with its memory and DAC.
//
//   ./run_tests.sh video
//
// The bench stands in for the processor and the monitor. It sets modes with the register
// values of the BIOS, fills the memory, catches one picture and compares each dot with what
// it works out by itself. +ppm writes the pictures to files.
//

`timescale 1ns/1ps

module video_tb;

    logic           clock = 1'b0;
    logic           clock_25 = 1'b0, clock_28 = 1'b0;
    always #25     clock    = ~clock;
    always #20     clock_25 = ~clock_25;
    always #17.625 clock_28 = ~clock_28;

    logic           reset = 1'b1;
    logic   [23:0]  sa = 24'h0;
    logic   [7:0]   sd = 8'hFF;
    logic           aen = 1'b0, memr_n = 1'b1, memw_n = 1'b1, ior_n = 1'b1, iow_n = 1'b1;
    logic           setup_n = 1'b1;
    wire    [7:0]   sd_out;
    wire            sd_oe, irq, hsync, vsync;
    wire    [1:0]   clock_select;
    wire    [5:0]   red, green, blue;
    wire            dot_clock = (clock_select == 2'd1) ? clock_28 : clock_25;

    sb6 dut (.sd_in(sd), .*);

    int             errors = 0;

    task check(input string what, input int got, input int want);
        if (got !== want) begin
            errors++;
            if (errors < 40) $display("FAIL: %s: %0h, expected %0h", what, got, want);
        end
    endtask


    //
    // Bus cycles, in one process so that Verilator does not copy them everywhere
    //
    int     bus_a, bus_d;
    bit     bus_write, bus_io;
    event   bus_go, bus_done;

    always @(bus_go) begin
        @(posedge clock) sa <= 24'(bus_a);
        if (bus_write) sd <= 8'(bus_d);
        @(posedge clock);
        if (bus_io) begin if (bus_write) iow_n  <= 1'b0; else ior_n  <= 1'b0; end
        else        begin if (bus_write) memw_n <= 1'b0; else memr_n <= 1'b0; end
        repeat (5) @(posedge clock);
        if (!bus_write) bus_d = sd_oe ? int'(sd_out) : -1;
        {iow_n, ior_n, memw_n, memr_n} <= 4'hF;
        @(posedge clock) sa <= 24'h0; sd <= 8'hFF;
        @(posedge clock);
        -> bus_done;
    end

    task cycle(input bit write, input bit is_io, input int a, input int d);
        bus_write = write; bus_io = is_io; bus_a = a; bus_d = d;
        -> bus_go;
        @(bus_done);
    endtask

    task out(input int port, input int d);          cycle(1, 1, port, d); endtask
    task in(input int port, output int d);          cycle(0, 1, port, 0); d = bus_d; endtask
    task poke(input int a, input int d);            cycle(1, 0, a, d); endtask
    task peek(input int a, output int d);           cycle(0, 0, a, 0); d = bus_d; endtask
    task pair(input int port, input int i, input int d); out(port, i); out(port + 1, d); endtask

    int     got;
    task expect_in(input int port, input int want, input string what);
        in(port, got); check(what, got, want);
    endtask
    task expect_mem(input int a, input int want, input string what);
        peek(a, got); check(what, got, want);
    endtask


    //
    // Modes: misc, 4 of the sequencer, 25 of the CRT controller, 9 of the graphics and 21 of
    // the attribute controller
    //
    localparam bit [0:59][7:0] MODE_3 = {
        8'h67, 8'h00, 8'h03, 8'h00, 8'h02,
        8'h5F, 8'h4F, 8'h50, 8'h82, 8'h55, 8'h81, 8'hBF, 8'h1F, 8'h00, 8'h4F, 8'h0D, 8'h0E,
        8'h00, 8'h00, 8'h00, 8'h00, 8'h9C, 8'h8E, 8'h8F, 8'h28, 8'h1F, 8'h96, 8'hB9, 8'hA3, 8'hFF,
        8'h00, 8'h00, 8'h00, 8'h00, 8'h00, 8'h10, 8'h0E, 8'h00, 8'hFF,
        8'h00, 8'h01, 8'h02, 8'h03, 8'h04, 8'h05, 8'h14, 8'h07, 8'h38, 8'h39, 8'h3A, 8'h3B,
        8'h3C, 8'h3D, 8'h3E, 8'h3F, 8'h0C, 8'h00, 8'h0F, 8'h08, 8'h00};
    localparam bit [0:59][7:0] MODE_1 = {
        8'h67, 8'h08, 8'h03, 8'h00, 8'h02,
        8'h2D, 8'h27, 8'h28, 8'h90, 8'h2B, 8'hA0, 8'hBF, 8'h1F, 8'h00, 8'h4F, 8'h0D, 8'h0E,
        8'h00, 8'h00, 8'h00, 8'h00, 8'h9C, 8'h8E, 8'h8F, 8'h14, 8'h1F, 8'h96, 8'hB9, 8'hA3, 8'hFF,
        8'h00, 8'h00, 8'h00, 8'h00, 8'h00, 8'h10, 8'h0E, 8'h00, 8'hFF,
        8'h00, 8'h01, 8'h02, 8'h03, 8'h04, 8'h05, 8'h14, 8'h07, 8'h38, 8'h39, 8'h3A, 8'h3B,
        8'h3C, 8'h3D, 8'h3E, 8'h3F, 8'h0C, 8'h00, 8'h0F, 8'h08, 8'h00};
    localparam bit [0:59][7:0] MODE_4 = {
        8'h63, 8'h09, 8'h03, 8'h00, 8'h02,
        8'h2D, 8'h27, 8'h28, 8'h90, 8'h2B, 8'h80, 8'hBF, 8'h1F, 8'h00, 8'hC1, 8'h00, 8'h00,
        8'h00, 8'h00, 8'h00, 8'h00, 8'h9C, 8'h8E, 8'h8F, 8'h14, 8'h00, 8'h96, 8'hB9, 8'hA2, 8'hFF,
        8'h00, 8'h00, 8'h00, 8'h00, 8'h00, 8'h30, 8'h0F, 8'h00, 8'hFF,
        8'h00, 8'h13, 8'h15, 8'h17, 8'h02, 8'h04, 8'h06, 8'h07, 8'h10, 8'h11, 8'h12, 8'h13,
        8'h14, 8'h15, 8'h16, 8'h17, 8'h01, 8'h00, 8'h03, 8'h00, 8'h00};
    localparam bit [0:59][7:0] MODE_12 = {
        8'hE3, 8'h01, 8'h0F, 8'h00, 8'h06,
        8'h5F, 8'h4F, 8'h50, 8'h82, 8'h54, 8'h80, 8'h0B, 8'h3E, 8'h00, 8'h40, 8'h00, 8'h00,
        8'h00, 8'h00, 8'h00, 8'h00, 8'hEA, 8'h8C, 8'hDF, 8'h28, 8'h00, 8'hE7, 8'h04, 8'hE3, 8'hFF,
        8'h00, 8'h00, 8'h00, 8'h00, 8'h00, 8'h00, 8'h05, 8'h0F, 8'hFF,
        8'h00, 8'h01, 8'h02, 8'h03, 8'h04, 8'h05, 8'h14, 8'h07, 8'h38, 8'h39, 8'h3A, 8'h3B,
        8'h3C, 8'h3D, 8'h3E, 8'h3F, 8'h01, 8'h00, 8'h0F, 8'h00, 8'h00};
    localparam bit [0:59][7:0] MODE_13 = {
        8'h63, 8'h01, 8'h0F, 8'h00, 8'h0E,
        8'h5F, 8'h4F, 8'h50, 8'h82, 8'h54, 8'h80, 8'hBF, 8'h1F, 8'h00, 8'h41, 8'h00, 8'h00,
        8'h00, 8'h00, 8'h00, 8'h00, 8'h9C, 8'h8E, 8'h8F, 8'h28, 8'h40, 8'h96, 8'hB9, 8'hA3, 8'hFF,
        8'h00, 8'h00, 8'h00, 8'h00, 8'h00, 8'h40, 8'h05, 8'h0F, 8'hFF,
        8'h00, 8'h01, 8'h02, 8'h03, 8'h04, 8'h05, 8'h06, 8'h07, 8'h08, 8'h09, 8'h0A, 8'h0B,
        8'h0C, 8'h0D, 8'h0E, 8'h0F, 8'h41, 8'h00, 8'h0F, 8'h00, 8'h00};

    bit [0:59][7:0] mode;
    event           mode_go, mode_done;

    always @(mode_go) begin
        pair('h3C4, 0, 1);
        for (int i = 0; i < 4; i++) pair('h3C4, i + 1, mode[1 + i]);
        out('h3C2, mode[0]);
        pair('h3C4, 0, 3);
        pair('h3D4, 'h11, 0);
        for (int i = 0; i < 25; i++) pair('h3D4, i, mode[5 + i]);
        for (int i = 0; i < 9; i++) pair('h3CE, i, mode[30 + i]);
        in('h3DA, got);
        for (int i = 0; i < 21; i++) begin out('h3C0, i); out('h3C0, mode[39 + i]); end
        out('h3C0, 'h20);
        -> mode_done;
    end

    task set_mode(input bit [0:59][7:0] values);
        mode = values; -> mode_go; @(mode_done);
    endtask


    //
    // The monitor finds the picture by the syncs, as a real one does
    //
    logic   [17:0]  picture [0:479][0:719];
    // left and top: from the start of the sync. left is the sync with the back porch of the
    // usual timing, 96 + 48 dots for 640x480 and 108 + 54 for 720x400
    int             width, height, left, top;
    bit             h_level, v_level;           // of the syncs, while on
    logic           prev_hsync = 1'b0, prev_vsync = 1'b0;
    int             x = 0, y = 0;
    int             line_dots, frame_lines;

    always @(posedge dot_clock) begin
        prev_hsync <= hsync;
        prev_vsync <= vsync;
        if (vsync == v_level && prev_vsync != v_level) begin frame_lines = y; y = 0; end
        if (hsync == h_level && prev_hsync != h_level) begin line_dots = x + 1; x = 0; y++; end
        else x++;
        if (y >= top && y < top + height && x >= left && x < left + width)
            picture[y - top][x - left] = {red, green, blue};
    end

    task catch_picture(input int dots_total, input int lines_total, input string name);
        int file;
        repeat (3) @(posedge vsync);
        @(negedge vsync);
        check({name, ": dots in a line"}, line_dots, dots_total);
        check({name, ": lines in a frame"}, frame_lines, lines_total);
        if ($test$plusargs("ppm")) begin
            file = $fopen({name, ".ppm"}, "w");
            $fdisplay(file, "P3 %0d %0d 63", width, height);
            for (int i = 0; i < height; i++)
                for (int j = 0; j < width; j++)
                    $fdisplay(file, "%0d %0d %0d", picture[i][j][17:12], picture[i][j][11:6], picture[i][j][5:0]);
            $fclose(file);
        end
    endtask

    // Color n of the DAC, as the bench loads it
    function automatic logic [17:0] dac(input int n);
        return 18'((n * 'h1357) ^ (n << 9));
    endfunction

    function automatic logic [7:0] pal(input int n);
        return mode[39 + n];
    endfunction

    // The font: rows of 8 dots
    function automatic logic [7:0] font(input int code, input int row);
        return (row < 14) ? 8'((code * 73) ^ (row * 29) ^ (code >> 3)) : 8'h00;
    endfunction

    function automatic logic [7:0] data(input int a);
        return 8'((a * 167) ^ (a >> 8) * 59);
    endfunction

    int     wrong;
    string  shown;
    task dot_is(input int i, input int j, input logic [17:0] want);
        if (picture[i][j] !== want) begin
            wrong++;
            if (wrong < 4) $display("  %s: line %0d dot %0d: %05h, expected %05h", shown, i, j, picture[i][j], want);
        end
    endtask


    logic   [7:0]   code, attribute, bits;
    logic   [17:0]  want;
    int             a, address;

    // zoom is 2 for 40 columns. pan moves the picture to the left
    task check_text(input int columns, input int zoom, input int pan, input int cursor);
        bit on_cursor;
        wrong = 0;
        for (int i = 0; i < 400; i++) for (int j = 0; j < columns * 9 * zoom - pan; j++) begin
            int d, dot;
            d         = j / zoom + pan;
            dot       = d % 9;
            a         = (i / 16) * columns + d / 9;
            code      = data(2*a);
            attribute = data(2*a + 1) & 8'h7F;
            bits      = font(code, i % 16);
            on_cursor = (a == cursor && (i % 16) inside {13, 14});
            if (on_cursor || (dot < 8 ? bits[7 - dot] : (bits[0] && code[7:5] == 3'b110)))
                want = dac(pal(attribute[3:0]));
            else
                want = dac(pal(attribute[6:4]));
            dot_is(i, j, want);
        end
        check({shown, ": wrong dots"}, wrong, 0);
    endtask

    initial begin
        repeat (5) @(posedge clock);
        reset <= 1'b0;
        h_level = 1'b0; v_level = 1'b1;

        //
        // Enable, and the sleep bit of the setup
        //
        // The BIOS sets modes before it writes 3C3h for the first time
        expect_in('h3C3, 1, "enabled after a reset");
        expect_in('h3CC, 0, "miscellaneous output after a reset");
        out('h3C2, 'h67);
        expect_in('h3CC, 'h67, "a mode set before the first write to 3C3h");
        out('h3C3, 0);
        expect_in('h3CC, -1, "no answer while disabled");
        out('h3C3, 1);
        expect_in('h3CC, 'h67, "disabling keeps the registers");
        expect_in('h102, -1, "102h without setup");
        setup_n = 1'b0;
        expect_in('h102, 1, "awake");
        expect_in('h3CC, -1, "no other ports during setup");
        out('h102, 0);
        setup_n = 1'b1;
        expect_in('h3CC, -1, "asleep");
        expect_in('h3C3, 1, "3C3h while asleep");
        setup_n = 1'b0; out('h102, 1); setup_n = 1'b1;

        //
        // Registers
        //
        out('h3C2, 'h63);
        expect_in('h3CC, 'h63, "miscellaneous output");
        expect_in('h3B4, -1, "monochrome address off");
        pair('h3D4, 'h11, 0);
        for (int i = 0; i < 25; i++) pair('h3D4, i, 'h11 + i);
        for (int i = 0; i < 25; i++) begin
            out('h3D4, i);
            expect_in('h3D5, 'h11 + i, "CRT controller register");
        end
        pair('h3D4, 'h11, 'h80);
        pair('h3D4, 0, 'hAA);
        expect_in('h3D5, 'h11, "protected register");
        pair('h3D4, 7, 'hFF);
        expect_in('h3D5, 'h18, "bit 4 of a protected register 7");
        pair('h3D4, 7, 'h00);
        expect_in('h3D5, 'h08, "bit 4 of a protected register 7 off");
        in('h3DA, got);
        out('h3C0, 'h03); out('h3C0, 'h2A);
        expect_in('h3C1, 'h2A, "palette register");
        out('h3C0, 'h12); in('h3DA, got); out('h3C0, 'h13);
        expect_in('h3C0, 'h13, "attribute index after 3DAh");
        out('h3C2, 'h62);
        expect_in('h3D4, -1, "color address off");
        in('h3B4, got); check("monochrome address on", got >= 0, 1);

        //
        // DAC
        //
        out('h3C6, 'hFF);
        out('h3C8, 0);
        for (int i = 0; i < 256; i++) begin
            want = dac(i);
            out('h3C9, want[17:12]); out('h3C9, want[11:6]); out('h3C9, want[5:0]);
        end
        expect_in('h3C7, 0, "DAC state after a write");
        out('h3C7, 5);
        expect_in('h3C7, 3, "DAC state for reading");
        expect_in('h3C8, 6, "DAC address is one ahead");
        for (int i = 5; i < 8; i++) begin
            want = dac(i);
            expect_in('h3C9, want[17:12], "red");
            expect_in('h3C9, want[11:6], "green");
            expect_in('h3C9, want[5:0], "blue");
        end

        //
        // Graphics controller, with four separate maps
        //
        set_mode(MODE_12);
        pair('h3C4, 2, 'h0F);
        poke('hA0000, 'h5A);
        for (int i = 0; i < 4; i++) begin
            pair('h3C4, 2, 1 << i);
            poke('hA0010, 'h11 << i);
        end
        pair('h3C4, 2, 'h0F);
        for (int i = 0; i < 4; i++) begin
            pair('h3CE, 4, i);
            expect_mem('hA0000, 'h5A, "all maps written");
            expect_mem('hA0010, 'h11 << i, "map mask and read map");
        end
        pair('h3CE, 5, 1);                              // write mode 1: the latches
        poke('hA0020, 0);
        pair('h3CE, 4, 2);
        expect_mem('hA0020, 'h44, "write mode 1");
        pair('h3CE, 5, 0);
        peek('hA0010, got);
        pair('h3CE, 8, 'h0F);                           // bit mask, set/reset, rotate and XOR
        pair('h3CE, 0, 'h04); pair('h3CE, 1, 'h04);
        pair('h3CE, 3, 'h1C);
        poke('hA0010, 'hF3);                            // rotated by 4: 3F
        expect_mem('hA0010, 'h4B, "set/reset, XOR and bit mask");
        pair('h3CE, 4, 1);
        expect_mem('hA0010, 'h2D, "rotate, XOR and bit mask");
        pair('h3CE, 0, 0); pair('h3CE, 1, 0); pair('h3CE, 3, 0); pair('h3CE, 8, 'hFF);
        pair('h3CE, 5, 2);                              // write mode 2
        poke('hA0030, 'h06);
        pair('h3CE, 4, 3); expect_mem('hA0030, 'h00, "write mode 2, map 3");
        pair('h3CE, 4, 2); expect_mem('hA0030, 'hFF, "write mode 2, map 2");
        pair('h3CE, 5, 3);                              // write mode 3
        pair('h3CE, 0, 9);
        poke('hA0030, 'hF0);
        pair('h3CE, 4, 3); expect_mem('hA0030, 'hF0, "write mode 3, map 3");
        pair('h3CE, 4, 1); expect_mem('hA0030, 'h0F, "write mode 3, map 1");
        pair('h3CE, 5, 8);                              // read type 1
        pair('h3CE, 2, 9); pair('h3CE, 7, 'h0F);
        expect_mem('hA0030, 'hF0, "color compare");
        pair('h3CE, 7, 'h00);
        expect_mem('hA0030, 'hFF, "color compare without maps");
        expect_mem('hB8000, -1, "outside of the window");
        poke('hAFFFF, 'h77);
        pair('h3CE, 5, 0); pair('h3CE, 0, 0);
        poke('hAFFFF, 'h77);
        expect_mem('hAFFFF, 'h77, "the last byte");

        //
        // 640 x 480 in 16 colors
        //
        for (int m = 0; m < 4; m++) begin
            pair('h3C4, 2, 1 << m);
            for (int i = 0; i < 38400; i++) poke('hA0000 + i, data(i * 4 + m));
        end
        shown = "mode_12"; width = 640; height = 480; left = 144; top = 525 - 490; v_level = 1'b0;
        catch_picture(800, 525, shown);
        wrong = 0;
        for (int i = 0; i < 480; i++) for (int j = 0; j < 640; j++) begin
            a = 0;
            for (int m = 0; m < 4; m++) begin
                bits = data((i * 80 + j / 8) * 4 + m);
                a |= int'(bits[7 - j % 8]) << m;
            end
            dot_is(i, j, dac(pal(a)));
        end
        check("mode 12h: wrong dots", wrong, 0);

        // Panned by 3 dots, from another start, and with a split at line 200
        in('h3DA, got);
        out('h3C0, 'h33); out('h3C0, 3);
        in('h3DA, got);
        out('h3C0, 'h30); out('h3C0, 'h21);
        pair('h3D4, 'h0C, 'h01); pair('h3D4, 'h0D, 'h40);
        pair('h3D4, 'h18, 199); pair('h3D4, 7, 'h2E); pair('h3D4, 'h11, 'h0C);
        pair('h3D4, 7, 'h2E); pair('h3D4, 9, 'h00);
        catch_picture(800, 525, "split");
        wrong = 0; shown = "split";
        for (int i = 0; i < 480; i++) for (int j = 0; j < 637; j++) begin
            address = (i < 200) ? 'h140 + i * 80 + (j + 3) / 8 : (i - 200) * 80 + j / 8;
            a = 0;
            for (int m = 0; m < 4; m++) begin
                bits = data(address * 4 + m);
                a |= int'(bits[7 - (i < 200 ? (j + 3) % 8 : j % 8)]) << m;
            end
            dot_is(i, j, dac(pal(a)));
        end
        check("split screen: wrong dots", wrong, 0);

        //
        // 320 x 200 in 256 colors
        //
        set_mode(MODE_13);
        for (int i = 0; i < 65536; i++) poke('hA0000 + i, data(i));
        expect_mem('hA1235, data('h1235), "chain 4");
        expect_mem('hAABCD, data('hABCD), "chain 4, further up");
        shown = "mode_13"; width = 640; height = 400; left = 144; top = 449 - 412; v_level = 1'b1;
        catch_picture(800, 449, shown);
        wrong = 0;
        for (int i = 0; i < 400; i++) for (int j = 0; j < 640; j++)
            dot_is(i, j, dac(data((i / 2) * 320 + j / 2)));
        check("mode 13h: wrong dots", wrong, 0);

        //
        // 320 x 200 in 4 colors, in two banks
        //
        set_mode(MODE_4);
        for (int i = 0; i < 16384; i++) poke('hB8000 + i, data(i));
        expect_mem('hB9235, data('h1235), "odd and even");
        shown = "mode_4"; left = (50 - 43 + 2) * 16;
        catch_picture(800, 449, shown);
        wrong = 0;
        for (int i = 0; i < 400; i++) for (int j = 0; j < 640; j++) begin
            address = ((i / 2) % 2) * 'h2000 + (i / 4) * 80 + j / 8;
            bits = data(address);
            dot_is(i, j, dac(pal(2'(bits >> (6 - 2 * ((j / 2) % 4))))));
        end
        check("mode 4: wrong dots", wrong, 0);

        //
        // Text, 80 x 25, with the font in map 2
        //
        set_mode(MODE_3);
        pair('h3C4, 2, 4); pair('h3C4, 4, 7); pair('h3CE, 5, 0); pair('h3CE, 6, 4);
        for (int i = 0; i < 256; i++)
            for (int j = 0; j < 16; j++) poke('hA0000 + i * 32 + j, font(i, j));
        set_mode(MODE_3);
        for (int i = 0; i < 4096; i++)
            poke('hB8000 + i, (i & 1) != 0 ? data(i) & 8'h7F : data(i));
        expect_mem('hB8101, data('h101) & 'h7F, "text attribute");
        pair('h3D4, 'h0E, 0); pair('h3D4, 'h0F, 85);
        wait (dut.u_vga.frames[3] == 1'b1); wait (dut.u_vga.frames[3] == 1'b0);
        shown = "mode_3"; width = 720; left = 162;
        catch_picture(900, 449, shown);
        check_text(80, 1, 0, 85);

        // Shifted by 4 dots, without the cursor
        in('h3DA, got); out('h3C0, 'h33); out('h3C0, 3);
        pair('h3D4, 'h0A, 'h20);
        shown = "text_shifted"; width = 716;
        catch_picture(900, 449, shown);
        check_text(80, 1, 4, -1);

        // 40 columns, where the sync is one character late
        set_mode(MODE_1);
        pair('h3D4, 'h0A, 'h20);
        shown = "mode_1"; width = 720; left = (50 - 44 + 3) * 18;
        catch_picture(900, 449, shown);
        check_text(40, 2, 0, -1);

        //
        // Status, the interrupt and the monitor sense
        //
        out('h3C6, 0);
        out('h3C8, 0); out('h3C9, 'h14); out('h3C9, 'h14); out('h3C9, 'h14);
        @(posedge vsync); @(negedge vsync); #2_000_000;
        for (got = 1; got & 1; ) in('h3DA, got);
        expect_in('h3C2, 'h10, "sense, dark");
        out('h3C8, 0); out('h3C9, 'h14); out('h3C9, 'h2D); out('h3C9, 'h14);
        #100_000;
        for (got = 0; !(got & 1); ) in('h3DA, got);
        for (got = 1; got & 1; ) in('h3DA, got);
        expect_in('h3C2, 'h00, "sense, bright green");
        check("no interrupt", irq, 0);
        pair('h3D4, 'h11, 'h0E); pair('h3D4, 'h11, 'h1E);
        @(posedge vsync); repeat (10) @(posedge clock);
        check("interrupt", irq, 1);
        in('h3C2, got); check("interrupt pending", got & 'h80, 'h80);
        in('h3DA, got); check("vertical retrace", got & 'h09, 'h09);
        pair('h3D4, 'h11, 'h0E); @(posedge clock);
        check("interrupt cleared", irq, 0);

        if (errors == 0) $display("RESULT: PASS");
        else             $display("RESULT: FAIL (%0d errors)", errors);
        $finish;
    end

    initial begin
        #2_000_000_000;
        $display("RESULT: FAIL, timeout");
        $finish;
    end

endmodule
