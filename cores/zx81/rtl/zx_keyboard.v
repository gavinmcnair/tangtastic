// SPDX-License-Identifier: GPL-2.0-or-later
// USB keyboard (HID usage codes from the FPGA Companion) to the ZX81's key
// matrix. Written for this project; the MiSTer keyboard.sv is not used (it is
// a PS/2 module under a non-commercial licence). Only the ghosting equation
// follows its idea.
//
// The ZX81 matrix, row = address line A8..A15, column = data bit D0..D4:
//
//   row  D0       D1  D2  D3  D4
//    0   SHIFT    Z   X   C   V
//    1   A        S   D   F   G
//    2   Q        W   E   R   T
//    3   1        2   3   4   5
//    4   0        9   8   7   6
//    5   P        O   I   U   Y
//    6   NEWLINE  L   K   J   H
//    7   SPACE    .   M   N   B
//
// Letters, digits, space, full stop, Enter and Shift are the keys in their
// places, so every shifted ZX81 key is typed as on the real machine (Shift+P
// is the quote mark). Keys the ZX81 does not have are typed as the symbol or
// function they carry on a PC keyboard, by pressing the ZX81 combination:
//
//   ,  <        shift+.    shift+N
//   .  >        .          shift+M
//   /  ?        shift+V    shift+C
//   ;  :        shift+X    shift+Z
//   -           shift+J    (minus)
//   =  +        shift+L    shift+K
//   '  "  @     shift+P    (double quote)
//   [  ]        shift+I    shift+O     ( and )
//   \  #        shift+B    (times)
//   non-US \    shift+H    (power, **)
//   `           shift+SPACE (pound)
//   Backspace, Delete        shift+0   RUBOUT
//   cursor keys              shift+5 6 7 8
//   Home                     shift+1   EDIT
//   Tab                      shift+9   GRAPHICS
//   Alt                      shift+NEWLINE  FUNCTION
//   Escape                   SPACE     BREAK
//   Ctrl                     SHIFT
//   keypad                   digits, + - * / . and Enter
//
// F1 switches the QS character board, Alt+F11 resets (as the MiSTer core).
module zx_keyboard (
    input  wire       clk,
    input  wire       reset,        // power-on reset, not the machine's

    input  wire       key_strobe,
    input  wire [7:0] key_code,     // HID usage; modifiers are 68h..6Fh
    input  wire       key_down,

    input  wire [39:0] extra,       // keys pressed by the automatic LOAD,
    input  wire        extra_only,  // which owns the keyboard while set

    input  wire       ghosting,
    input  wire [15:0] addr,
    output wire [4:0] key_data,     // active low

    output reg        f1_pulse,
    output reg        reset_combo   // Alt+F11 held
);
    // held keys, by code 00h..6Fh, and the Shift state when each was pressed
    reg [111:0] held;
    reg [111:0] shifted;

    wire shift_now = held[8'h69] | held[8'h6D] | held[8'h68] | held[8'h6C];
    wire alt_now = held[8'h6A] | held[8'h6E];

    wire known = key_code < 8'h70;

    always @(posedge clk) begin
        if (reset) begin
            held <= 112'd0;
            shifted <= 112'd0;
            f1_pulse <= 1'b0;
        end else begin
            f1_pulse <= 1'b0;
            if (key_strobe && known) begin
                held[key_code[6:0]] <= key_down;
                if (key_down) begin
                    if (!held[key_code[6:0]])
                        shifted[key_code[6:0]] <=
                            held[8'h69] | held[8'h6D];     // Shift only
                    if (key_code == 8'h3A && !held[8'h3A]) f1_pulse <= 1'b1;
                end
            end
        end
    end

    always @(posedge clk) reset_combo <= !reset && alt_now && held[8'h44];

    // -----------------------------------------------------------------
    // The matrix is rebuilt after every key event, one code per clock (2 us).
    localparam [1:0] AS_IS = 2'd0,    // leaves Shift alone
                     NEEDS = 2'd1,    // presses Shift
                     BARS  = 2'd2;    // releases Shift

    function [5:0] pos(input [2:0] row, input [2:0] col);
        pos = {row, col};
    endfunction

    reg [6:0] scan;
    reg       m_valid;
    reg [5:0] m_key;
    reg [1:0] m_shift;
    wire      sv = shifted[scan];

    always @* begin
        m_valid = 1'b1;
        m_shift = AS_IS;
        m_key = 6'd0;
        case (scan)
            // letters
            7'h04: m_key = pos(1,0);   // A
            7'h05: m_key = pos(7,4);   // B
            7'h06: m_key = pos(0,3);   // C
            7'h07: m_key = pos(1,2);   // D
            7'h08: m_key = pos(2,2);   // E
            7'h09: m_key = pos(1,3);   // F
            7'h0A: m_key = pos(1,4);   // G
            7'h0B: m_key = pos(6,4);   // H
            7'h0C: m_key = pos(5,2);   // I
            7'h0D: m_key = pos(6,3);   // J
            7'h0E: m_key = pos(6,2);   // K
            7'h0F: m_key = pos(6,1);   // L
            7'h10: m_key = pos(7,2);   // M
            7'h11: m_key = pos(7,3);   // N
            7'h12: m_key = pos(5,1);   // O
            7'h13: m_key = pos(5,0);   // P
            7'h14: m_key = pos(2,0);   // Q
            7'h15: m_key = pos(2,3);   // R
            7'h16: m_key = pos(1,1);   // S
            7'h17: m_key = pos(2,4);   // T
            7'h18: m_key = pos(5,3);   // U
            7'h19: m_key = pos(0,4);   // V
            7'h1A: m_key = pos(2,1);   // W
            7'h1B: m_key = pos(0,2);   // X
            7'h1C: m_key = pos(5,4);   // Y
            7'h1D: m_key = pos(0,1);   // Z
            // digits, top row and keypad
            7'h1E, 7'h59: m_key = pos(3,0);
            7'h1F, 7'h5A: m_key = pos(3,1);
            7'h20, 7'h5B: m_key = pos(3,2);
            7'h21, 7'h5C: m_key = pos(3,3);
            7'h22, 7'h5D: m_key = pos(3,4);
            7'h23, 7'h5E: m_key = pos(4,4);
            7'h24, 7'h5F: m_key = pos(4,3);
            7'h25, 7'h60: m_key = pos(4,2);
            7'h26, 7'h61: m_key = pos(4,1);
            7'h27, 7'h62: m_key = pos(4,0);
            7'h28, 7'h58: m_key = pos(6,0);                          // NEWLINE
            7'h29: m_key = pos(7,0);                                 // Esc: BREAK
            7'h2C: m_key = pos(7,0);                                 // SPACE
            7'h2A, 7'h4C: begin m_key = pos(4,0); m_shift = NEEDS; end // RUBOUT
            7'h2B: begin m_key = pos(4,1); m_shift = NEEDS; end      // GRAPHICS
            7'h4A: begin m_key = pos(3,0); m_shift = NEEDS; end      // EDIT
            7'h50: begin m_key = pos(3,4); m_shift = NEEDS; end      // left
            7'h51: begin m_key = pos(4,4); m_shift = NEEDS; end      // down
            7'h52: begin m_key = pos(4,3); m_shift = NEEDS; end      // up
            7'h4F: begin m_key = pos(4,2); m_shift = NEEDS; end      // right
            7'h6A, 7'h6E: begin m_key = pos(6,0); m_shift = NEEDS; end // FUNCTION
            // punctuation
            7'h36: begin                                             // , <
                m_key = sv ? pos(7,3) : pos(7,1); m_shift = NEEDS;
            end
            7'h37: begin                                             // . >
                m_key = sv ? pos(7,2) : pos(7,1); m_shift = sv ? NEEDS : AS_IS;
            end
            7'h63: begin m_key = pos(7,1); m_shift = BARS; end       // keypad .
            7'h38: begin                                             // / ?
                m_key = sv ? pos(0,3) : pos(0,4); m_shift = NEEDS;
            end
            7'h33: begin                                             // ; :
                m_key = sv ? pos(0,1) : pos(0,2); m_shift = NEEDS;
            end
            7'h2D, 7'h56: begin m_key = pos(6,3); m_shift = NEEDS; end // -
            7'h2E: begin                                             // = +
                m_key = sv ? pos(6,2) : pos(6,1); m_shift = NEEDS;
            end
            7'h57: begin m_key = pos(6,2); m_shift = NEEDS; end      // keypad +
            7'h54: begin m_key = pos(0,4); m_shift = NEEDS; end      // keypad /
            7'h55: begin m_key = pos(7,4); m_shift = NEEDS; end      // keypad *
            7'h34: begin m_key = pos(5,0); m_shift = NEEDS; end      // quote
            7'h2F: begin m_key = pos(5,2); m_shift = NEEDS; end      // (
            7'h30: begin m_key = pos(5,1); m_shift = NEEDS; end      // )
            7'h31, 7'h32: begin m_key = pos(7,4); m_shift = NEEDS; end // *
            7'h64: begin m_key = pos(6,4); m_shift = NEEDS; end      // **
            7'h35: begin m_key = pos(7,0); m_shift = NEEDS; end      // pound
            default: m_valid = 1'b0;
        endcase
    end

    reg [39:0] build;
    reg        force_shift, bar_shift;
    reg [39:0] matrix;          // active high, bit = row*5 + column

    wire [5:0] bit_index = {3'd0, m_key[5:3]} * 6'd5 + {3'd0, m_key[2:0]};
    reg  [39:0] one_hot;
    always @* begin
        one_hot = 40'd0;
        if (m_valid && held[scan]) one_hot[bit_index] = 1'b1;
    end

    reg again;      // an event has arrived that the present pass may have missed
    reg busy_scan;

    always @(posedge clk) begin
        if (reset) begin
            scan <= 7'd0;
            build <= 40'd0;
            force_shift <= 1'b0;
            bar_shift <= 1'b0;
            matrix <= 40'd0;
            again <= 1'b0;
            busy_scan <= 1'b0;
        end else if (key_strobe) begin
            again <= 1'b1;
        end else if (!busy_scan) begin
            if (again) begin
                again <= 1'b0;
                busy_scan <= 1'b1;
            end
        end else if (scan == 7'd111) begin
            busy_scan <= 1'b0;
            matrix <= {build[39:1], force_shift | (shift_now & ~bar_shift)};
            scan <= 7'd0;
            build <= 40'd0;
            force_shift <= 1'b0;
            bar_shift <= 1'b0;
        end else begin
            scan <= scan + 7'd1;
            build <= build | one_hot;
            if (m_valid && held[scan]) begin
                if (m_shift == NEEDS) force_shift <= 1'b1;
                if (m_shift == BARS) bar_shift <= 1'b1;
            end
        end
    end

    // -----------------------------------------------------------------
    wire [39:0] pressed = extra_only ? extra : matrix | extra;

    wire [4:0] row [0:7];
    genvar i;
    generate
        for (i = 0; i < 8; i = i + 1) begin : rows
            assign row[i] = pressed[i*5 +: 5];
        end
    endgenerate

    // Ghosting: two rows with a pressed key in the same column are connected,
    // and each then shows the other's keys as well.
    wire [4:0] seen [0:7];
    generate
        for (i = 0; i < 8; i = i + 1) begin : ghost
            assign seen[i] = row[i] | (ghosting ?
                (({5{|(row[i] & row[0])}} & row[0]) | ({5{|(row[i] & row[1])}} & row[1]) |
                 ({5{|(row[i] & row[2])}} & row[2]) | ({5{|(row[i] & row[3])}} & row[3]) |
                 ({5{|(row[i] & row[4])}} & row[4]) | ({5{|(row[i] & row[5])}} & row[5]) |
                 ({5{|(row[i] & row[6])}} & row[6]) | ({5{|(row[i] & row[7])}} & row[7]))
                : 5'd0);
        end
    endgenerate

    assign key_data = ~(({5{~addr[8]}}  & seen[0]) | ({5{~addr[9]}}  & seen[1]) |
                        ({5{~addr[10]}} & seen[2]) | ({5{~addr[11]}} & seen[3]) |
                        ({5{~addr[12]}} & seen[4]) | ({5{~addr[13]}} & seen[5]) |
                        ({5{~addr[14]}} & seen[6]) | ({5{~addr[15]}} & seen[7]));
endmodule
