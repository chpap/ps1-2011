//
// ROM128KX16
// 256 KB OF ROM WITH A 16-BIT DATA BUS: A PAIR OF 27C010, EVEN AND ODD BYTES
//
// The real parts are asynchronous. Here it is block RAM: the outputs follow the
// address one clock later, so the address must be there one clock before the data
// is needed.
//
// The block RAM is 32K deep and four words wide. As 128K x 16 Vivado cascades pairs of
// blocks, and stops at place_design: DRC REQP-1962, ADDR15 is not the same on both.
//
// MEM_FILE is a $readmemh file with four 16-bit words per line, the first one at the
// right, made by scripts/rom_to_mem.sh. If it is empty every word reads FFFF, like an empty
// socket with pull-ups.
//

module rom128kx16 #(
    parameter   MEM_FILE    = ""
) (
    input   logic           clock,
    input   logic           ce_n,
    input   logic           oe_n,
    input   logic   [16:0]  a,
    output  logic   [15:0]  d,
    output  logic           d_oe            // d is driving the bus
);

    (* rom_style = "block" *)
    logic   [63:0]  mem [0:32767];

    logic   [63:0]  words;
    logic   [1:0]   word;

    initial begin
        if (MEM_FILE != "")
            $readmemh(MEM_FILE, mem);
        else
            // Two loops, as synthesis tools stop at long ones
            for (int i = 0; i < 128; i++)
                for (int j = 0; j < 256; j++)
                    mem[256*i + j] = 64'hFFFF_FFFF_FFFF_FFFF;
    end

    always_ff @(posedge clock) begin
        words <= mem[a[16:2]];
        word  <= a[1:0];
    end

    assign  d    = words[16*word +: 16];
    assign  d_oe = ~ce_n & ~oe_n;

endmodule
