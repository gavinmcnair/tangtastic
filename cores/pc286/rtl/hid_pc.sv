// Keyboard, mouse and joysticks of the 286 machine, from the companion (SPI target 1).
//
//   command 1  keyboard: a USB HID usage, bit 7 set = released. The modifiers come as
//              68h-6Fh (usage E0h-E7h). The PS/2 bytes that follow are not used.
//   command 2  mouse: buttons, x, y
//   command 3  joystick: number, directions and buttons, x, y, more buttons
//
// With pad_mouse set, the first pad is a mouse: the directions move it (faster when
// held), A and B are its buttons, Start is Escape, X a full stop and Y F5 (skip a
// scene, skip a line and the save menu in LucasArts' games).
// F11 and F12 belong to the system, so Scroll Lock held with F1 or F2 gives them.
// Pause sends the PC's six-byte sequence.
//
// Keys become PC set 1 scancodes (make and break, E0 prefix) through the table of
// tools/mkhidtable.py of the 286 project, and a held key repeats (0.5 s, then 15 a
// second) as a PC keyboard makes it. While the overlay menu is open the companion sends
// no releases for keys held at that moment, so they are released here when it opens.
//
// reset is the power-on reset; machine_reset empties the key state.
//
// Copyright (C) 2026. GPL-3.0-or-later. The report-to-scancode and repeat idea follows
// rtl/kbd_ch9350.sv of 286-on-tang-nano20k (GPL-3.0-or-later).
`timescale 1ns/1ps
module hid_pc #(
    parameter int CLK_HZ = 24_300_000,
    parameter HID_TABLE = "hid_table.hex"
) (
    input  logic       clk,
    input  logic       reset,
    input  logic       machine_reset,
    // from mcu_spi
    input  logic       data_in_strobe,
    input  logic       data_in_start,
    input  logic [7:0] data_in,
    output logic [7:0] data_out,
    input  logic       osd_open,
    input  logic       pad_mouse,
    // scancodes to the keyboard controller
    output logic       sc_valid,
    output logic [7:0] sc_data,
    input  logic       sc_ready,
    // mouse
    output logic       mouse_valid,
    output logic [2:0] mouse_btn,
    output logic [7:0] mouse_dx, mouse_dy,
    // joysticks 0 and 1
    output logic [1:0] joy_seen,
    output logic [7:0] joy0, joy1           // bit 0 right, 1 left, 2 down, 3 up, 4 A, 5 B, 6 X, 7 Y
);
    // ── the companion's messages ──
    logic [7:0] command_q, device_q, extra0_q;
    logic [3:0] state_q;
    logic [7:0] code_q;
    logic       key_in_q;                    // code_q holds a new key event
    logic [2:0] m_b_q;                       // a mouse report as it comes in
    logic [7:0] m_dx_q;
    logic       m_ready_q;                   // it is complete; m_dy_q is its last byte
    logic [7:0] m_dy_q;
    always_ff @(posedge clk) begin
        m_ready_q <= 1'b0;
        key_in_q <= 1'b0;
        if (data_in_strobe) begin
            if (data_in_start) begin
                command_q <= data_in;
                state_q <= '0;
                data_out <= 8'h00;
            end else begin
                if (state_q != 4'd15) state_q <= state_q + 4'd1;
                case (command_q)
                    8'd0: data_out <= state_q == 4'd0 ? 8'h01 : 8'h00;      // version 1.0
                    8'd1: if (state_q == 4'd0) begin code_q <= data_in; key_in_q <= 1'b1; end
                    8'd2: begin
                        if (state_q == 4'd0) m_b_q <= data_in[2:0];
                        if (state_q == 4'd1) m_dx_q <= data_in;
                        if (state_q == 4'd2) begin m_dy_q <= data_in; m_ready_q <= 1'b1; end
                    end
                    8'd3: begin
                        if (state_q == 4'd0) device_q <= data_in;
                        if (state_q == 4'd1) begin
                            if (device_q == 8'd0) begin joy0 <= data_in; joy_seen[0] <= 1'b1; end
                            if (device_q == 8'd1) begin joy1 <= data_in; joy_seen[1] <= 1'b1; end
                        end
                        if (state_q == 4'd4 && device_q == 8'd0) extra0_q <= data_in;
                    end
                    default: ;
                endcase
            end
        end
        if (reset) begin
            command_q <= 8'hFF; state_q <= '0; data_out <= 8'h00;
            joy_seen <= 2'b00; joy0 <= 8'h00; joy1 <= 8'h00; extra0_q <= 8'h00;
        end
    end

    // ── the mouse: the real one, and the first pad when it is asked to be one ──
    localparam int PAD_TICK = CLK_HZ / 60;
    logic [19:0] tick_q;
    logic [4:0]  moving_q;                   // ticks a direction has been held
    logic [2:0]  real_btn_q;
    logic [1:0]  pad_btn_sent_q;
    wire         pad_on = pad_mouse && !osd_open;
    wire [1:0]   pad_btn = pad_on ? {joy0[5], joy0[4]} : 2'b00;        // B right, A left
    wire         pad_dir = pad_on && joy0[3:0] != 4'b0000;
    wire         tick = tick_q == 0;
    wire [7:0]   step = moving_q >= 5'd24 ? 8'd6 : 8'd2;
    always_ff @(posedge clk) begin
        mouse_valid <= 1'b0;
        tick_q <= tick ? 20'(PAD_TICK - 1) : tick_q - 20'd1;
        if (tick) moving_q <= !pad_dir ? 5'd0 : moving_q == 5'd31 ? moving_q : moving_q + 5'd1;
        if (m_ready_q) begin
            real_btn_q <= m_b_q;
            mouse_valid <= 1'b1;
            mouse_btn <= m_b_q | {1'b0, pad_btn};
            mouse_dx <= m_dx_q; mouse_dy <= m_dy_q;
            pad_btn_sent_q <= pad_btn;
        end else if ((tick && pad_dir) || pad_btn != pad_btn_sent_q) begin
            mouse_valid <= 1'b1;
            mouse_btn <= real_btn_q | {1'b0, pad_btn};
            mouse_dx <= !(tick && pad_on) ? 8'd0 : joy0[0] ? step : joy0[1] ? -step : 8'd0;
            mouse_dy <= !(tick && pad_on) ? 8'd0 : joy0[2] ? step : joy0[3] ? -step : 8'd0;
            pad_btn_sent_q <= pad_btn;
        end
        if (reset) begin
            tick_q <= '0; moving_q <= '0; real_btn_q <= '0; pad_btn_sent_q <= '0;
            mouse_btn <= '0; mouse_dx <= '0; mouse_dy <= '0; mouse_valid <= 1'b0;
        end
    end

    // HID usage of the event, and whether it is one
    wire [6:0] c = code_q[6:0];
    wire       is_mod = c[6:3] == 4'b1101;                       // 68h-6Fh
    wire       known = is_mod || (c >= 7'h04 && c < 7'h68);
    // Scroll Lock + F1 / F2 = F11 / F12; the release goes with its press
    logic       scroll_q;                    // Scroll Lock is held
    logic [1:0] other_q;                     // F1 / F2 is down as F11 / F12
    wire        is_f1 = c == 7'h3A, is_f2 = c == 7'h3B;
    wire        as_f11 = is_f1 && (code_q[7] ? other_q[0] : scroll_q);
    wire        as_f12 = is_f2 && (code_q[7] ? other_q[1] : scroll_q);
    wire [7:0]  usage_in = is_mod ? {5'b11100, c[2:0]} : as_f11 ? 8'h44 : as_f12 ? 8'h45 : {1'b0, c};

    // ── events waiting to be translated: {released, usage} ──
    logic [8:0] events [0:15];
    logic [4:0] ev_wp_q, ev_rp_q;
    wire ev_empty = ev_wp_q == ev_rp_q;
    wire ev_full  = (ev_wp_q ^ ev_rp_q) == 5'b10000;
    wire [8:0] ev_head = events[ev_rp_q[3:0]];

    // ── what is held down ──
    logic [7:0] mods_q;                      // the modifiers
    logic [7:0] held_q [0:5];                // up to six other keys, 0 = free
    logic [2:0] free_slot;
    logic       have_free, in_held;
    always_comb begin
        free_slot = '0; have_free = 1'b0; in_held = 1'b0;
        for (int i = 5; i >= 0; i--) begin
            if (held_q[i] == 8'h00) begin free_slot = 3'(i); have_free = 1'b1; end
            if (held_q[i] == usage_in) in_held = 1'b1;
        end
    end

    // releasing everything when the menu opens: slots 0-7 modifiers, 8-13 held keys
    logic       osd_q;
    logic       flush_q;
    logic [3:0] flush_i_q;
    wire        flush_hit = flush_i_q < 4'd8 ? mods_q[flush_i_q[2:0]] : held_q[3'(flush_i_q - 4'd8)] != 8'h00;
    wire [7:0]  flush_usage = flush_i_q < 4'd8 ? {5'b11100, flush_i_q[2:0]} : held_q[3'(flush_i_q - 4'd8)];

    // ── repeat ──
    localparam int REP_DELAY = CLK_HZ / 2, REP_RATE = CLK_HZ / 15;
    logic [7:0]  rep_q;                      // the key that repeats, 0 = none
    logic [23:0] rep_cnt_q;
    logic        rep_due_q;

    wire push_in    = key_in_q && known && !ev_full && !osd_open;
    wire push_flush = !push_in && flush_q && flush_hit && !ev_full;
    wire push_rep   = !push_in && !flush_q && rep_due_q && rep_q != 8'h00 && ev_empty && !sc_valid;
    // the pad's keys when it is a mouse: X full stop, Y F5, Start Escape
    logic [2:0] pad_keys_q;                  // as told to the PC
    wire [2:0]  pad_keys = pad_on ? {extra0_q[3], joy0[7], joy0[6]} : 3'b000;
    wire [2:0]  pad_diff = pad_keys ^ pad_keys_q;
    wire [1:0]  pad_i = pad_diff[0] ? 2'd0 : pad_diff[1] ? 2'd1 : 2'd2;
    wire [7:0]  pad_usage = pad_i == 2'd0 ? 8'h37 : pad_i == 2'd1 ? 8'h3E : 8'h29;
    wire        push_pad  = !push_in && !push_flush && !push_rep && !flush_q && pad_diff != 3'b000 && !ev_full;
    wire        pop_ev;

    always_ff @(posedge clk) begin
        osd_q <= osd_open;
        if (push_in)         begin events[ev_wp_q[3:0]] <= {code_q[7], usage_in}; ev_wp_q <= ev_wp_q + 5'd1; end
        else if (push_flush) begin events[ev_wp_q[3:0]] <= {1'b1, flush_usage};   ev_wp_q <= ev_wp_q + 5'd1; end
        else if (push_rep)   begin events[ev_wp_q[3:0]] <= {1'b0, rep_q};         ev_wp_q <= ev_wp_q + 5'd1; end
        else if (push_pad)   begin events[ev_wp_q[3:0]] <= {!pad_keys[pad_i], pad_usage}; ev_wp_q <= ev_wp_q + 5'd1; end
        if (push_pad) pad_keys_q[pad_i] <= pad_keys[pad_i];
        if (push_in) begin
            if (c == 7'h47) scroll_q <= !code_q[7];
            if (is_f1) other_q[0] <= as_f11 && !code_q[7];
            if (is_f2) other_q[1] <= as_f12 && !code_q[7];
        end
        if (pop_ev) ev_rp_q <= ev_rp_q + 5'd1;

        // keep the record of what is down
        if (push_in) begin
            if (is_mod) mods_q[c[2:0]] <= !code_q[7];
            else if (code_q[7]) begin
                for (int i = 0; i < 6; i++) if (held_q[i] == usage_in) held_q[i] <= 8'h00;
                if (rep_q == usage_in) rep_q <= 8'h00;
            end else begin
                if (!in_held && have_free) held_q[free_slot] <= usage_in;
                rep_q <= usage_in == 8'h48 ? 8'h00 : usage_in;          // Pause does not repeat
                rep_cnt_q <= 24'(REP_DELAY); rep_due_q <= 1'b0;
            end
        end

        if (rep_q != 8'h00 && !(push_in && !is_mod && !code_q[7])) begin
            if (rep_cnt_q == 0) begin rep_due_q <= 1'b1; rep_cnt_q <= 24'(REP_RATE); end
            else rep_cnt_q <= rep_cnt_q - 24'd1;
        end
        if (push_rep) rep_due_q <= 1'b0;

        if (osd_open && !osd_q) begin flush_q <= 1'b1; flush_i_q <= '0; rep_q <= 8'h00; rep_due_q <= 1'b0; end
        else if (flush_q && !push_in && (!flush_hit || !ev_full)) begin
            if (push_flush) begin
                if (flush_i_q < 4'd8) mods_q[flush_i_q[2:0]] <= 1'b0;
                else held_q[3'(flush_i_q - 4'd8)] <= 8'h00;
            end
            if (flush_i_q == 4'd13) flush_q <= 1'b0;
            flush_i_q <= flush_i_q + 4'd1;
        end

        if (reset || machine_reset) begin
            ev_wp_q <= '0; ev_rp_q <= '0; mods_q <= '0; rep_q <= '0; rep_due_q <= 1'b0; flush_q <= 1'b0;
            pad_keys_q <= '0; scroll_q <= 1'b0; other_q <= '0;
            for (int i = 0; i < 6; i++) held_q[i] <= 8'h00;
        end
    end

    // ── usage -> scancode bytes ──
    logic [7:0] table_rom [0:255];
    initial $readmemh(HID_TABLE, table_rom);
    logic [7:0] tbl_q;
    always_ff @(posedge clk) tbl_q <= table_rom[ev_head[7:0]];

    logic [7:0] fifo [0:15];
    logic [4:0] wp_q, rp_q;
    wire fifo_room2 = (wp_q - rp_q) <= 5'd14;
    assign sc_valid = wp_q != rp_q;
    assign sc_data  = fifo[rp_q[3:0]];

    // Pause is one press that sends E1 1D 45 E1 9D C5, and no release
    wire is_pause = ev_head[7:0] == 8'h48 && !ev_head[8];
    logic [2:0] seq_q;
    logic [7:0] seq_byte;
    always_comb case (seq_q)
        3'd0, 3'd3: seq_byte = 8'hE1;
        3'd1: seq_byte = 8'h1D;
        3'd2: seq_byte = 8'h45;
        3'd4: seq_byte = 8'h9D;
        default: seq_byte = 8'hC5;
    endcase

    typedef enum logic [2:0] { T_IDLE, T_READ, T_FIRST, T_CODE, T_PAUSE } t_t;
    t_t t_q;
    assign pop_ev = t_q == T_CODE || (t_q == T_PAUSE && seq_q == 3'd5);
    wire put_prefix = t_q == T_FIRST && tbl_q[6:0] != 0 && tbl_q[7] && fifo_room2;
    wire put_code   = t_q == T_CODE && tbl_q[6:0] != 0;
    wire put_seq    = t_q == T_PAUSE;
    always_ff @(posedge clk) begin
        if (put_prefix || put_code || put_seq) begin
            fifo[wp_q[3:0]] <= put_seq ? seq_byte : put_prefix ? 8'hE0 : {ev_head[8], tbl_q[6:0]};
            wp_q <= wp_q + 5'd1;
        end
        if (sc_valid && sc_ready) rp_q <= rp_q + 5'd1;
        case (t_q)
            // a key needs room for two bytes, Pause for six
            T_IDLE:  if (!ev_empty && (is_pause ? (wp_q - rp_q) <= 5'd10 : fifo_room2)) t_q <= T_READ;
            T_READ:  begin                      // the table has been read
                         seq_q <= '0;
                         if (is_pause) t_q <= T_PAUSE; else t_q <= T_FIRST;
                     end
            T_FIRST: t_q <= T_CODE;             // the prefix, if any, has gone in
            T_CODE:  t_q <= T_IDLE;
            default: begin seq_q <= seq_q + 3'd1; if (seq_q == 3'd5) t_q <= T_IDLE; end
        endcase
        if (reset || machine_reset) begin t_q <= T_IDLE; wp_q <= '0; rp_q <= '0; seq_q <= '0; end
    end
endmodule
