// SPDX-License-Identifier: GPL-3.0-or-later
//
// The companion's input target (SPI target 1) for the PC Engine core. Written
// for this project.
//
//   command 0  status: replies version 1.0
//   command 1  key: bit 7 set = released, bits 6:0 = USB HID usage code
//              (modifiers are sent as 0x68 + modifier bit number); further
//              bytes are the same key again and are ignored
//   command 3  joystick: device, buttons, analogue x, analogue y, extra
//              buttons. buttons: 0 right, 1 left, 2 down, 3 up, 4 A, 5 B,
//              6 X, 7 Y. extra: bit 0 L, 1 R, 2 Back/Select, 3 Start
//   command 4  local joystick port: none, replies 0
//
// Players: up to eight pads report. A pad counts from the first time any of
// its buttons is pressed; the counting pad with the lowest number is player
// one and the next is player two. So a single pad is player one whatever
// number it was given. A new game and the menu's Reset start the counting
// again, so that a pad which has since been put away does not keep its place.
//
// pad bits:   0 up, 1 right, 2 down, 3 left, 4 I, 5 II, 6 Select, 7 Run
//             8 III, 9 IV, 10 V, 11 VI
// Pad mapping: A = I, B = II, X = III, Y = IV, L = V, R = VI,
//             Back = Select, Start = Run.
// Keyboard (player one): cursor keys; X, Space or Ctrl = I; Z or Alt = II;
//             Enter = Run; Tab, Shift or Backspace = Select;
//             A, S, D, F = III, IV, V, VI.
`default_nettype none

module hid_pce (
    input  wire        clk,
    input  wire        reset,
    input  wire        release_all,   // the overlay opened: no more reports come
    input  wire        forget,        // new game or Reset: count the pads afresh
    input  wire        data_in_strobe,
    input  wire        data_in_start,
    input  wire [7:0]  data_in,
    output reg  [7:0]  data_out,
    output reg  [11:0] pad1,
    output reg  [11:0] pad2
);
    reg [7:0] command;
    reg [3:0] state;
    reg [7:0] device;
    reg [7:0] buttons;                 // the buttons byte of the report in progress

    reg [11:0] joy [0:7];
    reg [7:0]  active;                 // pads that have pressed something

    // one flag per mapped key, so that releasing one of two keys with the
    // same meaning does not release the other
    reg k_up, k_right, k_down, k_left;
    reg k_x, k_space, k_lctrl, k_rctrl;                    // I
    reg k_z, k_lalt, k_ralt;                               // II
    reg k_tab, k_lshift, k_rshift, k_bksp;                 // Select
    reg k_enter, k_kpenter;                                // Run
    reg k_a, k_s, k_d, k_f;                                // III..VI

    wire pressed = !data_in[7];

    wire [11:0] report = {
        data_in[1],        // 11 VI    (R)
        data_in[0],        // 10 V     (L)
        buttons[7],        //  9 IV    (Y)
        buttons[6],        //  8 III   (X)
        data_in[3],        //  7 Run   (Start)
        data_in[2],        //  6 Select(Back)
        buttons[5],        //  5 II    (B)
        buttons[4],        //  4 I     (A)
        buttons[1],        //  3 left
        buttons[2],        //  2 down
        buttons[0],        //  1 right
        buttons[3]         //  0 up
    };

    integer i;
    always @(posedge clk) begin
        if (reset) begin
            command <= 8'hff;
            state <= 4'd0;
            device <= 8'hff;
            buttons <= 8'd0;
            data_out <= 8'h00;
            active <= 8'd0;
            for (i = 0; i < 8; i = i + 1) joy[i] <= 12'd0;
            {k_up, k_right, k_down, k_left} <= 4'd0;
            {k_x, k_space, k_lctrl, k_rctrl} <= 4'd0;
            {k_z, k_lalt, k_ralt} <= 3'd0;
            {k_tab, k_lshift, k_rshift, k_bksp} <= 4'd0;
            {k_enter, k_kpenter} <= 2'd0;
            {k_a, k_s, k_d, k_f} <= 4'd0;
        end else if (release_all) begin
            // the Pico sends input to its menu while that is open, so a button
            // held while opening it would otherwise stay held
            for (i = 0; i < 8; i = i + 1) joy[i] <= 12'd0;
            {k_up, k_right, k_down, k_left} <= 4'd0;
            {k_x, k_space, k_lctrl, k_rctrl} <= 4'd0;
            {k_z, k_lalt, k_ralt} <= 3'd0;
            {k_tab, k_lshift, k_rshift, k_bksp} <= 4'd0;
            {k_enter, k_kpenter} <= 2'd0;
            {k_a, k_s, k_d, k_f} <= 4'd0;
            if (data_in_strobe && data_in_start) command <= 8'hff;
        end else if (data_in_strobe) begin
            if (data_in_start) begin
                command <= data_in;
                state <= 4'd0;
                data_out <= 8'h00;
            end else begin
                if (state != 4'd15) state <= state + 4'd1;
                data_out <= 8'h00;
                case (command)
                    8'd0: if (state == 4'd0) data_out <= 8'h01;
                    8'd1: if (state == 4'd0)
                        case (data_in[6:0])
                            7'h52: k_up      <= pressed;
                            7'h4f: k_right   <= pressed;
                            7'h51: k_down    <= pressed;
                            7'h50: k_left    <= pressed;
                            7'h1b: k_x       <= pressed;
                            7'h2c: k_space   <= pressed;
                            7'h68: k_lctrl   <= pressed;
                            7'h6c: k_rctrl   <= pressed;
                            7'h1d: k_z       <= pressed;
                            7'h6a: k_lalt    <= pressed;
                            7'h6e: k_ralt    <= pressed;
                            7'h2b: k_tab     <= pressed;
                            7'h69: k_lshift  <= pressed;
                            7'h6d: k_rshift  <= pressed;
                            7'h2a: k_bksp    <= pressed;
                            7'h28: k_enter   <= pressed;
                            7'h58: k_kpenter <= pressed;
                            7'h04: k_a       <= pressed;
                            7'h16: k_s       <= pressed;
                            7'h07: k_d       <= pressed;
                            7'h09: k_f       <= pressed;
                            default: ;
                        endcase
                    8'd3: begin
                        if (state == 4'd0) device <= data_in;
                        if (state == 4'd1) buttons <= data_in;
                        if (state == 4'd4 && device[7:3] == 5'd0) begin
                            joy[device[2:0]] <= report;
                            if (report != 12'd0) active[device[2:0]] <= 1'b1;
                        end
                    end
                    default: ;
                endcase
            end
        end
        if (forget) active <= 8'd0;
    end

    // lowest counting pad, and the next one
    reg [11:0] first, second;
    reg        have_first, have_second;
    integer    n;
    always @* begin
        first = 12'd0;
        second = 12'd0;
        have_first = 1'b0;
        have_second = 1'b0;
        for (n = 0; n < 8; n = n + 1)
            if (active[n]) begin
                if (!have_first) begin
                    first = joy[n];
                    have_first = 1'b1;
                end else if (!have_second) begin
                    second = joy[n];
                    have_second = 1'b1;
                end
            end
    end

    wire [11:0] keys = {
        k_f, k_d, k_s, k_a,
        k_enter | k_kpenter,
        k_tab | k_lshift | k_rshift | k_bksp,
        k_z | k_lalt | k_ralt,
        k_x | k_space | k_lctrl | k_rctrl,
        k_left, k_down, k_right, k_up
    };

    always @(posedge clk) begin
        pad1 <= first | keys;
        pad2 <= second;
    end
endmodule
`default_nettype wire
