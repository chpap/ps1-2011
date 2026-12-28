//
// An SD card in SPI mode, for the benches. It checks the commands that it gets, and answers
// the way the SD specification says. Bytes of the card are in card[], and the bench fills
// them.
//

`timescale 1ns/1ps

module sd_card #(
    parameter   int     BLOCKS = 10240
) (
    input   wire    sd_power_n,
    input   wire    sd_sck,
    input   wire    sd_cs_n,
    input   wire    sd_mosi,
    output  logic   sd_miso
);

    logic   [7:0]   card [0:BLOCKS*512-1];
    bit             card_in = 1'b1;
    bit             byte_addressed = 1'b0;      // a card of 2 GB or less
    bit             refuse_data = 1'b0;
    int             errors = 0;

    initial sd_miso = 1'b1;

    task check(input string what, input int got, input int expected);
        if (got !== expected) begin
            $display("FAIL: SD card: %s: %0h, expected %0h", what, got, expected);
            errors++;
        end
    endtask

    function automatic byte unsigned pattern(input int address);
        return 8'((address * 167) ^ (address >> 8) * 59 ^ (address >> 16) * 13);
    endfunction

    // Drive A: 1.44 MB. Drive B: 720 KB
    localparam  A_START = 2048, B_START = 6144;

    task make_card(input bit protect);
        string magic = "PCXTDISK";
        for (int i = 0; i < BLOCKS*512; i++) card[i] = pattern(i);
        for (int i = 0; i < 8; i++) card[i] = magic[i];
        card[8] = 1;
        {card[16], card[17], card[18], card[19]} = {protect ? 8'd3 : 8'd1, 8'd80, 8'd2, 8'd18};
        {card[20], card[21], card[22], card[23]} = {8'(A_START), 8'(A_START >> 8), 16'd0};
        {card[24], card[25], card[26], card[27]} = {8'd1, 8'd80, 8'd2, 8'd9};
        {card[28], card[29], card[30], card[31]} = {8'(B_START), 8'(B_START >> 8), 16'd0};
    endtask


    byte unsigned   reply [$];
    byte unsigned   frame [0:5];
    int             frame_bytes = 0;
    bit             spi_mode = 1'b0, started = 1'b0, app = 1'b0;
    int             start_tries = 0;
    int             receive = -1;               // where the data of a write is in its block
    int             write_block = 0;
    int             reads = 0, writes = 0;

    task card_command;
        int number, argument, block;
        number   = frame[0] & 8'h3F;
        argument = {frame[1], frame[2], frame[3], frame[4]};
        block    = byte_addressed ? argument / 512 : argument;
        reply.push_back(8'hFF);
        if (number == 0) begin
            check("CRC of CMD0", frame[5], 8'h95);
            spi_mode = 1; started = 0; start_tries = 0;
            reply.push_back(8'h01);
        end
        else if (!spi_mode) ;                   // a card in its own mode says nothing here
        else case (number)
            8: begin
                check("argument of CMD8", argument, 32'h1AA);
                check("CRC of CMD8", frame[5], 8'h87);
                reply = {reply, 8'h01, 8'h00, 8'h00, 8'h01, 8'hAA};
            end
            55: reply.push_back(started ? 8'h00 : 8'h01);
            41: begin
                check("CMD55 comes before ACMD41", app, 1);
                check("HCS", argument, 32'h40000000);
                started = (start_tries == 2);
                start_tries++;
                reply.push_back(started ? 8'h00 : 8'h01);
            end
            58: reply = {reply, 8'h00, byte_addressed ? 8'h80 : 8'hC0, 8'hFF, 8'h80, 8'h00};
            16: begin
                check("block size", argument, 512);
                reply.push_back(8'h00);
            end
            17: begin
                if (byte_addressed) check("byte address", argument % 512, 0);
                reads++;
                reply = {reply, 8'h00, 8'hFF, 8'hFF, 8'hFE};
                for (int i = 0; i < 512; i++) reply.push_back(card[block*512 + i]);
                reply = {reply, 8'h12, 8'h34};
            end
            24: begin
                writes++;
                write_block = block;
                receive = -2;
                reply.push_back(8'h00);
            end
            default: check("unknown command", number, -1);
        endcase
        app = (number == 55);
    endtask

    int             bits = 0;
    logic   [7:0]   in_byte, out_byte = 8'hFF;

    always @(posedge sd_power_n) begin
        spi_mode = 0; started = 0;
        reply.delete();
    end

    always @(posedge sd_cs_n) begin
        bits = 0; frame_bytes = 0; receive = -1;
        reply.delete();
        out_byte = 8'hFF;
        sd_miso <= 1'b1;
    end

    always @(posedge sd_sck) if (!sd_cs_n && !sd_power_n && card_in) begin
        in_byte = {in_byte[6:0], sd_mosi};
        bits++;
        if (bits == 8) begin
            bits = 0;
            if (receive == -2) begin
                if (in_byte == 8'hFE) receive = 0;
            end
            else if (receive >= 0) begin
                if (receive < 512 && !refuse_data) card[write_block*512 + receive] = in_byte;
                receive++;
                if (receive == 514) begin
                    receive = -1;
                    reply = {reply, refuse_data ? 8'hED : 8'hE5};
                    for (int i = 0; i < 20; i++) reply.push_back(8'h00);
                end
            end
            else if (frame_bytes != 0 || in_byte[7:6] == 2'b01) begin
                frame[frame_bytes] = in_byte;
                frame_bytes++;
                if (frame_bytes == 6) begin
                    frame_bytes = 0;
                    card_command;
                end
            end
            out_byte = (reply.size() != 0) ? reply.pop_front() : 8'hFF;
        end
    end

    // The output changes 14 ns after the clock falls, the slowest that a card may be
    always @(negedge sd_sck)
        sd_miso <= #14 (sd_cs_n || !card_in) ? 1'b1 : out_byte[7 - bits];

endmodule
