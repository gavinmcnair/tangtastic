// A stand-in for the Sinclair QL's second processor (the 8049 "IPC") written in
// logic, so that the machine works without any copyrighted firmware.
// SPDX-License-Identifier: GPL-3.0-or-later
//
// Written for this project from the link protocol as documented in the sources
// of Minerva (GPL-2.0, Laurence Reeves): inc/ipcmd, ip/int.asm, mt/ipcom.asm
// and tb/english/kbenc.asm. No Sinclair or Hermes firmware was read.
//
// Link: the ZX8302 holds comdata high when idle. A write by the 68000 loads a
// start bit (0), the data bit and ones. For each bit this module sees comdata
// low, pulses comctrl (the data bit appears on comdata), takes the bit or
// drives its reply bit, and pulses comctrl again, which makes the ZX8302 latch
// comdata for the 68000 and clear its busy flag. All values go msb first.
//
// Done: status (1), keyboard queue with modifiers and the "still held" flag
// (8), key row (9), sound (10, 11), serial reads answered as empty (6, 7),
// random (14), test (15); open/close and baud are accepted and ignored.
// Not done: serial ports, the sound's random and fuzz effects, level 7 from the
// keyboard. Sound timing is from the usual figures, not measured.
module ql_ipc_builtin #(
    parameter integer CLOCK_HZ = 48_000_000,
    // sound: one pitch step is half a period of (pitch + 11) of these
    parameter integer PITCH_TICK = 2097,
    // one unit of duration and step interval (72 us)
    parameter integer TIME_TICK = 3456,
    // clocks between two keyboard scans
    parameter integer SCAN_TICKS = 240_000
) (
    input  wire        clk,
    input  wire        reset,
    input  wire        comdata_in,        // from the ZX8302
    input  wire [63:0] keyboard_matrix,   // bit row*8+column, 1 = pressed
    output reg         comctrl,           // idle high
    output reg         comdata_out,       // idle high (wired AND)
    output wire        audio,
    output wire [1:0]  ipl
);
    assign ipl = 2'b11;                    // no interrupt requests

    // ---- link, one bit at a time ----
    localparam [3:0] L_INIT = 4'd0, L_INIT_GAP = 4'd1, L_IDLE = 4'd2,
                     L_PULSE1 = 4'd3, L_SETTLE = 4'd4, L_DRIVE = 4'd5,
                     L_PULSE2 = 4'd6, L_RELEASE = 4'd7, L_DONE = 4'd8;
    localparam [4:0] PHASE = 5'd15;

    reg [3:0] link;
    reg [4:0] wait_count;
    reg [2:0] init_pulses;
    reg       rx_bit;
    reg       bit_done;                    // one clock: a bit has been moved

    // ---- commands ----
    localparam [2:0] C_COMMAND = 3'd0, C_RECEIVE = 3'd1, C_SEND = 3'd2,
                     C_KEYS = 3'd3;
    reg [2:0]  phase;
    reg [3:0]  command;
    reg [63:0] rx_shift;
    reg [6:0]  rx_left;
    reg [15:0] tx_shift;                   // next bit at the top
    reg [4:0]  tx_left;
    reg [2:0]  keys_left;                  // key entries still to be sent

    wire sending = phase == C_SEND || phase == C_KEYS;

    // ---- keyboard ----
    reg [63:0] key_seen;
    reg [5:0]  scan_index;
    reg        scanning;
    reg [17:0] scan_timer;
    reg [9:0]  queue [0:7];                // {lost, shift, ctrl, alt, code}
    reg [2:0]  q_head, q_tail;
    reg [3:0]  q_count;
    reg [5:0]  last_key;                   // matrix index of the newest entry
    reg        last_key_valid;
    reg        q_push, q_pop, q_flush;

    wire last_held = last_key_valid && keyboard_matrix[last_key];
    wire modifier_index = (scan_index == 6'd56) || (scan_index == 6'd57) ||
                          (scan_index == 6'd58);
    wire key_now = keyboard_matrix[scan_index];
    // the QL's key number: row counted from 7 downwards, then the column
    wire [5:0] scan_code = {~scan_index[5:3], scan_index[2:0]};
    wire [2:0] sca = {keyboard_matrix[56], keyboard_matrix[57],
                      keyboard_matrix[58]};
    wire q_full = q_count >= 4'd7;
    wire [9:0] q_front = queue[q_head];

    always @(posedge clk) begin
        q_push <= 1'b0;
        if (reset) begin
            key_seen <= 64'd0;
            scan_index <= 6'd0;
            scanning <= 1'b0;
            scan_timer <= 18'd0;
            q_head <= 3'd0;
            q_tail <= 3'd0;
            q_count <= 4'd0;
            last_key <= 6'd0;
            last_key_valid <= 1'b0;
        end else begin
            if (!scanning) begin
                if (scan_timer == SCAN_TICKS - 1) begin
                    scan_timer <= 18'd0;
                    scan_index <= 6'd0;
                    scanning <= 1'b1;
                end else begin
                    scan_timer <= scan_timer + 18'd1;
                end
            end else begin
                key_seen[scan_index] <= key_now;
                if (key_now && !key_seen[scan_index] && !modifier_index) begin
                    if (!q_full) begin
                        queue[q_tail] <= {1'b0, sca, scan_code};
                        q_tail <= q_tail + 3'd1;
                        last_key <= scan_index;
                        last_key_valid <= 1'b1;
                        q_push <= 1'b1;
                    end else begin
                        queue[q_tail - 3'd1][9] <= 1'b1;   // keys were lost
                    end
                end
                scan_index <= scan_index + 6'd1;
                if (scan_index == 6'd63)
                    scanning <= 1'b0;
            end

            if (q_pop)
                q_head <= q_head + 3'd1;
            q_count <= q_count + {3'd0, q_push} - {3'd0, q_pop};

            if (q_flush) begin
                q_head <= q_tail;
                q_count <= 4'd0;
                last_key_valid <= 1'b0;
            end
        end
    end

    // q_count lags a push by a clock; commands are far slower than that
    wire kb_pending = (q_count != 4'd0) || last_held;
    wire [2:0] report_count = q_count > 4'd7 ? 3'd7 : q_count[2:0];

    // ---- sound ----
    reg        sound_on;
    reg        sound_out;
    reg [7:0]  pitch, pitch_low, pitch_high;
    reg [15:0] interval, duration, interval_count, duration_count;
    reg signed [3:0] step;
    reg [11:0] pitch_prescale;
    reg [8:0]  pitch_count;
    reg [11:0] time_prescale;
    reg        sound_start, sound_stop;

    assign audio = sound_on && sound_out;

    // parameters as received, first bit at the top of rx_shift
    wire [7:0]  p_pitch1 = rx_shift[63:56];
    wire [7:0]  p_pitch2 = rx_shift[55:48];
    wire [15:0] p_interval = {rx_shift[39:32], rx_shift[47:40]};  // low first
    wire [15:0] p_duration = {rx_shift[23:16], rx_shift[31:24]};
    wire [3:0]  p_step = rx_shift[15:12];

    wire signed [9:0] pitch_next = $signed({2'b00, pitch}) +
                                   $signed({{6{step[3]}}, step});
    wire pitch_leaves = pitch_next < $signed({2'b00, pitch_low}) ||
                        pitch_next > $signed({2'b00, pitch_high});

    always @(posedge clk) begin
        if (reset) begin
            sound_on <= 1'b0;
            sound_out <= 1'b0;
            pitch <= 8'd0;
            pitch_low <= 8'd0;
            pitch_high <= 8'd0;
            interval <= 16'd0;
            duration <= 16'd0;
            interval_count <= 16'd0;
            duration_count <= 16'd0;
            step <= 4'sd0;
            pitch_prescale <= 12'd0;
            pitch_count <= 9'd0;
            time_prescale <= 12'd0;
        end else begin
            if (sound_on) begin
                if (pitch_prescale == PITCH_TICK - 1) begin
                    pitch_prescale <= 12'd0;
                    if (pitch_count >= {1'b0, pitch} + 9'd10) begin
                        pitch_count <= 9'd0;
                        sound_out <= ~sound_out;
                    end else begin
                        pitch_count <= pitch_count + 9'd1;
                    end
                end else begin
                    pitch_prescale <= pitch_prescale + 12'd1;
                end

                if (time_prescale == TIME_TICK - 1) begin
                    time_prescale <= 12'd0;
                    if (duration != 16'd0) begin
                        if (duration_count + 16'd1 >= duration)
                            sound_on <= 1'b0;
                        duration_count <= duration_count + 16'd1;
                    end
                    if (interval != 16'd0 && step != 4'sd0 &&
                        pitch_low != pitch_high) begin
                        if (interval_count + 16'd1 >= interval) begin
                            interval_count <= 16'd0;
                            if (pitch_leaves)
                                step <= -step;          // turn round
                            else
                                pitch <= pitch_next[7:0];
                        end else begin
                            interval_count <= interval_count + 16'd1;
                        end
                    end
                end else begin
                    time_prescale <= time_prescale + 12'd1;
                end
            end

            if (sound_start) begin
                sound_on <= 1'b1;
                sound_out <= 1'b0;
                pitch <= p_pitch1;
                pitch_low <= p_pitch1 < p_pitch2 ? p_pitch1 : p_pitch2;
                pitch_high <= p_pitch1 < p_pitch2 ? p_pitch2 : p_pitch1;
                interval <= p_interval;
                duration <= p_duration;
                step <= p_step;
                interval_count <= 16'd0;
                duration_count <= 16'd0;
                pitch_prescale <= 12'd0;
                pitch_count <= 9'd0;
                time_prescale <= 12'd0;
            end
            if (sound_stop)
                sound_on <= 1'b0;
        end
    end

    reg [15:0] random = 16'h1d37;
    always @(posedge clk)
        random <= {random[14:0],
                   random[15] ^ random[13] ^ random[12] ^ random[10]};

    // ---- link and command engine ----
    wire [3:0] command_in = {rx_shift[2:0], rx_bit};
    wire [7:0] row_select = keyboard_matrix[{rx_shift[1:0], rx_bit, 3'b000}
                                            +: 8];
    wire [7:0] status_byte = {1'b0, 1'b0, 2'b00, last_held, 1'b0,
                              sound_on, kb_pending};
    reg  start_after;                      // sound starts once rx_shift is full
    reg  [3:0] rx_count4;

    always @(posedge clk) begin
        bit_done <= 1'b0;
        q_pop <= 1'b0;
        q_flush <= 1'b0;
        sound_start <= 1'b0;
        sound_stop <= 1'b0;

        if (reset) begin
            link <= L_INIT;
            wait_count <= 5'd0;
            init_pulses <= 3'd0;
            comctrl <= 1'b1;
            comdata_out <= 1'b1;
            rx_bit <= 1'b0;
            phase <= C_COMMAND;
            command <= 4'd0;
            rx_shift <= 64'd0;
            rx_left <= 7'd4;
            tx_shift <= 16'd0;
            tx_left <= 5'd0;
            keys_left <= 3'd0;
            start_after <= 1'b0;
        end else begin
            if (start_after) begin
                start_after <= 1'b0;
                sound_start <= 1'b1;
            end

            if (wait_count != 5'd0) begin
                wait_count <= wait_count - 5'd1;
            end else begin
                case (link)
                    // The ZX8302 comes out of reset with zeros in its shift
                    // register; clock them out so that comdata rests high.
                    L_INIT: begin
                        comctrl <= 1'b0;
                        wait_count <= PHASE;
                        link <= L_INIT_GAP;
                    end
                    L_INIT_GAP: begin
                        comctrl <= 1'b1;
                        wait_count <= PHASE;
                        if (init_pulses == 3'd4) begin
                            link <= L_IDLE;
                        end else begin
                            init_pulses <= init_pulses + 3'd1;
                            link <= L_INIT;
                        end
                    end
                    L_IDLE: if (!comdata_in) begin
                        comctrl <= 1'b0;
                        wait_count <= PHASE;
                        link <= L_PULSE1;
                    end
                    L_PULSE1: begin
                        comctrl <= 1'b1;
                        wait_count <= PHASE;
                        link <= L_SETTLE;
                    end
                    L_SETTLE: begin
                        rx_bit <= comdata_in;
                        comdata_out <= sending ? tx_shift[15] : 1'b1;
                        wait_count <= PHASE;
                        link <= L_DRIVE;
                    end
                    L_DRIVE: begin
                        comctrl <= 1'b0;
                        wait_count <= PHASE;
                        link <= L_PULSE2;
                    end
                    L_PULSE2: begin
                        comctrl <= 1'b1;
                        wait_count <= 5'd3;
                        link <= L_RELEASE;
                    end
                    L_RELEASE: begin
                        comdata_out <= 1'b1;
                        bit_done <= 1'b1;
                        wait_count <= 5'd1;
                        link <= L_DONE;
                    end
                    default: link <= L_IDLE;
                endcase
            end

            if (bit_done) begin
                case (phase)
                    C_COMMAND: begin
                        rx_shift <= {rx_shift[62:0], rx_bit};
                        if (rx_left != 7'd1) begin
                            rx_left <= rx_left - 7'd1;
                        end else begin
                            command <= command_in;
                            rx_left <= 7'd4;
                            case (command_in)
                                4'h0: begin
                                    sound_stop <= 1'b1;
                                    q_flush <= 1'b1;
                                end
                                4'h1: begin
                                    tx_shift <= {status_byte, 8'h00};
                                    tx_left <= 5'd8;
                                    phase <= C_SEND;
                                end
                                4'h6, 4'h7: begin       // serial: nothing
                                    tx_shift <= 16'h0000;
                                    tx_left <= 5'd8;
                                    phase <= C_SEND;
                                end
                                4'h8: begin
                                    tx_shift <= {last_held, report_count,
                                                 12'h000};
                                    tx_left <= 5'd4;
                                    keys_left <= report_count;
                                    phase <= C_KEYS;
                                end
                                4'h9, 4'hc, 4'hd: phase <= C_RECEIVE;
                                4'ha: begin
                                    rx_left <= 7'd64;
                                    phase <= C_RECEIVE;
                                end
                                4'hb: sound_stop <= 1'b1;
                                4'he: begin
                                    tx_shift <= random;
                                    tx_left <= 5'd16;
                                    phase <= C_SEND;
                                end
                                4'hf: begin
                                    rx_left <= 7'd8;
                                    phase <= C_RECEIVE;
                                end
                                default: ;              // 2..5: serial open
                            endcase
                        end
                    end

                    C_RECEIVE: begin
                        rx_shift <= {rx_shift[62:0], rx_bit};
                        if (rx_left != 7'd1) begin
                            rx_left <= rx_left - 7'd1;
                        end else begin
                            rx_left <= 7'd4;
                            phase <= C_COMMAND;
                            if (command == 4'h9) begin
                                tx_shift <= {row_select, 8'h00};
                                tx_left <= 5'd8;
                                phase <= C_SEND;
                            end else if (command == 4'ha) begin
                                start_after <= 1'b1;
                            end else if (command == 4'hf) begin
                                tx_shift <= {rx_shift[6:0], rx_bit, 8'h00};
                                tx_left <= 5'd8;
                                phase <= C_SEND;
                            end
                        end
                    end

                    C_SEND: begin
                        tx_shift <= {tx_shift[14:0], 1'b0};
                        tx_left <= tx_left - 5'd1;
                        if (tx_left == 5'd1)
                            phase <= C_COMMAND;
                    end

                    default: begin                      // C_KEYS
                        tx_shift <= {tx_shift[14:0], 1'b0};
                        tx_left <= tx_left - 5'd1;
                        if (tx_left == 5'd1) begin
                            if (keys_left == 3'd0) begin
                                phase <= C_COMMAND;
                            end else begin
                                // a modifier nibble and the key number byte
                                tx_shift <= {q_front[9:6], 2'b00, q_front[5:0],
                                             4'h0};
                                tx_left <= 5'd12;
                                keys_left <= keys_left - 3'd1;
                                q_pop <= 1'b1;
                            end
                        end
                    end
                endcase
            end
        end
    end

endmodule
