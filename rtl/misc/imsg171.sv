//
// imsg171
// INMOS IMSG171 COLOR LOOK-UP TABLE AND DAC
//
// Source: IBM Personal System/1 Computer Technical Reference, pages 3-101 to 3-104, and the
// BIOS of 12/01/89.
//
// 256 colors of 18 bits. The outputs are digital, six bits for each color.
//
//   rs (A1, A0 of the port)
//     2  3C6   mask of the pixel address
//     3  3C7   write: address of the next color to read. Read: 3 while reading, 0 while
//              writing. On the board this comes from the VGA
//     0  3C8   address of the next color to write
//     1  3C9   red, green and blue, one after the other
//
// The manual has the two values of 3C7h the other way around, but the BIOS saves and restores
// the DAC as written here.
//
// sense stands in for the comparators that the BIOS uses to find the monitor. It expects a
// color monitor to give 1 at 14h of all colors and 0 as soon as one of them is at 2Dh.
//

`default_nettype none

module imsg171 (
    input   wire            clock,
    input   wire            cs,
    input   wire    [1:0]   rs,
    input   wire            rd_n,
    input   wire            wr_n,
    input   wire    [7:0]   d_in,
    output  wire    [7:0]   d_out,

    input   wire            dot_clock,
    input   wire    [7:0]   p,
    input   wire            blank_n,
    output  logic   [5:0]   red,
    output  logic   [5:0]   green,
    output  logic   [5:0]   blue,
    output  wire            sense
);

    (* ram_style = "block" *)
    logic   [17:0]  colors [0:255];

    logic   [7:0]   mask;
    logic   [7:0]   address;
    logic           reading;                    // 3C7h came last
    logic   [1:0]   part;                       // 0 red, 1 green, 2 blue
    logic   [17:0]  data;                       // the next part at the left when reading
    logic   [1:0]   fetch = 2'b00;
    logic   [17:0]  fetched;
    logic           store = 1'b0;

    logic           prev_wr = 1'b0;
    logic           prev_rd = 1'b0;
    logic   [1:0]   prev_rs;
    logic   [7:0]   prev_d;
    wire            written  = prev_wr & (wr_n | ~cs);
    wire            was_read = prev_rd & (rd_n | ~cs);

    always_ff @(posedge clock) begin
        prev_wr <= cs & ~wr_n;
        prev_rd <= cs & ~rd_n;
        prev_rs <= rs;
        prev_d  <= d_in;
        fetch   <= {fetch[0], 1'b0};
        store   <= 1'b0;

        if (fetch[1]) begin
            data    <= fetched;
            address <= address + 1'b1;
        end
        if (store)
            address <= address + 1'b1;

        if (written)
            case (prev_rs)
                2'd0: begin
                    address <= prev_d;
                    reading <= 1'b0;
                    part    <= 2'd0;
                end
                2'd1: begin
                    data  <= {data[11:0], prev_d[5:0]};
                    part  <= (part == 2'd2) ? 2'd0 : part + 1'b1;
                    store <= (part == 2'd2);
                end
                2'd2:
                    mask <= prev_d;
                2'd3: begin
                    address <= prev_d;
                    reading <= 1'b1;
                    part    <= 2'd0;
                    fetch   <= 2'b01;
                end
            endcase
        else if (was_read & prev_rs == 2'd1) begin
            data  <= {data[11:0], 6'h00};
            part  <= (part == 2'd2) ? 2'd0 : part + 1'b1;
            fetch <= {1'b0, part == 2'd2};
        end
    end

    always_ff @(posedge clock) begin
        if (store)
            colors[address] <= data;
        fetched <= colors[address];
    end

    assign  d_out = (rs == 2'd0) ? address :
                    (rs == 2'd1) ? {2'b00, data[17:12]} :
                    (rs == 2'd2) ? mask : {6'h00, {2{reading}}};


    //
    // The picture. Colors come three clocks after p, and blanking with them
    //
    logic   [7:0]   v_mask;
    logic   [7:0]   pixel;
    logic   [17:0]  color;
    logic   [1:0]   blank_late = 2'b00;

    always_ff @(posedge dot_clock) begin
        v_mask     <= mask;
        pixel      <= p & v_mask;
        color      <= colors[pixel];
        blank_late <= {blank_late[0], blank_n};
        {red, green, blue} <= blank_late[1] ? color : 18'd0;
    end

    assign  sense = ~(red[5] | green[5] | blue[5]);

endmodule

`default_nettype wire
