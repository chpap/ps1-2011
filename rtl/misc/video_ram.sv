//
// video_ram
// 256 KB OF VIDEO MEMORY, IN PLACE OF EIGHT KM41C464 (64K x 4)
//
// Four maps of 64 KB, each with one port for the processor and one for the picture. It takes
// 64 block RAMs of 36 Kbit. Data comes one clock after its address.
//

`default_nettype none

module video_ram (
    input   wire            clock,
    input   wire    [15:0]  a,
    input   wire    [3:0]   we,                 // one for each map
    input   wire    [31:0]  d_in,               // map 0 at the right
    output  logic   [31:0]  d_out,

    input   wire            dot_clock,
    input   wire    [15:0]  display_a,
    output  logic   [31:0]  display_d
);

    genvar          i;

    generate
        for (i = 0; i < 4; i = i + 1) begin : map
            (* ram_style = "block" *)
            logic   [7:0]   mem [0:65535];

            always_ff @(posedge clock) begin
                if (we[i])
                    mem[a] <= d_in[8*i +: 8];
                d_out[8*i +: 8] <= mem[a];
            end

            always_ff @(posedge dot_clock)
                display_d[8*i +: 8] <= mem[display_a];
        end
    endgenerate

endmodule

`default_nettype wire
