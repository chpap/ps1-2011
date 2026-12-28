//
// Where sb1 answers with RAM and ROM, for every size of the card in J5, every setup, and
// every 128 KB of the 16 MB.
//
//   ./run_tests.sh ram_decode
//

`timescale 1ns/1ps

module ram_decode_tb;

    logic   [23:0]  sa;
    logic   [2:0]   ram_sel;
    logic   [4:0]   bank_on;
    logic           planar_ram;
    wire    [2:0]   ram_cs_n;
    wire    [2:0]   rom_cs_n;
    integer         errors = 0;
    integer         checks = 0;

    for (genvar card = 0; card < 3; card++) begin : g
        sb1 #(.RAM_CARD_KB(card == 0 ? 0 : card == 1 ? 512 : 2048)) dut (
            .clock(1'b0), .reset(1'b0), .sa, .sbhe_n(1'b0), .aen(1'b0), .sd_in(16'h0000), .sd_out(), .sd_oe(),
            .memr_n(1'b1), .memw_n(1'b1), .ior_n(1'b1), .iow_n(1'b1),
            .ram_cs_n(ram_cs_n[card]), .md_in(16'h0000), .rom_cs_n(rom_cs_n[card]), .f16(), .nmi(), .kybd_cs_n(),
            .refresh_req(1'b0), .timer_2_out(1'b0), .password_lock(1'b0),
            .ram_sel, .bank_on, .planar_ram, .rtc_as(), .rtc_ds_n(), .rtc_rw_n(), .io_ch_ck_n(1'b1), .speaker());
    end

    // End of the RAM from 0 and from 1 MB, in KB, from the tables of the BIOS and the
    // RAM that is there
    function automatic logic want_ram(input integer card_kb, input integer kb);
        integer fitted, low_end, high_end;
        fitted = card_kb + (planar_ram ? 512 : 0);
        case (ram_sel)
            0:       begin low_end = 512; high_end = 0;    end
            2:       begin low_end = 640; high_end = 1408; end
            3:       begin low_end = 640; high_end = 2432; end
            5:       begin low_end = 640; high_end = 2944; end
            default: begin low_end = 640; high_end = 0;    end
        endcase
        if (kb < 640) return kb < low_end && kb < fitted && bank_on[kb / 128];
        return kb >= 1024 && kb < high_end && kb - 1024 + 640 < fitted;
    endfunction

    initial begin
        for (int s = 0; s < 8; s++)
            for (int p = 0; p < 2; p++)
                for (int b = 0; b < 6; b++)
                    for (int m = 0; m < 128; m++)
                        for (int last = 0; last < 2; last++) begin
                            ram_sel    = s;
                            planar_ram = p;
                            bank_on    = b == 5 ? 5'h1F : ~(5'h01 << b);
                            sa         = m * 24'h20000 + (last ? 24'h1FFFF : 0);
                            #1;
                            for (int c = 0; c < 3; c++) begin
                                checks++;
                                if (~ram_cs_n[c] !== want_ram(c == 0 ? 0 : c == 1 ? 512 : 2048, m * 128) ||
                                    ~rom_cs_n[c] !== (m == 7 || m >= 126)) begin
                                    errors++;
                                    if (errors < 10)
                                        $display("FAIL: card %0d, setup %0d, board %b, banks %b, address %h: RAM %b, ROM %b",
                                                 c, ram_sel, planar_ram, bank_on, sa, ~ram_cs_n[c], ~rom_cs_n[c]);
                                end
                            end
                        end
        if (errors == 0) $display("RESULT: PASS (%0d checks)", checks);
        else             $display("RESULT: FAIL (%0d errors)", errors);
        $finish;
    end

endmodule
