// Three picture buffers in the SDRAM of the FPGA package, written one pixel at
// a time by the game (at any address: that is what turns the picture upright)
// and read a whole screen line at a time by the video side. Written for this
// project.
// SPDX-License-Identifier: GPL-3.0-only
//
// (Changed from the Arcade core's for Pac-Man's 288 pixel lines: up to 144
// words of a line are read, the line buffer holds 256 words a line.)
// A picture line of up to 512 pixels is one SDRAM row (256 words of 32 bit,
// two pixels a word): {buffer[1:0], line[8:0]} is the row, pixel[8:1] the
// column, pixel[0] the half of the word.
//
// Three buffers, so that neither side waits and no picture is shown half
// drawn: the game fills "wr"; when it has finished a frame that becomes
// "ready" and the game moves to the buffer that is neither that one nor the
// one on screen; at the start of a screen frame "ready" goes on screen.
//
// clk: 48.6 MHz. The SDRAM gets the same clock lagging by 135 degrees: a
// command registered at one edge is taken by the memory 7.7 ns later, and CAS
// latency 2 data are stable at the second FPGA edge after the registering one.
//
// Load: a pixel every 8 clocks while the beam is in the picture, 6 clocks a
// write; a line fetch is split into bursts of 16 words so that writes wait at
// most about 25 clocks (the queue holds 16).
module fb_sdram #(
    parameter integer INIT_CYCLES = 10000,     // 200 us
    parameter integer REFRESH_CYCLES = 370     // 7.6 us
) (
    input  wire        clk,
    input  wire        reset,

    // writes, from the game's clock: data stable from one change of wr_toggle
    // to the next (8 clocks of clk or more)
    input  wire        wr_toggle,
    input  wire [17:0] wr_addr,        // {line[8:0], pixel[8:0]}
    input  wire [15:0] wr_data,
    input  wire        done_toggle,    // the frame is complete

    // reads, from the video clock: data stable from one change of rd_toggle to
    // the next
    input  wire        rd_toggle,
    input  wire [8:0]  rd_line,
    input  wire        rd_bank,        // which half of the line buffer
    input  wire [7:0]  rd_words,       // 1..144
    input  wire        screen_toggle,  // the screen starts a new frame

    // into the line buffer (written with clk)
    output reg         lb_we,
    output reg  [8:0]  lb_addr,        // {rd_bank, word[7:0]}
    output reg  [31:0] lb_data,

    output reg         ready,          // the memory is initialised
    output reg         overflow,       // sticky: a pixel was lost (never)

    // the SDRAM
    output wire        sdram_cke,
    output wire        sdram_cs_n,
    output wire        sdram_ras_n,
    output wire        sdram_cas_n,
    output wire        sdram_we_n,
    output reg  [10:0] sdram_a,
    output reg  [1:0]  sdram_ba,
    output reg  [3:0]  sdram_dqm,
    inout  wire [31:0] sdram_dq
);
    localparam [3:0] NOP = 4'b0111, PRE = 4'b0010, REF = 4'b0001,
                     MODE = 4'b0000, ACT = 4'b0011, RD = 4'b0101, WR = 4'b0100;
    reg [3:0] command = NOP;
    assign {sdram_cs_n, sdram_ras_n, sdram_cas_n, sdram_we_n} = command;
    assign sdram_cke = 1'b1;
    reg        drive = 1'b0;
    reg [31:0] dq_out = 32'd0;
    assign sdram_dq = drive ? dq_out : 32'bz;

    // ---- the other clocks' events ----
    reg [2:0] s_wr = 3'd0, s_done = 3'd0, s_rd = 3'd0, s_screen = 3'd0;
    always @(posedge clk) begin
        s_wr <= {s_wr[1:0], wr_toggle};
        s_done <= {s_done[1:0], done_toggle};
        s_rd <= {s_rd[1:0], rd_toggle};
        s_screen <= {s_screen[1:0], screen_toggle};
    end
    // pixels drawn while the memory is still being initialised are dropped
    wire push = (s_wr[2] ^ s_wr[1]) && ready;
    wire game_done = s_done[2] ^ s_done[1];
    wire fetch = s_rd[2] ^ s_rd[1];
    wire screen = s_screen[2] ^ s_screen[1];

    // ---- the write queue ----
    reg [33:0] queue [0:15];
    reg [4:0]  head = 5'd0, tail = 5'd0;
    wire       empty = head == tail;
    wire       full = (head - tail) == 5'd16;
    wire [33:0] front = queue[tail[3:0]];
    always @(posedge clk) begin
        if (push && !full) queue[head[3:0]] <= {wr_addr, wr_data};
    end

    // ---- which buffer is which ----
    reg [1:0] wr_buf = 2'd0, ready_buf = 2'd1, shown_buf = 2'd2;
    reg       fresh = 1'b0;       // ready_buf holds a frame not yet shown
    reg       done_pending = 1'b0;

    // ---- the line fetch ----
    reg       fetching = 1'b0;
    reg [8:0] line = 9'd0;
    reg       bank = 1'b0;
    reg [7:0] words = 8'd0, issued = 8'd0, received = 8'd0;
    reg [1:0] pipe = 2'd0;

    localparam [3:0] S_POWER = 0, S_PRE = 1, S_REF1 = 2, S_REF2 = 3, S_MODE = 4,
                     S_IDLE = 5, S_W_ACT = 6, S_W_END = 7, S_R_ACT = 8,
                     S_R_BURST = 9, S_R_DRAIN = 10, S_R_END = 11, S_REF = 12;
    reg [3:0]  state = S_POWER;
    reg [13:0] init_count = 14'd0;
    reg [9:0]  refresh_count = 10'd0;
    reg [3:0]  wait_count = 4'd0;
    reg [4:0]  burst = 5'd0;
    reg [33:0] job = 34'd0;
    wire [8:0] job_line = job[33:25];
    wire [8:0] job_pixel = job[24:16];
    wire       read_turn = fetching && issued != words;

    always @(posedge clk) begin
        command <= NOP;
        drive <= 1'b0;
        lb_we <= 1'b0;
        if (push) begin
            if (full) overflow <= 1'b1;
            else head <= head + 5'd1;
        end
        // read data, two edges after the READ command was registered
        pipe <= {pipe[0], 1'b0};
        if (pipe[1]) begin
            lb_we <= 1'b1;
            lb_addr <= {bank, received[7:0]};
            lb_data <= sdram_dq;
            received <= received + 8'd1;
            if (received + 8'd1 == words) fetching <= 1'b0;
        end
        if (fetch) begin
            fetching <= rd_words != 8'd0;
            line <= rd_line;
            bank <= rd_bank;
            words <= rd_words;
            issued <= 8'd0;
            received <= 8'd0;
        end
        // buffers: the frame is complete once its last pixels are in memory
        if (game_done) done_pending <= 1'b1;
        if (screen && fresh) begin
            shown_buf <= ready_buf;
            fresh <= 1'b0;
        end else if (done_pending && empty && state == S_IDLE) begin
            done_pending <= 1'b0;
            ready_buf <= wr_buf;
            fresh <= 1'b1;
            wr_buf <= 2'd3 - wr_buf - shown_buf;
        end

        if (ready && refresh_count != REFRESH_CYCLES)
            refresh_count <= refresh_count + 10'd1;
        if (wait_count != 4'd0) wait_count <= wait_count - 4'd1;

        case (state)
        S_POWER:
            if (init_count == INIT_CYCLES - 1) begin
                command <= PRE; sdram_a <= 11'h400; sdram_ba <= 2'd0;
                wait_count <= 4'd2; state <= S_PRE;
            end else
                init_count <= init_count + 14'd1;
        S_PRE: if (wait_count == 0) begin command <= REF; wait_count <= 4'd5; state <= S_REF1; end
        S_REF1: if (wait_count == 0) begin command <= REF; wait_count <= 4'd5; state <= S_REF2; end
        S_REF2: if (wait_count == 0) begin
            command <= MODE; sdram_a <= 11'h020;      // burst 1, CAS latency 2
            sdram_ba <= 2'd0; wait_count <= 4'd2; state <= S_MODE;
        end
        S_MODE: if (wait_count == 0) begin ready <= 1'b1; state <= S_IDLE; end
        S_IDLE: begin
            sdram_dqm <= 4'h0;
            if (refresh_count == REFRESH_CYCLES) begin
                command <= REF; refresh_count <= 10'd0;
                wait_count <= 4'd4; state <= S_REF;
            end else if (read_turn && (head - tail) < 5'd8) begin
                command <= ACT; sdram_ba <= 2'd0;
                sdram_a <= {shown_buf, line};
                wait_count <= 4'd1; state <= S_R_ACT;
            end else if (!empty) begin
                job <= front;
                tail <= tail + 5'd1;
                command <= ACT; sdram_ba <= 2'd0;
                sdram_a <= {wr_buf, front[33:25]};
                wait_count <= 4'd1; state <= S_W_ACT;
            end
        end
        S_W_ACT: if (wait_count == 0) begin
            command <= WR;
            sdram_a <= {3'b100, job_pixel[8:1]};      // auto precharge
            sdram_dqm <= job_pixel[0] ? 4'b0011 : 4'b1100;
            dq_out <= {job[15:0], job[15:0]};
            drive <= 1'b1;
            wait_count <= 4'd2; state <= S_W_END;
        end
        S_W_END: begin
            sdram_dqm <= 4'h0;
            if (wait_count == 0) state <= S_IDLE;
        end
        S_R_ACT: if (wait_count == 0) begin burst <= 5'd0; state <= S_R_BURST; end
        S_R_BURST: begin
            command <= RD;
            sdram_dqm <= 4'h0;
            sdram_a <= {3'b000, issued[7:0]};
            pipe[0] <= 1'b1;
            issued <= issued + 8'd1;
            burst <= burst + 5'd1;
            if (issued + 8'd1 == words || burst == 5'd15) begin
                wait_count <= 4'd3; state <= S_R_DRAIN;
            end
        end
        S_R_DRAIN: if (wait_count == 0) begin
            command <= PRE; sdram_a <= 11'h400;
            wait_count <= 4'd1; state <= S_R_END;
        end
        S_R_END: if (wait_count == 0) state <= S_IDLE;
        S_REF: if (wait_count == 0) state <= S_IDLE;
        default: state <= S_POWER;
        endcase

        if (reset) begin
            state <= S_POWER; init_count <= 14'd0; refresh_count <= 10'd0;
            wait_count <= 4'd0; command <= NOP; drive <= 1'b0;
            ready <= 1'b0; overflow <= 1'b0; head <= 5'd0; tail <= 5'd0;
            fetching <= 1'b0; pipe <= 2'd0; done_pending <= 1'b0; fresh <= 1'b0;
            wr_buf <= 2'd0; ready_buf <= 2'd1; shown_buf <= 2'd2;
            lb_we <= 1'b0; sdram_dqm <= 4'hf; sdram_a <= 11'd0; sdram_ba <= 2'd0;
        end
    end
endmodule
