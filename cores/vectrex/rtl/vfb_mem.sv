// The SDRAM of the FPGA package for the Vectrex core: the picture, the
// cartridge and the line fetch for the screen. Written for this project; the
// chip handling (initialisation, refresh, command timing, data capture two
// clock edges after a READ) is that of arcade/rtl/fb_sdram.sv.
// SPDX-License-Identifier: GPL-3.0-only
//
//   bank 0  the picture: one byte (brightness) per pixel, row = screen line,
//           four pixels a 32 bit word, up to 192 words (768 pixels) a row
//   bank 1  the cartridge, up to 256 KB: word = {row[7:0], column[7:0]}
//
// The beam's pixels arrive through a small two clock FIFO and are written at
// once, replacing what was there. A sweeper passes over the picture 60 times
// a second and takes a part of every brightness away: that is the phosphor's
// persistence. Priorities: refresh, cartridge read (the CPU waits for it),
// beam pixels (the queue is short), the screen's line fetch (it has a whole
// line's time), cartridge writes, the sweep.
//
// clk: 48.6 MHz, the SDRAM gets the same clock lagging by 135 degrees.
module vfb_mem #(
    parameter integer INIT_CYCLES = 10000,
    parameter integer REFRESH_CYCLES = 370,
    parameter integer SWEEP_CYCLES = 810000      // 60 Hz
) (
    input  wire        clk,
    input  wire        reset,

    // beam pixels, from clk_wr
    input  wire        clk_wr,
    input  wire        px_valid,
    input  wire [9:0]  px_row,
    input  wire [9:0]  px_col,
    input  wire [7:0]  px_val,
    input  wire        px_thick,

    // cartridge words written by the loader (data stable from one change of
    // cw_toggle to the next). cw_done follows cw_toggle when the word has been
    // taken: no new word before that
    input  wire        cw_toggle,
    input  wire [15:0] cw_addr,
    input  wire [31:0] cw_data,
    output reg         cw_done,

    // cartridge word read by the CPU
    input  wire        cr_toggle,
    input  wire [15:0] cr_addr,
    output reg         ca_toggle,
    output reg  [31:0] cr_data,

    // settings (change slowly)
    input  wire [2:0]  persist,         // 0 clear, else a part 1/2^n is taken off
    input  wire [9:0]  rows,            // rows the sweeper covers

    // the screen's line fetch
    input  wire        rd_toggle,
    input  wire [9:0]  rd_line,
    input  wire        rd_bank,
    input  wire [7:0]  rd_words,        // 1..192

    output reg         lb_we,
    output reg  [8:0]  lb_addr,
    output reg  [31:0] lb_data,

    output reg         ready,
    output reg         overflow,        // sticky: a beam pixel was lost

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
    // The data pins' registers, kept in the I/O cells: one output enable per
    // pin (syn_preserve keeps the 32 from being merged into one in the
    // fabric, as pce/ found necessary), 1 = not driving; and the word read is
    // taken straight into a register at the pins. Output enable, output data
    // and address (all loaded below) have no reset, no clock enable and no
    // initial value, as in pce/: with any of them Gowin leaves some of those
    // registers in the fabric (the cells of a pin share their controls). The
    // enables are all "not driving" from the first clock edge on.
    reg [31:0] dq_oen /* synthesis syn_preserve = 1 */;
    reg [31:0] dq_out /* synthesis syn_preserve = 1 */;
    reg [31:0] dq_in = 32'd0;
    genvar dqi;
    generate for (dqi = 0; dqi < 32; dqi = dqi + 1) begin : dq_pin
        assign sdram_dq[dqi] = dq_oen[dqi] ? 1'bz : dq_out[dqi];
    end endgenerate
    always @(posedge clk) dq_in <= sdram_dq;

    // ---------------- the beam pixel FIFO (clk_wr to clk) ----------------
    reg [28:0] fifo [0:15];
    reg [4:0]  f_wp = 5'd0, f_rp = 5'd0;                 // binary
    wire [4:0] f_wp_g = f_wp ^ (f_wp >> 1);
    wire [4:0] f_rp_g = f_rp ^ (f_rp >> 1);
    reg [4:0]  wp_g_s1 = 5'd0, wp_g_s2 = 5'd0;           // into clk
    reg [4:0]  rp_g_s1 = 5'd0, rp_g_s2 = 5'd0;           // into clk_wr
    wire       f_empty = f_rp_g == wp_g_s2;
    // full: write pointer is 16 ahead of the read pointer: in gray code the two
    // top bits differ and the rest are equal
    wire       f_full = f_wp_g == {~rp_g_s2[4:3], rp_g_s2[2:0]};
    reg        f_lost_w = 1'b0;
    always @(posedge clk_wr) begin
        rp_g_s1 <= f_rp_g; rp_g_s2 <= rp_g_s1;
        if (px_valid) begin
            if (!f_full) begin
                fifo[f_wp[3:0]] <= {px_thick, px_row, px_col, px_val};
                f_wp <= f_wp + 5'd1;
            end else f_lost_w <= 1'b1;
        end
    end
    always @(posedge clk) begin
        wp_g_s1 <= f_wp_g; wp_g_s2 <= wp_g_s1;
    end
    reg [2:0] lost_s = 3'd0;
    always @(posedge clk) begin
        lost_s <= {lost_s[1:0], f_lost_w};
        if (lost_s[2]) overflow <= 1'b1;
        if (reset) overflow <= 1'b0;
    end
    wire [28:0] f_front = fifo[f_rp[3:0]];

    // ---------------- toggles from the other clocks ----------------
    reg [2:0] s_cw = 3'd0, s_cr = 3'd0, s_rd = 3'd0;
    always @(posedge clk) begin
        s_cw <= {s_cw[1:0], cw_toggle};
        s_cr <= {s_cr[1:0], cr_toggle};
        s_rd <= {s_rd[1:0], rd_toggle};
    end
    wire cw_ev = s_cw[2] ^ s_cw[1];
    wire cr_ev = s_cr[2] ^ s_cr[1];
    wire rd_ev = s_rd[2] ^ s_rd[1];
    reg        cw_pend = 1'b0, cr_pend = 1'b0;
    reg [15:0] cw_a, cr_a;
    reg [31:0] cw_d;

    // ---------------- sweep and fetch state ----------------
    reg [19:0] sweep_timer = 20'd0;
    reg        sweep_due = 1'b0, sweeping = 1'b0;
    reg [9:0]  sw_row = 10'd0;
    reg [3:0]  sw_chunk = 4'd0;
    reg [31:0] chunk [0:15];
    reg [4:0]  c_in = 5'd0;

    reg       fetching = 1'b0;
    reg [9:0] line = 10'd0;
    reg       bank = 1'b0;
    reg [7:0] words = 8'd0, issued = 8'd0, received = 8'd0;
    wire      read_turn = fetching && issued != words;

    localparam [4:0] S_POWER = 0, S_PRE = 1, S_REF1 = 2, S_REF2 = 3, S_MODE = 4,
                     S_IDLE = 5, S_W_ACT = 6, S_W_END = 7, S_R_ACT = 8,
                     S_R_BURST = 9, S_R_DRAIN = 10, S_R_END = 11, S_REF = 12,
                     S_CR_ACT = 13, S_CR_RD = 14, S_CR_WAIT = 15,
                     S_CW_ACT = 16, S_CW_WR = 17, S_CW_END = 18,
                     S_SR_ACT = 19, S_SR_BURST = 20, S_SR_DRAIN = 21, S_SR_PRE = 22,
                     S_SW_ACT = 23, S_SW_BURST = 24, S_SW_END = 25;
    reg [4:0]  state = S_POWER;
    reg [13:0] init_count = 14'd0;
    reg [9:0]  refresh_count = 10'd0;
    reg [4:0]  wait_count = 5'd0;
    reg [4:0]  burst = 5'd0;
    reg [28:0] job = 29'd0;
    reg [3:0]  pipe = 4'd0;
    // what the data of a READ is for: 1 line buffer, 2 sweep chunk, 3 cartridge
    // word. The pins are sampled two edges after the READ command was
    // registered; the word is in dq_in, and used, one edge later (pipe[2]).
    reg [1:0]  pkind = 2'd0, pkind_d = 2'd0, pkind_dd = 2'd0;
    wire [9:0]  job_row = job[27:18];
    wire [9:0]  job_col = job[17:8];
    wire [7:0]  job_val = job[7:0];
    wire        job_thick = job[28];
    reg [1:0]   lane;

    function [7:0] decay(input [7:0] v, input [2:0] sh);
        reg [8:0] sub;
        begin
            if (sh == 3'd0) decay = 8'd0;
            else begin
                sub = {1'b0, v >> sh} + 9'd1;
                decay = (v > sub[7:0]) ? v - sub[7:0] : 8'd0;
            end
        end
    endfunction
    wire [31:0] cw_dec = {decay(chunk[burst[3:0]][31:24], persist), decay(chunk[burst[3:0]][23:16], persist),
                          decay(chunk[burst[3:0]][15:8], persist),  decay(chunk[burst[3:0]][7:0], persist)};

    // the cycles that register a WRITE
    wire write_now = ((state == S_W_ACT || state == S_CW_ACT) && wait_count == 5'd0) ||
                     state == S_SW_BURST;
    always @(posedge clk) begin
        dq_out <= state == S_W_ACT ? {4{job_val}} : state == S_CW_ACT ? cw_d : cw_dec;
        dq_oen <= {32{~write_now}};
    end

    // The address of the command that this edge registers, if any
    reg [10:0] a_next;
    always @* begin
        case (state)
        S_POWER, S_R_DRAIN, S_SR_DRAIN: a_next = 11'h400;          // PRE, all banks
        S_REF2:     a_next = 11'h020;                   // MODE: burst 1, CAS latency 2
        S_IDLE:     a_next = cr_pend ? {3'b000, cr_a[15:8]} :
                             f_rp_g != wp_g_s2 ? {1'b0, f_front[27:18]} :
                             read_turn ? {1'b0, line} :
                             cw_pend ? {3'b000, cw_a[15:8]} : {1'b0, sw_row};
        S_W_ACT:    a_next = {3'b100, job_col[9:2]};              // auto precharge
        S_R_BURST:  a_next = {3'b000, issued[7:0]};
        S_CR_ACT:   a_next = {3'b100, cr_a[7:0]};                 // auto precharge
        S_CW_ACT:   a_next = {3'b100, cw_a[7:0]};
        S_SR_BURST: a_next = {3'b000, sw_chunk, burst[3:0]};
        // the last word closes the row
        S_SW_BURST: a_next = {burst == 5'd15 ? 3'b100 : 3'b000, sw_chunk, burst[3:0]};
        default:    a_next = {1'b0, sw_row};            // S_SR_PRE, and no command
        endcase
    end
    always @(posedge clk) sdram_a <= a_next;

    always @(posedge clk) begin
        command <= NOP;
        lb_we <= 1'b0;
        if (cw_ev) begin cw_pend <= 1'b1; cw_a <= cw_addr; cw_d <= cw_data; end
        if (cr_ev) begin cr_pend <= 1'b1; cr_a <= cr_addr; end

        // sweep timing: a pass every SWEEP_CYCLES
        if (sweep_timer == SWEEP_CYCLES - 1) begin sweep_timer <= 20'd0; sweep_due <= 1'b1; end
        else sweep_timer <= sweep_timer + 20'd1;

        // read data
        pipe <= {pipe[2:0], 1'b0};
        pkind_d <= pkind;
        pkind_dd <= pkind_d;
        if (pipe[2]) begin
            case (pkind_dd)
            2'd1: begin
                lb_we <= 1'b1;
                lb_addr <= {bank, received[7:0]};
                lb_data <= dq_in;
                received <= received + 8'd1;
                if (received + 8'd1 == words) fetching <= 1'b0;
            end
            2'd2: begin
                chunk[c_in[3:0]] <= dq_in;
                c_in <= c_in + 5'd1;
            end
            2'd3: begin
                cr_data <= dq_in;
                ca_toggle <= !ca_toggle;
            end
            default: ;
            endcase
        end
        if (rd_ev) begin
            fetching <= rd_words != 8'd0;
            line <= rd_line;
            bank <= rd_bank;
            words <= rd_words;
            issued <= 8'd0;
            received <= 8'd0;
        end

        if (ready && refresh_count != REFRESH_CYCLES)
            refresh_count <= refresh_count + 10'd1;
        if (wait_count != 5'd0) wait_count <= wait_count - 5'd1;

        case (state)
        S_POWER:
            if (init_count == INIT_CYCLES - 1) begin
                command <= PRE; sdram_ba <= 2'd0;
                wait_count <= 5'd2; state <= S_PRE;
            end else
                init_count <= init_count + 14'd1;
        S_PRE: if (wait_count == 0) begin command <= REF; wait_count <= 5'd5; state <= S_REF1; end
        S_REF1: if (wait_count == 0) begin command <= REF; wait_count <= 5'd5; state <= S_REF2; end
        S_REF2: if (wait_count == 0) begin
            command <= MODE;
            sdram_ba <= 2'd0; wait_count <= 5'd2; state <= S_MODE;
        end
        S_MODE: if (wait_count == 0) begin ready <= 1'b1; state <= S_IDLE; end

        S_IDLE: begin
            sdram_dqm <= 4'h0;
            if (sweeping == 1'b0 && sweep_due) begin
                sweeping <= 1'b1; sweep_due <= 1'b0; sw_row <= 10'd0; sw_chunk <= 4'd0;
            end
            if (refresh_count == REFRESH_CYCLES) begin
                command <= REF; refresh_count <= 10'd0;
                wait_count <= 5'd4; state <= S_REF;
            end else if (cr_pend) begin
                cr_pend <= 1'b0;
                command <= ACT; sdram_ba <= 2'd1;
                wait_count <= 5'd1; state <= S_CR_ACT;
            end else if (f_rp_g != wp_g_s2) begin
                job <= f_front;
                f_rp <= f_rp + 5'd1;
                command <= ACT; sdram_ba <= 2'd0;
                wait_count <= 5'd1; state <= S_W_ACT;
            end else if (read_turn) begin
                command <= ACT; sdram_ba <= 2'd0;
                wait_count <= 5'd1; state <= S_R_ACT;
            end else if (cw_pend) begin
                cw_pend <= 1'b0;
                command <= ACT; sdram_ba <= 2'd1;
                wait_count <= 5'd1; state <= S_CW_ACT;
            end else if (sweeping) begin
                command <= ACT; sdram_ba <= 2'd0;
                wait_count <= 5'd1; state <= S_SR_ACT;
            end
        end

        // ---- a beam pixel ----
        S_W_ACT: if (wait_count == 0) begin
            command <= WR;
            lane = job_col[1:0];
            // the lane (and the next one, for a thick line) is written
            sdram_dqm <= ~((4'b0001 << lane) | ((job_thick && lane != 2'd3) ? (4'b0010 << lane) : 4'b0000));
            wait_count <= 5'd2; state <= S_W_END;
        end
        S_W_END: begin
            sdram_dqm <= 4'h0;
            if (wait_count == 0) state <= S_IDLE;
        end

        // ---- the screen's line, 16 words a burst ----
        S_R_ACT: if (wait_count == 0) begin burst <= 5'd0; state <= S_R_BURST; end
        S_R_BURST: begin
            command <= RD;
            sdram_dqm <= 4'h0;
            pipe[0] <= 1'b1; pkind <= 2'd1;
            issued <= issued + 8'd1;
            burst <= burst + 5'd1;
            if (issued + 8'd1 == words || burst == 5'd15) begin
                wait_count <= 5'd3; state <= S_R_DRAIN;
            end
        end
        S_R_DRAIN: if (wait_count == 0) begin
            command <= PRE;
            wait_count <= 5'd1; state <= S_R_END;
        end
        S_R_END: if (wait_count == 0) state <= S_IDLE;
        S_REF: if (wait_count == 0) state <= S_IDLE;

        // ---- the CPU's cartridge word ----
        S_CR_ACT: if (wait_count == 0) begin
            command <= RD;
            sdram_dqm <= 4'h0;
            pipe[0] <= 1'b1; pkind <= 2'd3;
            wait_count <= 5'd3; state <= S_CR_WAIT;
        end
        S_CR_WAIT: if (wait_count == 0) state <= S_IDLE;

        // ---- a cartridge word from the loader ----
        S_CW_ACT: if (wait_count == 0) begin
            command <= WR;
            sdram_dqm <= 4'h0;
            cw_done <= !cw_done;
            wait_count <= 5'd2; state <= S_CW_END;
        end
        S_CW_END: if (wait_count == 0) state <= S_IDLE;

        // ---- the sweeper: read 16 words of a row, take a part off, write back ----
        S_SR_ACT: if (wait_count == 0) begin burst <= 5'd0; c_in <= 5'd0; state <= S_SR_BURST; end
        S_SR_BURST: begin
            command <= RD;
            sdram_dqm <= 4'h0;
            pipe[0] <= 1'b1; pkind <= 2'd2;
            burst <= burst + 5'd1;
            if (burst == 5'd15) begin wait_count <= 5'd4; state <= S_SR_DRAIN; end
        end
        S_SR_DRAIN: if (wait_count == 0) begin
            command <= PRE;
            wait_count <= 5'd1; state <= S_SR_PRE;
        end
        S_SR_PRE: if (wait_count == 0) begin
            command <= ACT; sdram_ba <= 2'd0;
            wait_count <= 5'd1; state <= S_SW_ACT;
        end
        S_SW_ACT: if (wait_count == 0) begin burst <= 5'd0; state <= S_SW_BURST; end
        S_SW_BURST: begin
            command <= WR;
            sdram_dqm <= 4'h0;
            burst <= burst + 5'd1;
            if (burst == 5'd15) begin wait_count <= 5'd2; state <= S_SW_END; end
        end
        S_SW_END: if (wait_count == 0) begin
            state <= S_IDLE;
            if (sw_chunk == 4'd11) begin
                sw_chunk <= 4'd0;
                if (sw_row + 10'd1 >= rows) sweeping <= 1'b0;
                else sw_row <= sw_row + 10'd1;
            end else sw_chunk <= sw_chunk + 4'd1;
        end
        default: state <= S_POWER;
        endcase

        if (reset) begin
            state <= S_POWER; init_count <= 14'd0; refresh_count <= 10'd0;
            wait_count <= 5'd0; command <= NOP; ready <= 1'b0;
            f_rp <= 5'd0; fetching <= 1'b0; pipe <= 4'd0; cw_pend <= 1'b0; cr_pend <= 1'b0;
            sweeping <= 1'b0; sweep_due <= 1'b0; sweep_timer <= 20'd0;
            lb_we <= 1'b0; sdram_dqm <= 4'hf; sdram_ba <= 2'd0;
            ca_toggle <= 1'b0; cw_done <= 1'b0;
        end
    end
endmodule
