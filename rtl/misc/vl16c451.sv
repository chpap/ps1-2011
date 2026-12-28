//
// VL16C451
// SERIAL PORT LIKE THE NS16450, AND A PARALLEL PORT
//
// Registers are written when wr_n goes high, with the data from before that. What a
// read clears is cleared as rd_n goes high. All bus inputs must be synchronous to
// clock.
//
// Serial, cs0_n
//   0  receiver buffer, transmitter holding     4  modem control
//      DLAB: divisor, low byte                       0 DTR, 1 RTS, 2 OUT1, 3 OUT2,
//   1  interrupt enable                               4 loop
//      DLAB: divisor, high byte                 5  line status
//   2  interrupt identification                 6  modem status
//   3  line control, bit 7 is DLAB              7  scratch
//
//   baud_ce is on for one clock in each period of the baud rate clock. OUT2 lets the
//   interrupt out, on int1, and does so in a loop test too. RTS and DTR are the only
//   modem outputs with a pin.
//
// Parallel, cs2_n
//   0  data
//   1  status    7 not busy, 6 ACK#, 5 paper end, 4 select, 3 error#, 2 no interrupt
//   2  control   0 strobe, 1 auto feed, 2 INIT#, 3 select in, 4 interrupt enable,
//                5 direction, write only: 1 = read the pins, in extended mode alone
//
//   An interrupt is pending from the end of ACK#. It ends with a read of the status, or
//   when the next ACK# starts, so that software that never reads the status gets one
//   edge on int2 for every byte.
//

`default_nettype none

module vl16c451 (
    input   wire            clock,
    input   wire            reset,

    // Bus
    input   wire            cs0_n,              // serial
    input   wire            cs2_n,              // parallel
    input   wire    [2:0]   a,
    input   wire            rd_n,
    input   wire            wr_n,
    input   wire    [7:0]   d_in,
    output  logic   [7:0]   d_out,
    output  wire            d_oe,
    output  wire            int1,               // serial
    output  wire            int2,               // parallel

    // Serial
    input   wire            baud_ce,
    input   wire            sin,
    output  wire            sout,
    input   wire            cts_n,
    input   wire            dsr_n,
    input   wire            dcd_n,
    input   wire            ri_n,
    output  wire            rts_n,
    output  wire            dtr_n,

    // Parallel. The control outputs are the pins, so strobe_n is low in a strobe.
    input   wire            extended,           // both directions
    input   wire    [7:0]   pd_in,
    output  logic   [7:0]   pd_out,
    output  wire            pd_oe,
    input   wire            busy,
    input   wire            ack_n,
    input   wire            pe,
    input   wire            slct,
    input   wire            error_n,
    output  wire            strobe_n,
    output  wire            autofd_n,
    output  wire            init_n,
    output  wire            slctin_n
);

    //
    // Bus. The strobes one clock ago tell where a cycle ends.
    //
    wire            ser_rd = ~cs0_n & ~rd_n;
    wire            ser_wr = ~cs0_n & ~wr_n;
    wire            par_rd = ~cs2_n & ~rd_n;
    wire            par_wr = ~cs2_n & ~wr_n;

    logic           prev_ser_rd = 1'b0;
    logic           prev_ser_wr = 1'b0;
    logic           prev_par_rd = 1'b0;
    logic           prev_par_wr = 1'b0;
    logic   [2:0]   prev_a;
    logic   [7:0]   prev_d;

    always_ff @(posedge clock) begin
        prev_ser_rd <= ser_rd;
        prev_ser_wr <= ser_wr;
        prev_par_rd <= par_rd;
        prev_par_wr <= par_wr;
        prev_a      <= a;
        prev_d      <= d_in;
    end

    wire            ser_read  = prev_ser_rd & ~ser_rd;
    wire            ser_write = prev_ser_wr & ~ser_wr;
    wire            par_read  = prev_par_rd & ~par_rd;
    wire            par_write = prev_par_wr & ~par_wr;


    //
    // Registers of the serial port
    //
    logic   [3:0]   ier;
    logic   [7:0]   lcr;
    logic   [4:0]   mcr;
    logic   [7:0]   scratch;
    logic   [15:0]  divisor = 16'd1;            // a reset leaves it alone

    wire            dlab = lcr[7];
    wire            loop = mcr[4];

    always_ff @(posedge clock) begin
        if (reset) begin
            ier     <= 4'h0;
            lcr     <= 8'h00;
            mcr     <= 5'h00;
            scratch <= 8'h00;
        end
        else if (ser_write)
            case (prev_a)
                3'd0:   if (dlab) divisor[7:0] <= prev_d;
                3'd1:   if (dlab) divisor[15:8] <= prev_d;
                        else      ier <= prev_d[3:0];
                3'd3:   lcr     <= prev_d;
                3'd4:   mcr     <= prev_d[4:0];
                3'd7:   scratch <= prev_d;
                default: ;
            endcase
    end

    wire            thr_write = ser_write & (prev_a == 3'd0) & ~dlab;
    wire            rbr_read  = ser_read  & (prev_a == 3'd0) & ~dlab;
    wire            iir_read  = ser_read  & (prev_a == 3'd2);
    wire            lsr_read  = ser_read  & (prev_a == 3'd5);
    wire            msr_read  = ser_read  & (prev_a == 3'd6);


    //
    // Baud rate: 16 ticks for each bit. A new divisor starts the count again.
    //
    logic   [15:0]  baud_count = 16'd0;

    wire            divisor_write = ser_write & dlab & (prev_a[2:1] == 2'b00);
    wire            tick = baud_ce & (baud_count == 16'd0);

    always_ff @(posedge clock)
        if (divisor_write)
            baud_count <= 16'd0;
        else if (baud_ce)
            baud_count <= tick ? divisor - 16'd1 : baud_count - 16'd1;


    //
    // Format. word_mask keeps the bits of a short word.
    //
    wire    [3:0]   word_bits = 4'd5 + {2'b00, lcr[1:0]};
    logic   [7:0]   word_mask;

    always_comb
        case (lcr[1:0])
            2'd0:       word_mask = 8'h1F;
            2'd1:       word_mask = 8'h3F;
            2'd2:       word_mask = 8'h7F;
            default:    word_mask = 8'hFF;
        endcase

    function automatic logic parity_of(input logic [7:0] word, input logic [7:0] control);
        parity_of = control[5] ? ~control[4] : (^word) ^ ~control[4];
    endfunction


    //
    // Transmitter
    //
    typedef enum logic [2:0] {IDLE, START, DATA, PARITY, STOP} state_t;

    state_t         tx_state;
    logic   [7:0]   thr;
    logic           thr_full;
    logic   [7:0]   tx_word;
    logic           tx_parity;
    logic   [5:0]   tx_ticks;                   // left in this bit
    logic   [3:0]   tx_left;                    // data bits
    logic           tx_line;

    // The stop bits: 1, 1.5 for words of 5 bits, or 2
    wire    [5:0]   stop_ticks = ~lcr[2] ? 6'd16 : (lcr[1:0] == 2'd0) ? 6'd24 : 6'd32;
    wire            tx_load = tick & thr_full & ((tx_state == IDLE) | ((tx_state == STOP) & (tx_ticks == 6'd1)));

    always_ff @(posedge clock) begin
        if (reset) begin
            tx_state <= IDLE;
            tx_line  <= 1'b1;
            thr_full <= 1'b0;
        end
        else begin
            if (tick) begin
                tx_ticks <= tx_ticks - 6'd1;
                if (tx_load) begin
                    tx_state  <= START;
                    tx_ticks  <= 6'd16;
                    tx_line   <= 1'b0;
                    tx_word   <= thr & word_mask;
                    tx_parity <= parity_of(thr & word_mask, lcr);
                    tx_left   <= word_bits;
                    thr_full  <= 1'b0;
                end
                else if (tx_state != IDLE && tx_ticks == 6'd1) begin
                    tx_ticks <= 6'd16;
                    case (tx_state)
                        START, DATA:
                            if (tx_left != 4'd0) begin
                                tx_state <= DATA;
                                tx_line  <= tx_word[0];
                                tx_word  <= {1'b0, tx_word[7:1]};
                                tx_left  <= tx_left - 4'd1;
                            end
                            else if (lcr[3]) begin
                                tx_state <= PARITY;
                                tx_line  <= tx_parity;
                            end
                            else begin
                                tx_state <= STOP;
                                tx_line  <= 1'b1;
                                tx_ticks <= stop_ticks;
                            end
                        PARITY: begin
                            tx_state <= STOP;
                            tx_line  <= 1'b1;
                            tx_ticks <= stop_ticks;
                        end
                        default:
                            tx_state <= IDLE;
                    endcase
                end
            end

            if (thr_write) begin
                thr      <= prev_d;
                thr_full <= 1'b1;
            end
        end
    end

    wire            tx_out   = tx_line & ~lcr[6];       // bit 6 sends a break
    wire            tx_empty = ~thr_full & (tx_state == IDLE);

    assign  sout  = tx_out | loop;
    assign  rts_n = ~mcr[1] | loop;
    assign  dtr_n = ~mcr[0] | loop;


    //
    // Inputs, synchronized
    //
    (* ASYNC_REG = "TRUE" *)    logic   [4:0]   sync_1 = 5'b11111;
    (* ASYNC_REG = "TRUE" *)    logic   [4:0]   sync_2 = 5'b11111;

    always_ff @(posedge clock) begin
        sync_1 <= {sin, dcd_n, ri_n, dsr_n, cts_n};
        sync_2 <= sync_1;
    end

    wire            rx_line = loop ? tx_out : sync_2[4];
    wire    [3:0]   modem   = loop ? {mcr[3], mcr[2], mcr[0], mcr[1]} : ~sync_2[3:0];


    //
    // Receiver. It looks at the middle of each bit.
    //
    state_t         rx_state;
    logic   [3:0]   rx_ticks;
    logic   [3:0]   rx_left;
    logic   [7:0]   rx_word;
    logic           rx_parity;
    logic           rx_ones;                    // not a break
    logic           rx_wait;                    // for the line to be idle again
    logic   [7:0]   rbr;
    logic           data_ready;
    logic   [4:1]   line_errors;                // break, framing, parity, overrun

    wire    [7:0]   rx_right = rx_word >> (4'd8 - word_bits);
    wire            rx_done  = tick & (rx_state == STOP) & (rx_ticks == 4'd0);

    always_ff @(posedge clock) begin
        if (reset) begin
            rx_state    <= IDLE;
            rx_wait     <= 1'b0;
            data_ready  <= 1'b0;
            line_errors <= 4'h0;
        end
        else begin
            if (rbr_read) data_ready  <= 1'b0;
            if (lsr_read) line_errors <= 4'h0;

            if (tick) begin
                rx_ticks <= rx_ticks - 4'd1;
                if (rx_line)
                    rx_wait <= 1'b0;

                case (rx_state)
                    IDLE:
                        if (~rx_line & ~rx_wait) begin
                            rx_state <= START;
                            rx_ticks <= 4'd6;
                        end
                    START:
                        if (rx_ticks == 4'd0) begin
                            rx_state <= rx_line ? IDLE : DATA;
                            rx_ticks <= 4'd15;
                            rx_left  <= word_bits;
                            rx_ones  <= 1'b0;
                        end
                    DATA:
                        if (rx_ticks == 4'd0) begin
                            rx_word <= {rx_line, rx_word[7:1]};
                            rx_ones <= rx_ones | rx_line;
                            rx_left <= rx_left - 4'd1;
                            if (rx_left == 4'd1)
                                rx_state <= lcr[3] ? PARITY : STOP;
                        end
                    PARITY:
                        if (rx_ticks == 4'd0) begin
                            rx_parity <= rx_line;
                            rx_ones   <= rx_ones | rx_line;
                            rx_state  <= STOP;
                        end
                    default:
                        if (rx_ticks == 4'd0) begin
                            rx_state <= IDLE;
                            rx_wait  <= ~rx_line;
                        end
                endcase
            end

            if (rx_done) begin
                rbr        <= rx_right;
                data_ready <= 1'b1;
                if (data_ready & ~rbr_read)                         line_errors[1] <= 1'b1;
                if (lcr[3] & (rx_parity != parity_of(rx_right, lcr))) line_errors[2] <= 1'b1;
                if (~rx_line)                                       line_errors[3] <= 1'b1;
                if (~rx_line & ~rx_ones)                            line_errors[4] <= 1'b1;
            end
        end
    end


    //
    // Modem status: 3 DCD, 2 RI, 1 DSR, 0 CTS, and what changed since the last read. RI
    // counts only when it ends.
    //
    logic   [3:0]   prev_modem = 4'h0;
    logic   [3:0]   modem_delta;

    wire    [3:0]   modem_change = (modem ^ prev_modem) & {1'b1, prev_modem[2], 2'b11};

    always_ff @(posedge clock) begin
        prev_modem <= modem;
        if (reset)
            modem_delta <= 4'h0;
        else
            modem_delta <= (msr_read ? 4'h0 : modem_delta) | modem_change;
    end


    //
    // Interrupts of the serial port. That of the transmitter ends when it is identified.
    //
    logic           thre_pending;
    logic           prev_thre;

    wire            thre = ~thr_full;
    wire            thre_on = thre & ier[1];
    logic   [2:0]   iir;

    always_comb
        if (ier[2] & (|line_errors))        iir = 3'b110;
        else if (ier[0] & data_ready)       iir = 3'b100;
        else if (ier[1] & thre_pending)     iir = 3'b010;
        else if (ier[3] & (|modem_delta))   iir = 3'b000;
        else                                iir = 3'b001;

    // What the read of the register gave, held until its end
    logic           thre_identified;

    always_ff @(posedge clock) begin
        if (ser_rd) thre_identified <= (iir == 3'b010);

        prev_thre <= thre_on;
        if (reset | thr_write)
            thre_pending <= 1'b0;
        else if (thre_on & ~prev_thre)
            thre_pending <= 1'b1;
        else if (iir_read & thre_identified)
            thre_pending <= 1'b0;
    end

    assign  int1 = mcr[3] & ~iir[0];


    //
    // Parallel port
    //
    logic   [5:0]   control;
    logic           ack_pending;
    (* ASYNC_REG = "TRUE" *)    logic   [4:0]   pins_1 = 5'b11111;
    (* ASYNC_REG = "TRUE" *)    logic   [4:0]   pins_2 = 5'b11111;
    logic           prev_ack_n = 1'b1;

    wire            pins_in = extended & control[5];

    always_ff @(posedge clock) begin
        pins_1     <= {~busy, ack_n, pe, slct, error_n};
        pins_2     <= pins_1;
        prev_ack_n <= pins_2[3];

        if (reset) begin
            pd_out      <= 8'h00;
            control     <= 6'h00;
            ack_pending <= 1'b0;
        end
        else begin
            if (par_write & (prev_a[1:0] == 2'd0)) pd_out  <= prev_d;
            if (par_write & (prev_a[1:0] == 2'd2)) control <= prev_d[5:0];

            if (pins_2[3] & ~prev_ack_n)
                ack_pending <= 1'b1;
            else if (~pins_2[3] | (par_read & (prev_a[1:0] == 2'd1)))
                ack_pending <= 1'b0;
        end
    end

    assign  pd_oe    = ~pins_in;
    assign  int2     = control[4] & ack_pending;
    assign  strobe_n = ~control[0];
    assign  autofd_n = ~control[1];
    assign  init_n   =  control[2];
    assign  slctin_n = ~control[3];


    //
    // Data
    //
    always_comb
        if (~cs2_n)
            case (a[1:0])
                2'd0:       d_out = pins_in ? pd_in : pd_out;
                2'd1:       d_out = {pins_2, ~ack_pending, 2'b11};
                2'd2:       d_out = {3'b111, control[4:0]};
                default:    d_out = 8'hFF;
            endcase
        else
            case (a)
                3'd0:       d_out = dlab ? divisor[7:0]  : rbr;
                3'd1:       d_out = dlab ? divisor[15:8] : {4'h0, ier};
                3'd2:       d_out = {5'h00, iir};
                3'd3:       d_out = lcr;
                3'd4:       d_out = {3'b000, mcr};
                3'd5:       d_out = {1'b0, tx_empty, thre, line_errors, data_ready};
                3'd6:       d_out = {modem, modem_delta};
                default:    d_out = scratch;
            endcase

    assign  d_oe = ser_rd | par_rd;

endmodule

`default_nettype wire
