//
// Diskette controller (sb7) with the two drives on an SD card: the ports, the commands,
// DMA, and what ends up on the card.
//
//   ./run_tests.sh diskette
//
// The bench stands in for the BIOS, the DMA controller and the SD card. The delays of the card
// and of the heads are shortened. It comes from diskette_adapter_tb.sv of the PCXT
// repository.
//

`timescale 1ns/1ps

module diskette_tb;

    logic           clock = 1'b0;
    logic           sd_reset = 1'b1;
    logic           reset = 1'b1;
    always #25 clock = ~clock;

    // The system bus
    logic   [9:0]   a = 10'h3E0;
    logic   [7:0]   d = 8'hFF;
    wire    [7:0]   d_out;
    wire            d_oe;
    logic           aen = 1'b0, ior_n = 1'b1, iow_n = 1'b1;
    logic           t_c = 1'b0, dack2_n = 1'b1;
    wire            drq2, irq6;

    wire    [1:0]   drive_select_n;
    wire            step_n, direction_n, head_1_select_n, write_protect_n, track_0_n;
    wire            diskette_change_n;
    wire    [6:0]   track;
    wire    [7:0]   sectors, sector, buffer_wdata, buffer_rdata;
    wire    [8:0]   buffer_address;
    wire            start, write_sector, busy, done, error, buffer_write, ready;
    wire            sd_power_n, sd_sck, sd_cs_n, sd_mosi, sd_miso;

    sb7 #(.BYTE_CLOCKS(20), .STEP_CLOCKS(200)) dut (
        .sa                 (a),
        .sd_in              (d_oe ? d_out : d),
        .sd_out             (d_out),
        .sd_oe              (d_oe),
        .irq                (irq6),
        .drq                (drq2),
        .dack_n             (dack2_n),
        .tc                 (t_c),
        .drive_2_installed_n(1'b0),
        .*
    );

    sd_diskette #(.CLOCKS_PER_MS(100)) drives (
        .reset              (sd_reset),
        .select_head_1_n    (head_1_select_n),
        .*
    );

    sd_card media (.*);

    localparam  A_START = 2048, B_START = 6144;      // as in sd_card.sv

    int errors = 0;

    task check(input string what, input int got, input int expected);
        if (got !== expected) begin
            $display("FAIL: %s: %0h, expected %0h", what, got, expected);
            errors++;
        end
    endtask

    function automatic byte unsigned pattern(input int address);
        return media.pattern(address);
    endfunction

    function int block_a(input int c, input int h, input int r);
        return A_START + (c * 2 + h) * 18 + r - 1;
    endfunction


    //
    // Bus cycles, as the processor and the DMA controller make them
    //
    // One process does the cycles, and another one the commands with nine bytes. Verilator
    // copies a task into every place that calls it, and compiling that would take minutes.
    int     bus_port, bus_data;
    bit     bus_write;
    event   bus_go, bus_done;

    always @(bus_go) begin
        @(posedge clock) a <= 10'(bus_port);
        if (bus_write) d <= 8'(bus_data);
        repeat (2) @(posedge clock);
        if (bus_write) iow_n <= 1'b0;
        else           ior_n <= 1'b0;
        repeat (6) @(posedge clock);
        if (!bus_write) bus_data = d_oe ? int'(d_out) : -1;
        iow_n <= 1'b1; ior_n <= 1'b1;
        @(posedge clock) a <= 10'h3E0; d <= 8'hFF;
        repeat (5) @(posedge clock);
        -> bus_done;
    end

    task out(input int port, input int value);
        bus_port = port; bus_data = value; bus_write = 1;
        -> bus_go;
        @(bus_done);
    endtask

    task in(input int port, output int value);
        bus_port = port; bus_write = 0;
        -> bus_go;
        @(bus_done);
        value = bus_data;
    endtask

    localparam  TO_MEMORY = 1, FROM_MEMORY = 2, VERIFY = 0;

    logic   [7:0]   memory [0:18431];
    int             dma_mode = TO_MEMORY, dma_count = 0, dma_moved = 0;

    always @(posedge clock) if (drq2 && dma_count != 0) begin
        repeat (4) @(posedge clock);
        aen <= 1'b1; a <= 10'(dma_moved); dack2_n <= 1'b0;
        repeat (10) @(posedge clock);
        if (dma_mode == TO_MEMORY)   ior_n <= 1'b0;
        if (dma_mode == FROM_MEMORY) begin iow_n <= 1'b0; d <= memory[dma_moved]; end
        repeat (10) @(posedge clock);
        t_c <= (dma_count == 1);
        repeat (5) @(posedge clock);
        if (dma_mode == TO_MEMORY) memory[dma_moved] = d_oe ? d_out : 8'hxx;
        ior_n <= 1'b1; iow_n <= 1'b1; t_c <= 1'b0;
        dma_moved++; dma_count--;
        repeat (5) @(posedge clock);
        dack2_n <= 1'b1; aen <= 1'b0; a <= 10'h3E0; d <= 8'hFF;
        repeat (5) @(posedge clock);
    end


    //
    // The controller, as the BIOS uses it
    //
    int     result [0:9];
    int     results;

    int     send_data, send_msr;
    event   send_go, send_done, results_go, results_done;

    always @(send_go) begin
        for (int i = 0; i < 1000; i++) begin
            in('h3F4, send_msr);
            if ((send_msr & 'hC0) == 'h80) break;
        end
        check("ready for a command byte", send_msr & 'hC0, 'h80);
        out('h3F5, send_data);
        -> send_done;
    end

    task send(input int value);
        send_data = value;
        -> send_go;
        @(send_done);
    endtask

    task wait_int(input string what);
        for (int i = 0; i < 3000000 && !(irq6); i++) @(posedge clock);
        check({what, ": IRQ6"}, irq6, 1);
    endtask

    int     results_msr;

    always @(results_go) begin
        results = 0;
        forever begin
            in('h3F4, results_msr);
            if ((results_msr & 'h10) == 0 || results == 10) break;
            check("result ready", results_msr & 'hC0, 'hC0);
            in('h3F5, result[results]);
            results++;
        end
        check("not busy after the results", results_msr & 'hD0, 'h80);
        -> results_done;
    end

    task get_results;
        -> results_go;
        @(results_done);
    endtask

    task sense_interrupt(input string what, input int st0, input int pcn);
        send('h08);
        get_results;
        check({what, ": ST0"}, result[0], st0);
        check({what, ": number of results"}, results, pcn < 0 ? 1 : 2);
        if (pcn >= 0) check({what, ": track"}, result[1], pcn);
    endtask

    task seek(input int unit, input int c);
        send('h0F); send(unit); send(c);
        wait_int("seek");
        sense_interrupt("seek", 'h20 | unit, c);
    endtask

    task recalibrate(input int unit);
        send('h07); send(unit);
        wait_int("recalibrate");
        sense_interrupt("recalibrate", 'h20 | unit, 0);
    endtask

    int     nine [0:8];
    string  nine_name;
    event   nine_go, nine_done;

    always @(nine_go) begin
        for (int i = 0; i < 9; i++) send(nine[i]);
        wait_int(nine_name);
        get_results;
        -> nine_done;
    end

    task transfer(input string what, input int command, input int unit,
                  input int c, input int h, input int r, input int eot,
                  input int mode, input int bytes, input int st0, input int st1, input int st2);
        dma_mode = mode; dma_count = bytes; dma_moved = 0;
        nine = '{command, unit | h << 2, c, h, r, 2, eot, 'h2A, 'hFF};
        nine_name = what;
        -> nine_go;
        @(nine_done);
        check({what, ": number of results"}, results, 7);
        check({what, ": INT is gone"}, irq6, 0);
        check({what, ": ST0"}, result[0], st0);
        check({what, ": ST1"}, result[1], st1);
        check({what, ": ST2"}, result[2], st2);
        dma_count = 0;
    endtask

    task next_id(input string what, input int c, input int h, input int r);
        check({what, ": next C"}, result[3], c);
        check({what, ": next H"}, result[4], h);
        check({what, ": next R"}, result[5], r);
        check({what, ": N"}, result[6], 2);
    endtask

    task compare(input string what, input int block, input int bytes);
        int wrong = 0;
        for (int i = 0; i < bytes; i++) if (memory[i] !== media.card[block*512 + i]) wrong++;
        check({what, ": bytes that differ"}, wrong, 0);
        check({what, ": bytes moved"}, dma_moved, bytes);
    endtask

    task reset_controller(input int value);
        out('h3F2, value & ~4);
        out('h3F2, value | 4);
        wait_int("reset");
    endtask

    int value;

    initial begin
        media.make_card(0);
        repeat (20) @(posedge clock);
        sd_reset = 1'b0;
        reset    = 1'b0;
        repeat (20) @(posedge clock);

        // Ports
        check("DRQ2 at the start", drq2, 0);
        check("IRQ6 at the start", irq6, 0);
        in('h3E4, value); check("3E4h is not here", value, -1);
        in('h3F8, value); check("3F8h is not here", value, -1);
        in('h3F6, value); check("3F6h is not here", value, -1);
        in('h3F4, value); check("status during the reset", value, 0);
        out('h3F2, 'h1C); check("drive A", drive_select_n, 2'b10);
        in('h3F1, value); check("status B, drive A", value, 'h43);
        out('h3F2, 'h2D); check("drive B", drive_select_n, 2'b01);
        in('h3F1, value); check("status B, drive B", value, 'h23);
        in('h3F2, value); check("digital output reads back", value, 'h2D);
        out('h3F2, 'h1D); check("drive B without its motor", drive_select_n, 2'b11);
        out('h3F3, 'hFF); in('h3F3, value); check("tape drive register", value, 'h03);
        out('h3F7, 'h02); in('h3F7, value); check("data rate", value & 'h7F, 'h0A);

        // Reset: the BIOS asks once, others ask until there is nothing left
        reset_controller('h1C);
        sense_interrupt("reset", 'hC0, 0);
        check("INT is gone after one", irq6, 0);
        sense_interrupt("reset", 'hC1, 0);
        sense_interrupt("reset", 'hC2, 0);
        sense_interrupt("reset", 'hC3, 0);
        sense_interrupt("nothing left", 'h80, -1);
        out('h3F4, 'h80);
        wait_int("reset by data rate select");
        sense_interrupt("reset by data rate select", 'hC0, 0);
        out('h3F7, 0);
        send('h03); send('hCF); send('h02);

        // The commands that a 765 does not have
        send('h10); get_results; check("version", result[0], 'h90);
        send('h13); send(0); send('h57); send(0);
        send('h94); get_results; check("lock", result[0], 'h10);
        send('h0E); get_results;
        check("dump registers: number", results, 10);
        check("dump registers: specify", result[4] << 8 | result[5], 'hCF02);
        check("dump registers: lock", result[7], 'h80);
        check("dump registers: configure", result[8], 'h57);
        send('h14); get_results; check("unlock", result[0], 'h00);

        // The card starts. Diskette change stays on until a step
        wait (ready);
        in('h3F7, value); check("diskette change at the start", value & 'h80, 0);
        in('h3F0, value); check("no step yet", value & 'h20, 0);

        // Heads
        recalibrate(0);
        seek(0, 5);
        in('h3F0, value); check("status A after steps", value & 'h3B, 'h28);
        in('h3F7, value); check("diskette change after a step", value & 'h80, 'h80);
        in('h3F0, value); check("step forgotten after reading 3F7h", value & 'h20, 0);
        seek(0, 74);
        check("the head is there", track, 74);
        send('hCF); send(0); send(3); wait_int("relative seek");
        sense_interrupt("relative seek in", 'h20, 77);
        send('h8F); send(0); send(7); wait_int("relative seek");
        sense_interrupt("relative seek out", 'h20, 70);
        check("the head after relative seeks", track, 70);
        send('h04); send(0); get_results; check("ST3 away from track 0", result[0], 'h28);
        recalibrate(0);
        check("and back", track, 0);
        send('h04); send(4); get_results; check("ST3 at track 0", result[0], 'h3C);

        // Reading
        transfer("boot sector", 'hE6, 0, 0, 0, 1, 18, TO_MEMORY, 512, 0, 0, 0);
        compare("boot sector", A_START, 512);
        next_id("boot sector", 0, 0, 2);
        in('h3F1, value); check("read data is kept", value & 'h1C, 'h08);
        out('h3F7, 2);
        transfer("wrong data rate", 'hE6, 0, 0, 0, 1, 18, TO_MEMORY, 512, 'h40, 'h01, 0);
        out('h3F7, 0);
        seek(0, 79);
        transfer("both sides", 'hE6, 0, 79, 0, 1, 18, TO_MEMORY, 18432, 4, 0, 0);
        compare("both sides", block_a(79, 0, 1), 18432);
        next_id("both sides", 80, 0, 1);
        transfer("past the end", 'h66, 0, 79, 1, 18, 18, TO_MEMORY, 1024, 'h44, 'h80, 0);
        next_id("past the end", 80, 1, 1);
        transfer("part of a sector", 'hE6, 0, 79, 0, 5, 18, TO_MEMORY, 100, 0, 0, 0);
        compare("part of a sector", block_a(79, 0, 5), 100);
        transfer("verify", 'hE6, 0, 79, 1, 3, 18, VERIFY, 1024, 4, 0, 0);
        check("verify: bytes", dma_moved, 1024);
        transfer("sector 19", 'hE6, 0, 79, 0, 19, 19, TO_MEMORY, 512, 'h40, 'h04, 0);
        transfer("wrong track", 'hE6, 0, 5, 0, 1, 18, TO_MEMORY, 512, 'h40, 'h04, 'h10);
        send('h4A); send(4); wait_int("read ID"); get_results;
        check("read ID: ST0", result[0], 4);
        check("read ID: C", result[3], 79);
        check("read ID: H", result[4], 1);
        send('h1F); get_results; check("unknown command", result[0], 'h80);

        // Writing
        seek(0, 7);
        for (int i = 0; i < 1024; i++) memory[i] = 8'(i * 7 + (i >> 8) + 3);
        transfer("write", 'hC5, 0, 7, 1, 4, 18, FROM_MEMORY, 1024, 4, 0, 0);
        compare("write", block_a(7, 1, 4), 1024);
        next_id("write", 7, 1, 6);
        in('h3F1, value); check("write data and write enable are kept", value & 'h14, 'h14);
        check("the sector before", media.card[block_a(7, 1, 4)*512 - 1],
                                   pattern(block_a(7, 1, 4)*512 - 1));
        check("the sector after", media.card[block_a(7, 1, 6)*512], pattern(block_a(7, 1, 6)*512));
        transfer("read it back", 'hE6, 0, 7, 1, 4, 18, TO_MEMORY, 1024, 4, 0, 0);
        compare("read it back", block_a(7, 1, 4), 1024);
        transfer("short write", 'hC5, 0, 7, 0, 2, 18, FROM_MEMORY, 10, 0, 0, 0);
        check("short write: last byte", media.card[block_a(7, 0, 2)*512 + 9], memory[9]);
        check("short write: zeros", media.card[block_a(7, 0, 2)*512 + 10], 0);
        check("short write: end", media.card[block_a(7, 0, 2)*512 + 511], 0);

        // Formatting 18 sectors
        for (int i = 0; i < 18; i++)
            {memory[i*4], memory[i*4+1], memory[i*4+2], memory[i*4+3]} =
                {8'd7, 8'd0, 8'(i + 1), 8'd2};
        dma_mode = FROM_MEMORY; dma_count = 4096; dma_moved = 0;
        send('h4D); send(0); send(2); send(18); send('h6C); send('hF6);
        wait_int("format"); get_results;
        check("format: ST0", result[0], 0);
        check("format: bytes of DMA", dma_moved, 72);
        dma_count = 0;
        value = 0;
        for (int i = 0; i < 18*512; i++) if (media.card[block_a(7, 0, 1)*512 + i] !== 8'hF6) value++;
        check("format: bytes that differ", value, 0);
        check("format: the other side", media.card[block_a(7, 1, 1)*512],
                                        pattern(block_a(7, 1, 1)*512));

        // Drive B has 720 KB, and its own head
        out('h3F2, 'h2D);
        in('h3F7, value); check("drive B has its own diskette change", value & 'h80, 0);
        recalibrate(1);
        seek(1, 2);
        transfer("drive B at 500 kbps", 'hE6, 1, 2, 0, 8, 9, TO_MEMORY, 512, 'h41, 'h01, 0);
        out('h3F7, 2);
        transfer("drive B", 'hE6, 1, 2, 1, 8, 9, TO_MEMORY, 512, 5, 0, 0);
        compare("drive B", B_START + 5*9 + 7, 512);
        out('h3F7, 0);
        out('h3F2, 'h1C);
        check("the head of drive A stays", track, 7);

        // A reset in the middle of a read
        dma_count = 0;
        send('hE6); send(0); send(7); send(0); send(1); send(2); send(18); send('h2A); send('hFF);
        repeat (2000) @(posedge clock);
        reset_controller('h1C);
        sense_interrupt("reset", 'hC0, 0);
        recalibrate(0);
        transfer("after a reset", 'hE6, 0, 0, 0, 3, 18, TO_MEMORY, 512, 0, 0, 0);
        compare("after a reset", block_a(0, 0, 3), 512);

        // No motor, no drive
        out('h3F2, 'h0C);
        send('h07); send(0); wait_int("no motor");
        sense_interrupt("no motor", 'h70, 0);
        transfer("no motor", 'hE6, 0, 0, 0, 1, 18, TO_MEMORY, 512, 'h40, 'h01, 0);
        out('h3F2, 'h1C);

        // The card refuses the data
        media.refuse_data = 1;
        transfer("card error", 'hC5, 0, 0, 0, 1, 18, FROM_MEMORY, 512, 'h40, 'h20, 'h20);
        media.refuse_data = 0;
        in('h3F7, value); check("diskette change after an error", value & 'h80, 0);
        transfer("after the error", 'hE6, 0, 0, 0, 1, 18, TO_MEMORY, 512, 0, 0, 0);
        compare("after the error", A_START, 512);

        // Another card, write-protected, of the kind that counts in bytes
        media.make_card(1);
        media.byte_addressed = 1; media.spi_mode = 0;
        transfer("changed card", 'hE6, 0, 0, 0, 1, 18, TO_MEMORY, 512, 'h40, 'h20, 'h20);
        transfer("changed card, again", 'hE6, 0, 0, 1, 2, 18, TO_MEMORY, 512, 4, 0, 0);
        compare("changed card", block_a(0, 1, 2), 512);
        transfer("protected", 'hC5, 0, 0, 0, 1, 18, FROM_MEMORY, 512, 'h40, 'h02, 0);
        send('h04); send(0); get_results; check("ST3 protected", result[0], 'h78);

        // No card. The second access must not wait for ever
        media.card_in = 0; media.sd_miso = 1;
        transfer("no card", 'hE6, 0, 0, 0, 1, 18, TO_MEMORY, 512, 'h40, 'h20, 'h20);
        transfer("no card, again", 'hE6, 0, 0, 0, 1, 18, TO_MEMORY, 512, 'h40, 'h01, 0);
        check("not ready", ready, 0);
        media.card_in = 1; media.spi_mode = 0;
        repeat (400000) @(posedge clock);
        check("ready again by itself", ready, 1);

        errors += media.errors;
        if (errors == 0) $display("RESULT: PASS (%0d reads and %0d writes of the card)", media.reads, media.writes);
        else             $display("RESULT: FAIL (%0d errors)", errors);
        $finish;
    end

    initial begin
        #2s;
        $display("FAIL: timeout");
        $display("RESULT: FAIL");
        $finish;
    end

endmodule
