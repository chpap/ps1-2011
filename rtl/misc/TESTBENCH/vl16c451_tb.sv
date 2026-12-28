//
// VL16C451 regression: registers, formats in the loop and on the pins, line errors,
// modem lines, interrupts, and both modes of the parallel port.
//
//   iverilog -g2012 -o /tmp/vl16c451_tb.vvp vl16c451_tb.sv ../vl16c451.sv && vvp /tmp/vl16c451_tb.vvp
//

`timescale 1ns/1ps

module vl16c451_tb;

    logic           clock = 1'b0;
    logic           reset = 1'b1;
    logic           cs0_n = 1'b1, cs2_n = 1'b1;
    logic   [2:0]   a = 3'd0;
    logic           rd_n = 1'b1, wr_n = 1'b1;
    logic   [7:0]   d_in = 8'h00;
    wire    [7:0]   d_out;
    wire            d_oe, int1, int2;
    logic           baud_ce = 1'b0;
    logic           sin = 1'b1;
    wire            sout;
    logic           cts_n = 1'b1, dsr_n = 1'b1, dcd_n = 1'b1, ri_n = 1'b1;
    wire            rts_n, dtr_n;
    logic           extended = 1'b0;
    logic   [7:0]   pd_in = 8'hC7;
    wire    [7:0]   pd_out;
    wire            pd_oe;
    logic           busy = 1'b0, ack_n = 1'b1, pe = 1'b0, slct = 1'b1, error_n = 1'b1;
    wire            strobe_n, autofd_n, init_n, slctin_n;

    vl16c451 dut (.*);

    always #10 clock = ~clock;
    always @(negedge clock) baud_ce <= ~baud_ce;    // a period of the baud clock is 2 clocks

    integer errors = 0;
    logic   [7:0]   got;

    task automatic check(input integer actual, input integer expected, input string what);
        if (actual !== expected) begin
            $display("FAIL: %s - expected %h, got %h", what, expected, actual);
            errors = errors + 1;
        end
    endtask

    task automatic write(input logic parallel, input logic [2:0] register, input logic [7:0] value);
        @(negedge clock) a = register; d_in = value; cs0_n = parallel; cs2_n = ~parallel;
        @(negedge clock) wr_n = 1'b0;
        repeat (2) @(negedge clock);
        wr_n = 1'b1;
        @(negedge clock) cs0_n = 1'b1; cs2_n = 1'b1;
        @(negedge clock);
    endtask

    task automatic read(input logic parallel, input logic [2:0] register);
        @(negedge clock) a = register; cs0_n = parallel; cs2_n = ~parallel;
        @(negedge clock) rd_n = 1'b0;
        repeat (2) @(negedge clock);
        got = d_out;
        check(d_oe, 1, "drives a read");
        rd_n = 1'b1;
        @(negedge clock) cs0_n = 1'b1; cs2_n = 1'b1;
        @(negedge clock);
    endtask

    task automatic expect_read(input logic parallel, input logic [2:0] register, input logic [7:0] value, input string what);
        read(parallel, register);
        check(got, value, what);
    endtask

    localparam  BIT = 16 * 2 * 2 * 20;              // ns, with a divisor of 2

    task automatic set_format(input logic [7:0] lcr);
        write(0, 3, 8'h80);
        write(0, 0, 8'h02);
        write(0, 1, 8'h00);
        write(0, 3, lcr);
    endtask

    // Frames on the pins. first is sent first.
    task automatic send_frame(input logic [11:0] frame, input integer bits);
        for (int i = 0; i < bits; i++) begin
            sin = frame[i];
            #(BIT);
        end
        sin = 1'b1;
        #(BIT);
    endtask

    task automatic get_frame(output logic [11:0] frame, input integer bits);
        frame = '1;
        @(negedge sout);
        #(BIT / 2);
        for (int i = 0; i < bits; i++) begin
            frame[i] = sout;
            #(BIT);
        end
    endtask

    logic   [11:0]  frame;

    initial begin
        repeat (4) @(negedge clock);
        reset = 1'b0;
        repeat (4) @(negedge clock);

        // After a reset
        expect_read(0, 1, 8'h00, "IER after reset");
        expect_read(0, 2, 8'h01, "IIR after reset");
        expect_read(0, 3, 8'h00, "LCR after reset");
        expect_read(0, 4, 8'h00, "MCR after reset");
        expect_read(0, 5, 8'h60, "LSR after reset");

        // Registers
        write(0, 7, 8'h5A); expect_read(0, 7, 8'h5A, "scratch");
        write(0, 1, 8'hFF); expect_read(0, 1, 8'h0F, "IER has four bits");
        write(0, 1, 8'h00);
        write(0, 4, 8'hFF); expect_read(0, 4, 8'h1F, "MCR has five bits");
        write(0, 4, 8'h00);
        set_format(8'h83);
        expect_read(0, 0, 8'h02, "divisor low");
        expect_read(0, 1, 8'h00, "divisor high");
        write(0, 3, 8'h03);
        expect_read(0, 1, 8'h00, "IER behind the divisor");

        // On the pin: 5A, 8 bits, no parity
        fork
            get_frame(frame, 10);
            write(0, 0, 8'h5A);
        join
        check(frame[9:0], {1'b1, 8'h5A, 1'b0}, "frame of 8 bits");
        // 7 bits, even and then odd parity
        #(2*BIT) set_format(8'h1A);
        fork
            get_frame(frame, 10);
            write(0, 0, 8'h13);
        join
        check(frame[9:0], {1'b1, 1'b1, 7'h13, 1'b0}, "frame of 7 bits and even parity");
        #(2*BIT) set_format(8'h0A);
        fork
            get_frame(frame, 10);
            write(0, 0, 8'h13);
        join
        check(frame[9:0], {1'b1, 1'b0, 7'h13, 1'b0}, "frame of 7 bits and odd parity");

        // Two bytes with the line status between, and two stop bits: 11 bits each
        #(2*BIT) set_format(8'h07);
        begin : two_bytes
            time t0;
            write(0, 0, 8'h00);
            @(negedge sout) t0 = $time;
            expect_read(0, 5, 8'h20, "THR empty, transmitter busy");
            write(0, 0, 8'hFF);
            expect_read(0, 5, 8'h00, "THR full");
            @(posedge sout);
            @(negedge sout);
            check(($time - t0) / BIT, 11, "bits from start to start");
        end
        #(12*BIT) expect_read(0, 5, 8'h60, "all sent");

        // Loop: every word length and parity
        write(0, 4, 8'h10);
        check({sout, rts_n, dtr_n}, 3'b111, "pins are idle in the loop");
        for (int f = 0; f < 64; f++) begin
            set_format(f[7:0]);
            for (int i = 0; i < 2; i++) begin
                write(0, 0, i ? 8'hD5 : 8'h2A);
                #(14*BIT);
                expect_read(0, 5, 8'h61, "line status in the loop");
                expect_read(0, 0, (i ? 8'hD5 : 8'h2A) & (8'hFF >> (3 - f[1:0])), "word in the loop");
            end
        end
        // Modem lines in the loop
        read(0, 6);
        write(0, 4, 8'h1F); expect_read(0, 6, 8'hFB, "modem status in the loop, all on");
        write(0, 4, 8'h10); expect_read(0, 6, 8'h0F, "modem status in the loop, all off");
        expect_read(0, 6, 8'h00, "a read clears the changes");
        write(0, 4, 8'h12); expect_read(0, 6, 8'h11, "RTS is CTS in the loop");
        write(0, 4, 8'h11); expect_read(0, 6, 8'h23, "DTR is DSR in the loop");
        write(0, 4, 8'h03);
        check({rts_n, dtr_n}, 2'b00, "RTS and DTR pins");
        read(0, 6);
        cts_n = 1'b0; ri_n = 1'b0;
        repeat (4) @(negedge clock);
        expect_read(0, 6, 8'h51, "CTS and RI pins");
        ri_n = 1'b1;
        repeat (4) @(negedge clock);
        expect_read(0, 6, 8'h14, "end of RI");

        // Received on the pin, and the errors
        set_format(8'h1B);                          // 8 bits, even parity
        send_frame({1'b1, 1'b0, 8'hA5, 1'b0}, 11);
        expect_read(0, 5, 8'h61, "good frame");
        expect_read(0, 0, 8'hA5, "its byte");
        expect_read(0, 5, 8'h60, "a read empties the buffer");
        send_frame({1'b1, 1'b1, 8'hA5, 1'b0}, 11);
        expect_read(0, 5, 8'h65, "parity error");
        expect_read(0, 5, 8'h61, "a read clears the error");
        send_frame({1'b1, 1'b1, 8'h01, 1'b0}, 11);
        expect_read(0, 5, 8'h63, "overrun");
        expect_read(0, 0, 8'h01, "the last byte wins");
        send_frame({1'b0, 1'b1, 8'h01, 1'b0}, 11);
        expect_read(0, 5, 8'h69, "framing error");
        read(0, 0);
        sin = 1'b0; #(30*BIT) sin = 1'b1; #(BIT);
        expect_read(0, 5, 8'h79, "break");
        expect_read(0, 0, 8'h00, "a break is one zero");
        #(14*BIT) expect_read(0, 5, 8'h60, "and only one");
        sin = 1'b0; #(BIT/4) sin = 1'b1; #(14*BIT);
        expect_read(0, 5, 8'h60, "a short start bit is noise");

        // Break and stick parity on the pin
        write(0, 3, 8'h43); check(sout, 0, "break");
        write(0, 3, 8'h03); check(sout, 1, "break off");

        // Interrupts
        read(0, 6);
        write(0, 4, 8'h08);
        check(int1, 0, "no interrupt");
        write(0, 1, 8'h02);
        check(int1, 1, "THR is empty as the interrupt goes on");
        expect_read(0, 2, 8'h02, "IIR: THR empty");
        check(int1, 0, "the read ends it");
        expect_read(0, 2, 8'h01, "IIR: none");
        write(0, 0, 8'h55);
        #(2*BIT) check(int1, 1, "THR empty again");
        write(0, 1, 8'h0F);
        cts_n = 1'b1;
        sin = 1'b0; #(30*BIT) sin = 1'b1; #(BIT);   // line status and data too
        expect_read(0, 2, 8'h06, "IIR: line status first");
        read(0, 5);
        expect_read(0, 2, 8'h04, "IIR: then the data");
        read(0, 0);
        expect_read(0, 2, 8'h02, "IIR: then the transmitter");
        expect_read(0, 2, 8'h00, "IIR: then the modem");
        check(int1, 1, "still on");
        write(0, 4, 8'h00); check(int1, 0, "OUT2 blocks it");
        write(0, 4, 8'h08); check(int1, 1, "OUT2 lets it out");
        read(0, 6);
        check(int1, 0, "all served");

        // Parallel port
        expect_read(1, 1, 8'hDF, "status");
        busy = 1'b1; pe = 1'b1; slct = 1'b0; error_n = 1'b0;
        repeat (4) @(negedge clock);
        expect_read(1, 1, 8'h67, "status, other lines");
        write(1, 0, 8'h3C); expect_read(1, 0, 8'h3C, "data");
        check(pd_out, 8'h3C, "data pins");
        write(1, 2, 8'h0F); expect_read(1, 2, 8'hEF, "control");
        check({strobe_n, autofd_n, init_n, slctin_n}, 4'b0010, "control pins on");
        write(1, 2, 8'h20); expect_read(1, 2, 8'hE0, "direction is write only");
        check({strobe_n, autofd_n, init_n, slctin_n}, 4'b1101, "control pins off");
        check(pd_oe, 1, "no direction in the compatible mode");
        expect_read(1, 0, 8'h3C, "data in the compatible mode");
        extended = 1'b1;
        #1 check(pd_oe, 0, "pins released");
        expect_read(1, 0, 8'hC7, "data from the pins");
        write(1, 2, 8'h10);
        check(pd_oe, 1, "pins driven");
        for (int i = 0; i < 2; i++) begin
            ack_n = 1'b0; repeat (8) @(negedge clock);
            check(int2, 0, "not while ACK is on");
            ack_n = 1'b1; repeat (8) @(negedge clock);
            check(int2, 1, "at the end of ACK");
        end
        expect_read(1, 1, 8'h63, "interrupt in the status");
        expect_read(1, 1, 8'h67, "a read ends it");
        check(int2, 0, "a read ends int2");

        if (errors == 0)
            $display("PASS: VL16C451 serial and parallel ports");
        else
            $display("RESULT: FAIL (%0d errors)", errors);
        $finish;
    end

endmodule
