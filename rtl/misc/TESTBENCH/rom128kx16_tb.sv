//
// ROM128KX16 regression: file contents, latency, enables, empty socket.
//
//   iverilog -g2012 -o /tmp/rom_tb.vvp rom128kx16_tb.sv ../rom128kx16.sv && vvp /tmp/rom_tb.vvp
//

`timescale 1ns/1ps

module rom128kx16_tb;

    logic           clock = 1'b0;
    logic           ce_n = 1'b1;
    logic           oe_n = 1'b1;
    logic   [16:0]  a = 17'h0;
    wire    [15:0]  d, d_empty;
    wire            d_oe, d_empty_oe;

    // One ROM stays empty. The other is loaded below, once the file exists
    rom128kx16 #(.MEM_FILE("")) dut   (.*);
    rom128kx16 #(.MEM_FILE("")) empty (.clock, .ce_n, .oe_n, .a, .d(d_empty), .d_oe(d_empty_oe));

    always #10 clock = ~clock;

    integer errors = 0;
    integer file;

    task automatic check(input logic [15:0] actual, input logic [15:0] expected, input string what);
        if (actual !== expected) begin
            $display("FAIL: %s - expected %h, got %h", what, expected, actual);
            errors = errors + 1;
        end
    endtask

    function automatic logic [15:0] pattern(input integer i);
        pattern = 16'(i * 16'h9E37) ^ 16'h1234;
    endfunction

    initial begin
        file = $fopen("rom128kx16_tb.mem", "w");
        for (int i = 0; i < 131072; i += 4)
            $fdisplay(file, "%h%h%h%h", pattern(i + 3), pattern(i + 2), pattern(i + 1), pattern(i));
        $fclose(file);
        $readmemh("rom128kx16_tb.mem", dut.mem);

        for (int i = 0; i < 131072; i += 257) begin
            @(negedge clock) a = i[16:0];
            @(negedge clock);
            check(d, pattern(i), "data one clock after the address");
            check(d_empty, 16'hFFFF, "empty socket");
        end

        for (int i = 0; i < 4; i++) begin
            {ce_n, oe_n} = i[1:0];
            #1 check(d_oe, i == 0, "drives only with CE# and OE# low");
        end

        if (errors == 0)
            $display("PASS: ROM128KX16 contents and enables");
        else
            $display("RESULT: FAIL (%0d errors)", errors);
        $finish;
    end

endmodule
