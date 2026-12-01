// The SD card the Uzebox sees: an SDHC card in SPI mode, emulated at byte level
// on the AVR's SPI master. Its blocks are the sectors of the card image the
// Companion mounted in drive 0 (uze_media.v fetches and stores them).
//
// The command set and the reply timing follow the SD card model of UzeTang's
// test bench (sim/tb_system.cpp, GPL-3.0-or-later), which runs Bootloader5:
// one 0xFF before every R1, the data token when the block is ready.
// SPDX-License-Identifier: GPL-3.0-or-later
//
// Byte timing: the byte the card sends during a transfer is the one that is in
// `rx` when the transfer starts (xfer). At that same edge the card takes the
// AVR's byte and decides what `rx` will be for the following transfer. The SPI
// master needs at least 16 clocks per byte, so the buffer RAM has long settled.
module uze_sdcard (
    input  wire        clk,
    input  wire        reset,         // protocol reset (console reset)
    input  wire        present,       // a card image is mounted
    input  wire [31:0] blocks,        // its size in 512 byte blocks

    input  wire        cs_n,
    input  wire        xfer,          // an SPI transfer starts at this edge
    input  wire [7:0]  tx,            // the AVR's byte
    output reg  [7:0]  rx,

    // block requests to the media engine
    output reg         req_rd,        // pulses
    output reg         req_wr,
    output reg  [31:0] req_lba,
    output reg         req_abort,
    input  wire        done,          // pulse: the requested block is finished

    // 512 byte block buffer
    output reg  [8:0]  buf_addr,
    output reg         buf_we,
    output reg  [7:0]  buf_wdata,
    input  wire [7:0]  buf_q
);
    localparam S_IDLE   = 4'd0,   // nothing to send
               S_R1     = 4'd1,   // the 0xFF gap has been queued: R1 next
               S_EXTRA  = 4'd2,   // further response bytes
               S_RWAIT  = 4'd3,   // waiting for the block
               S_RDATA  = 4'd4,
               S_RCRC   = 4'd5,
               S_RNEXT  = 4'd6,   // multiple block read: before the next block
               S_REG    = 4'd7,   // CSD / CID
               S_RERR   = 4'd8,   // data error token
               S_WTOKEN = 4'd9,
               S_WDATA  = 4'd10,
               S_WCRC   = 4'd11,
               S_WRESP  = 4'd12,
               S_WBUSY  = 4'd13;

    // what follows the response
    localparam A_NONE = 3'd0, A_READ = 3'd1, A_WRITE = 3'd2, A_REG = 3'd3,
               A_ERR = 3'd4;

    reg [3:0]  st;
    reg [2:0]  after;
    reg [7:0]  r1;
    reg [31:0] extra;
    reg [2:0]  extra_n;
    reg        multi;
    reg        idle_state;     // the card's "in idle state" flag
    reg        app;            // CMD55 seen
    reg        regsel_cid;
    reg [9:0]  idx;
    reg [15:0] crc;
    reg        ready;          // block fetched / written
    reg        crc_second;

    reg [2:0]  cmdlen;
    reg [5:0]  cmd;
    reg [31:0] arg;

    function [15:0] crc16;
        input [15:0] c;
        input [7:0]  d;
        reg [15:0] x;
        integer i;
        begin
            x = c ^ {d, 8'h00};
            for (i = 0; i < 8; i = i + 1)
                x = x[15] ? {x[14:0], 1'b0} ^ 16'h1021 : {x[14:0], 1'b0};
            crc16 = x;
        end
    endfunction

    // CSD version 2.0: C_SIZE = (blocks / 1024) - 1
    wire [21:0] c_size = (blocks[31:10] == 22'd0) ? 22'd0 : blocks[31:10] - 22'd1;
    // the register byte for position idx - 2
    wire [3:0] reg_pos = idx[3:0] - 4'd2;
    wire [7:0] reg_byte_q = regsel_cid ? 8'h00 :
                            reg_pos == 4'd0 ? 8'h40 :
                            reg_pos == 4'd7 ? {2'b00, c_size[21:16]} :
                            reg_pos == 4'd8 ? c_size[15:8] :
                            reg_pos == 4'd9 ? c_size[7:0] : 8'h00;

    wire is_cmd_start = tx[7:6] == 2'b01;
    wire in_write = st == S_WDATA || st == S_WCRC;
    wire read_cmd = cmd == 6'd17 || cmd == 6'd18;
    wire write_cmd = cmd == 6'd24 || cmd == 6'd25;

    always @(posedge clk) begin
        req_rd <= 1'b0;
        req_wr <= 1'b0;
        req_abort <= 1'b0;
        buf_we <= 1'b0;
        if (done) ready <= 1'b1;
        // after a write has been taken, move on to the next buffer position
        if (buf_we) buf_addr <= buf_addr + 9'd1;

        if (reset || !present) begin
            st <= S_IDLE;
            after <= A_NONE;
            rx <= 8'hFF;
            cmdlen <= 3'd0;
            idle_state <= 1'b1;
            app <= 1'b0;
            multi <= 1'b0;
            ready <= 1'b0;
            buf_addr <= 9'd0;
            if (st != S_IDLE) req_abort <= 1'b1;
        end else if (cs_n) begin
            // deselected: a half received command is dropped
            cmdlen <= 3'd0;
        end else if (xfer) begin
            // ---------------- what the card sends next ----------------
            rx <= 8'hFF;
            case (st)
            S_R1: begin
                rx <= r1;
                if (extra_n != 3'd0) st <= S_EXTRA;
                else st <= S_IDLE;
                if (extra_n == 3'd0)
                    case (after)
                        A_READ:  st <= S_RWAIT;
                        A_WRITE: st <= S_WTOKEN;
                        A_REG:   st <= S_REG;
                        A_ERR:   st <= S_RERR;
                        default: ;
                    endcase
                idx <= 10'd0;
                crc <= 16'd0;
                crc_second <= 1'b0;
            end
            S_EXTRA: begin
                rx <= extra[31:24];
                extra <= {extra[23:0], 8'hFF};
                extra_n <= extra_n - 3'd1;
                if (extra_n == 3'd1)
                    st <= (after == A_REG) ? S_REG : S_IDLE;
            end
            S_RWAIT:
                if (ready) begin
                    rx <= 8'hFE;
                    st <= S_RDATA;
                    idx <= 10'd0;
                    buf_addr <= 9'd0;
                    crc <= 16'd0;
                end
            S_RDATA: begin
                rx <= buf_q;
                crc <= crc16(crc, buf_q);
                buf_addr <= idx[8:0] + 9'd1;
                idx <= idx + 10'd1;
                if (idx == 10'd511) begin
                    st <= S_RCRC;
                    crc_second <= 1'b0;
                end
            end
            S_RCRC: begin
                rx <= crc_second ? crc[7:0] : crc[15:8];
                crc_second <= 1'b1;
                if (crc_second) st <= multi ? S_RNEXT : S_IDLE;
            end
            S_RNEXT:
                // the next block is asked for only when the AVR goes on
                // reading: a stop command (0x4C) here starts nothing
                if (tx == 8'hFF) begin
                    if (req_lba + 32'd1 < blocks) begin
                        req_lba <= req_lba + 32'd1;
                        req_rd <= 1'b1;
                        ready <= 1'b0;
                        st <= S_RWAIT;
                    end else
                        st <= S_RERR;
                end
            S_REG: begin
                if (idx == 10'd0) rx <= 8'hFF;
                if (idx == 10'd1) rx <= 8'hFE;
                idx <= idx + 10'd1;
                if (idx >= 10'd2) begin
                    // idx 2..17: the register, 18 and 19: its CRC
                    if (idx < 10'd18) begin
                        rx <= reg_byte_q;
                        crc <= crc16(crc, reg_byte_q);
                    end else begin
                        rx <= (idx == 10'd18) ? crc[15:8] : crc[7:0];
                        if (idx == 10'd19) st <= S_IDLE;
                    end
                end
            end
            S_RERR: begin
                rx <= 8'h08;                  // out of range
                st <= S_IDLE;
            end
            S_WTOKEN:
                if ((!multi && tx == 8'hFE) || (multi && tx == 8'hFC)) begin
                    st <= S_WDATA;
                    idx <= 10'd0;
                    buf_addr <= 9'd0;
                end else if (multi && tx == 8'hFD) begin
                    multi <= 1'b0;
                    ready <= 1'b1;
                    st <= S_WBUSY;
                    rx <= 8'hFF;
                end
            S_WDATA: begin
                buf_we <= 1'b1;
                buf_wdata <= tx;
                idx <= idx + 10'd1;
                if (idx == 10'd511) begin
                    st <= S_WCRC;
                    crc_second <= 1'b0;
                end
            end
            S_WCRC: begin
                crc_second <= 1'b1;
                if (crc_second) begin
                    if (req_lba < blocks) begin
                        rx <= 8'h05;          // data accepted
                        req_wr <= 1'b1;
                        ready <= 1'b0;
                    end else begin
                        rx <= 8'h0D;          // write error
                        ready <= 1'b1;
                    end
                    st <= S_WRESP;
                end
            end
            S_WRESP: begin
                rx <= 8'h00;
                st <= S_WBUSY;
            end
            S_WBUSY:
                if (ready) begin
                    rx <= 8'hFF;
                    if (multi) begin
                        req_lba <= req_lba + 32'd1;
                        st <= S_WTOKEN;
                    end else
                        st <= S_IDLE;
                end else
                    rx <= 8'h00;
            default: ;
            endcase

            // ---------------- what the AVR is saying ----------------
            if (!in_write) begin
                if (cmdlen == 3'd0) begin
                    if (is_cmd_start) begin
                        cmd <= tx[5:0];
                        cmdlen <= 3'd1;
                    end
                end else if (cmdlen < 3'd5) begin
                    arg <= {arg[23:0], tx};
                    cmdlen <= cmdlen + 3'd1;
                end else begin
                    // sixth byte (CRC): act on the command
                    cmdlen <= 3'd0;
                    rx <= 8'hFF;
                    st <= S_R1;
                    after <= A_NONE;
                    extra_n <= 3'd0;
                    multi <= 1'b0;
                    app <= 1'b0;
                    req_rd <= 1'b0;
                    ready <= 1'b0;
                    if (st == S_RWAIT || st == S_RDATA || st == S_RNEXT ||
                        st == S_RCRC) req_abort <= 1'b1;
                    r1 <= {7'd0, idle_state};
                    if (app && cmd == 6'd41) begin
                        idle_state <= 1'b0;
                        r1 <= 8'h00;
                    end else if (cmd == 6'd0) begin
                        idle_state <= 1'b1;
                        r1 <= 8'h01;
                    end else if (cmd == 6'd1) begin
                        idle_state <= 1'b0;
                        r1 <= 8'h00;
                    end else if (cmd == 6'd8) begin
                        extra <= {8'h00, 8'h00, 8'h01, arg[7:0]};
                        extra_n <= 3'd4;
                    end else if (cmd == 6'd55) begin
                        app <= 1'b1;
                    end else if (cmd == 6'd58) begin
                        extra <= 32'hC0FF8000;        // powered up, SDHC
                        extra_n <= 3'd4;
                    end else if (cmd == 6'd16 || cmd == 6'd59) begin
                        ;
                    end else if (read_cmd) begin
                        req_lba <= arg;
                        if (arg < blocks) begin
                            after <= A_READ;
                            multi <= cmd == 6'd18;
                            req_rd <= 1'b1;
                        end else
                            after <= A_ERR;
                    end else if (write_cmd) begin
                        req_lba <= arg;
                        after <= A_WRITE;
                        multi <= cmd == 6'd25;
                    end else if (cmd == 6'd12) begin
                        // stop: a stuff byte, R1, one busy byte
                        extra <= {8'h00, 24'hFFFFFF};
                        extra_n <= 3'd1;
                    end else if (cmd == 6'd13) begin
                        extra <= {8'h00, 24'hFFFFFF};
                        extra_n <= 3'd1;
                    end else if (cmd == 6'd9 || cmd == 6'd10) begin
                        regsel_cid <= cmd == 6'd10;
                        after <= A_REG;
                    end else begin
                        r1 <= {5'd0, 1'b1, 1'b0, idle_state};   // illegal
                    end
                end
            end
        end
    end

endmodule
