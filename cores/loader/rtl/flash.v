// The board's configuration flash, for cores that expect a ROM at a fixed
// address in it. The processor can read anywhere. Erasing and programming
// exist only if ENABLE_WRITE is set, and never below LOWEST (the first
// megabyte, where the start-up core lives), so no program fault can stop the
// board starting.
//
// command (written to "go"): bits 3:0 the operation, bits 31:16 must be KEY
// for the two that change the flash.
//   1 ID       select, send 9F, receive the first ID byte
//   2 READ     select, send 03 and the address, receive the first byte
//   3 NEXT     receive another byte
//   4 END      deselect
//   5 ERASE    the 64 KB block at the address (its start)
//   6 PROGRAM  the bytes pushed since the address was set, into its page
//   7 SERIAL   select, send 4B and four empty bytes, receive the first byte of
//              the chip's factory-set number (8 bytes; reads only)
// "refused": the operation was not allowed and nothing was sent.
// "failed": the flash would not accept a write, or stayed busy too long.
module flash #(
    parameter ENABLE_WRITE = 0,
    parameter [7:0] LOWEST = 8'h10,         // address bits 23:16 of the first
    parameter [7:0] HIGHEST = 8'h7f,        // and last block of the 8 MB chip
    parameter HALF = 4,                     // clocks per half period of SCK
    parameter RECOVER = 4096,               // clocks after waking the flash
    parameter BUSY_LIMIT_BITS = 29          // gives up after 2^(this-1) clocks
) (
    input  wire        clk,
    input  wire        reset,

    input  wire        address_we,
    input  wire        data_we,
    input  wire        go,
    input  wire [31:0] wdata,
    output wire        busy,
    output reg         refused,
    output reg         failed,
    output reg  [7:0]  data,

    output reg         cs_n,
    output reg         sck,
    output wire        io0,                 // to the flash
    inout  wire        io1,                 // from the flash
    output wire        hold_n,
    output wire        wp_n
);
    localparam [15:0] KEY = 16'hf1a5;
    localparam OP_ID = 4'd1, OP_READ = 4'd2, OP_NEXT = 4'd3, OP_END = 4'd4,
               OP_ERASE = 4'd5, OP_PROGRAM = 4'd6, OP_SERIAL = 4'd7;

    assign hold_n = 1'b1;
    assign wp_n = 1'b0;                     // keeps the status register locked

    // ---- one byte out and one in, SPI mode 0 ----
    reg        shifting, byte_done, drive_io1, pin;
    reg [7:0]  shift;
    reg [3:0]  bits;
    reg [7:0]  ticks;
    reg        send;                        // start a byte, from the sequencer
    reg [7:0]  send_byte;
    reg        sampled;

    assign io0 = shift[7];
    assign io1 = drive_io1 ? 1'b1 : 1'bz;

    always @(posedge clk) begin
        pin <= io1;
        byte_done <= 1'b0;
        if (reset) begin
            shifting <= 1'b0;
            sck <= 1'b0;
            shift <= 8'd0;
        end else if (send) begin
            shifting <= 1'b1;
            shift <= send_byte;
            bits <= 4'd8;
            ticks <= HALF - 1;
            sck <= 1'b0;
        end else if (shifting) begin
            if (ticks != 0)
                ticks <= ticks - 8'd1;
            else begin
                ticks <= HALF - 1;
                if (!sck) begin
                    sck <= 1'b1;
                    sampled <= pin;
                end else begin
                    sck <= 1'b0;
                    shift <= {shift[6:0], sampled};
                    bits <= bits - 4'd1;
                    if (bits == 4'd1) begin
                        shifting <= 1'b0;
                        byte_done <= 1'b1;
                    end
                end
            end
        end
    end

    // ---- the bytes of a page to be programmed ----
    reg [7:0]  page [0:255];
    reg [8:0]  count, sent;
    reg [7:0]  page_byte;
    reg [23:0] address;
    always @(posedge clk) begin
        if (data_we && !busy && count != 9'd256)
            page[count[7:0]] <= wdata[7:0];
        page_byte <= page[sent[7:0]];
    end

    // ---- the sequence of bytes that makes up an operation ----
    localparam IDLE = 5'd0, WAKE_A = 5'd1, WAKE_B = 5'd2, WAKE_C = 5'd3,
               WAKE_WAIT = 5'd4, BEGIN = 5'd5, HEADER = 5'd6, FIRST = 5'd7,
               RECEIVE = 5'd8, ENABLE = 5'd9, ASK = 5'd10, STATUS = 5'd11,
               STATUS_IN = 5'd12, CHECK = 5'd13, COMMAND = 5'd14,
               PAYLOAD = 5'd15, FINISH = 5'd16, GAP = 5'd17, EMPTY = 5'd18;

    reg [4:0]  state, next, after_gap;
    reg [3:0]  op;
    reg [2:0]  step;                        // bytes of the header sent
    reg        awake, selected, written;
    reg [15:0] wait_count;
    reg [BUSY_LIMIT_BITS-1:0] age;

    assign busy = state != IDLE || go;

    wire in_block = address[23:16] >= LOWEST && address[23:16] <= HIGHEST;
    wire keyed = wdata[31:16] == KEY;
    wire may_erase = ENABLE_WRITE != 0 && keyed && in_block && !selected &&
                     address[15:0] == 16'd0;
    wire may_program = ENABLE_WRITE != 0 && keyed && in_block && !selected &&
                       address[7:0] == 8'd0 && count != 9'd0;

    wire [7:0] command_byte = op == OP_READ ? 8'h03 :
                              op == OP_ERASE ? 8'hd8 : 8'h02;
    wire [7:0] header_byte = step == 3'd0 ? command_byte :
                             step == 3'd1 ? address[23:16] :
                             step == 3'd2 ? address[15:8] : address[7:0];

    task send_and_then(input [7:0] value, input [4:0] following);
        begin
            send <= 1'b1;
            send_byte <= value;
            state <= FINISH;
            next <= following;
        end
    endtask

    task deselect_and_then(input [4:0] following);
        begin
            cs_n <= 1'b1;
            wait_count <= 16'd16;
            state <= GAP;
            after_gap <= following;
        end
    endtask

    always @(posedge clk) begin
        send <= 1'b0;
        if (address_we && !busy) begin
            address <= wdata[23:0];
            count <= 9'd0;
        end else if (data_we && !busy && count != 9'd256)
            count <= count + 9'd1;

        if (state != IDLE)
            age <= age + 1'b1;

        if (reset) begin
            state <= IDLE;
            cs_n <= 1'b1;
            awake <= 1'b0;
            selected <= 1'b0;
            drive_io1 <= 1'b0;
            refused <= 1'b0;
            failed <= 1'b0;
            data <= 8'd0;
            count <= 9'd0;
            address <= 24'd0;
        end else case (state)
            IDLE: if (go) begin
                op <= wdata[3:0];
                refused <= 1'b0;
                failed <= 1'b0;
                step <= 3'd0;
                case (wdata[3:0])
                    OP_ID, OP_READ, OP_SERIAL:
                        if (selected) refused <= 1'b1;
                        else state <= awake ? BEGIN : WAKE_A;
                    OP_NEXT:
                        if (!selected) refused <= 1'b1;
                        else state <= RECEIVE;
                    OP_END: begin
                        selected <= 1'b0;
                        deselect_and_then(IDLE);
                    end
                    OP_ERASE:
                        if (!may_erase) refused <= 1'b1;
                        else state <= awake ? BEGIN : WAKE_A;
                    OP_PROGRAM:
                        if (!may_program) refused <= 1'b1;
                        else state <= awake ? BEGIN : WAKE_A;
                    default: refused <= 1'b1;
                endcase
            end

            // A core may have left the flash in a continuous read mode or
            // asleep: sixteen clocks with both data lines high end the one,
            // command AB ends the other.
            WAKE_A: begin
                cs_n <= 1'b0;
                drive_io1 <= 1'b1;
                send_and_then(8'hff, WAKE_B);
            end
            WAKE_B: send_and_then(8'hff, WAKE_C);
            WAKE_C: begin
                drive_io1 <= 1'b0;
                if (!cs_n && step == 3'd0) begin
                    cs_n <= 1'b1;
                    step <= 3'd1;
                    wait_count <= 16'd16;
                    state <= GAP;
                    after_gap <= WAKE_C;
                end else if (step == 3'd1) begin
                    cs_n <= 1'b0;
                    step <= 3'd2;
                    send_and_then(8'hab, WAKE_C);
                end else begin
                    cs_n <= 1'b1;
                    step <= 3'd0;
                    wait_count <= RECOVER;
                    state <= GAP;
                    after_gap <= WAKE_WAIT;
                end
            end
            WAKE_WAIT: begin
                awake <= 1'b1;
                state <= BEGIN;
            end

            BEGIN: begin
                cs_n <= 1'b0;
                case (op)
                    OP_ID: send_and_then(8'h9f, RECEIVE);
                    OP_READ: state <= HEADER;
                    OP_SERIAL: send_and_then(8'h4b, EMPTY);
                    default: send_and_then(8'h06, ENABLE);     // write enable
                endcase
            end

            HEADER: begin
                step <= step + 3'd1;
                send_and_then(header_byte,
                              step != 3'd3 ? HEADER :
                              op == OP_READ ? RECEIVE :
                              op == OP_PROGRAM ? PAYLOAD : COMMAND);
                if (step == 3'd3)
                    sent <= 9'd0;
            end

            // four bytes that carry nothing, before the serial number
            EMPTY: begin
                step <= step + 3'd1;
                send_and_then(8'h00, step != 3'd3 ? EMPTY : RECEIVE);
            end

            RECEIVE: send_and_then(8'h00, FIRST);
            FIRST: begin
                data <= shift;
                selected <= 1'b1;
                state <= IDLE;
            end

            // after "write enable": the flash must say it is now enabled
            ENABLE: begin
                written <= 1'b0;
                deselect_and_then(ASK);
            end
            ASK: begin
                cs_n <= 1'b0;
                send_and_then(8'h05, STATUS);
            end
            STATUS: send_and_then(8'h00, STATUS_IN);
            STATUS_IN: begin
                data <= shift;
                deselect_and_then(CHECK);
            end
            CHECK: begin
                if (!written) begin
                    if (data[1]) begin                     // enabled
                        cs_n <= 1'b0;
                        step <= 3'd0;
                        state <= HEADER;
                    end else begin
                        failed <= 1'b1;
                        state <= IDLE;
                    end
                end else if (!data[0])                     // finished
                    state <= IDLE;
                else if (age[BUSY_LIMIT_BITS-1]) begin
                    failed <= 1'b1;
                    state <= IDLE;
                end else
                    state <= ASK;
            end

            PAYLOAD:
                if (sent != count) begin
                    // page_byte follows "sent" by a clock; a byte takes longer
                    send_and_then(page_byte, PAYLOAD);
                    sent <= sent + 9'd1;
                end else
                    state <= COMMAND;

            COMMAND: begin                 // sent: deselect to start the work
                written <= 1'b1;
                age <= 0;
                deselect_and_then(ASK);
            end

            FINISH: if (byte_done) state <= next;
            GAP:
                if (wait_count == 16'd0) state <= after_gap;
                else wait_count <= wait_count - 16'd1;
            default: state <= IDLE;
        endcase
    end
endmodule
