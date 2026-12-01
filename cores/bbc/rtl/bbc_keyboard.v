// The BBC Micro keyboard, fed with USB HID usage codes from the Companion
// instead of a PS/2 keyboard. It connects to the core's "original keyboard"
// pins (generic UseOrigKeyboard), so the upstream core is not changed.
//
// The matrix positions are those of upstream src/common/keyboard.vhd (Mike
// Stirling, David Banks), combined with the Pico's USB to PS/2 table, so a USB
// key lands where the same PS/2 key did. sim/tb_keyboard.v checks every code
// against a table generated from those two sources.
//
// Differences from upstream:
//   BREAK is F11 (F12 opens the Companion's overlay and never arrives)
//   USB 0x32 (the # key of ISO keyboards) is the same key as 0x31
//   Delete is DELETE, like Backspace; keypad Enter is RETURN
//   the config key combinations are gone (the overlay does that job)
//   two keys that share a position are tracked separately
`default_nettype none
module bbc_keyboard #(
    parameter [31:0] BREAK_CLOCKS = 32'd1_000_000,    // 21 ms at 48 MHz
    parameter [31:0] SHIFT_CLOCKS = 32'd96_000_000    // 2 s
) (
    input  wire       clk,
    input  wire       reset,

    input  wire       key_strobe,
    input  wire [6:0] key_code,
    input  wire       key_pressed,
    input  wire       release_all,

    input  wire       break_hold,     // BREAK held from the menu
    input  wire       boot_disk,      // pulse: do Shift-Break
    input  wire       shift_boot,     // pulse: hold Shift (machine just started)

    // joystick played on the keys Z X : / RETURN SPACE
    input  wire [5:0] joy_keys,       // {B, A, up, down, left, right}

    // the core's keyboard connector
    input  wire       clken_1mhz,
    input  wire       autoscan_n,     // low: column comes from the CPU
    input  wire [6:0] pa,             // row (6:4) and column (3:0)
    output wire       pa7,            // selected key is down
    output wire       ca2,            // a key in rows 1-7 of the column is down
    output wire       rst_n,          // low = BREAK
    output wire       autobooting
);
    // one bit per USB key that has a position
    reg [127:0] held;
    always @(posedge clk)
        if (reset || release_all) held <= 128'd0;
        else if (key_strobe) held[key_code] <= key_pressed;

    // ---- Shift-Break, done for the user --------------------------------
    reg [31:0] break_count, shift_count;
    always @(posedge clk) begin
        if (reset) begin
            break_count <= 32'd0;
            shift_count <= 32'd0;
        end else begin
            if (break_count != 32'd0) break_count <= break_count - 32'd1;
            // Shift stays down for its full time after BREAK is let go
            else if (shift_count != 32'd0) shift_count <= shift_count - 32'd1;
            if (boot_disk) begin
                break_count <= BREAK_CLOCKS;
                shift_count <= SHIFT_CLOCKS;
            end
            if (shift_boot) shift_count <= SHIFT_CLOCKS;
        end
    end
    assign autobooting = shift_count != 32'd0;

    // USB usage F11 = 0x44
    assign rst_n = !(held[7'h44] || break_hold || break_count != 32'd0);

    // ---- the matrix: keys[column][row] ----------------------------------
    // Rows 0 of columns 2-9 are the DIP switches, all open as upstream has them.
    wire jr = joy_keys[0], jl = joy_keys[1], jd = joy_keys[2],
         ju = joy_keys[3], ja = joy_keys[4], jb = joy_keys[5];

    wire [7:0] col0, col1, col2, col3, col4, col5, col6, col7, col8, col9;
    //             row 7        row 6        row 5        row 4
    //             row 3        row 2        row 1        row 0
    assign col0 = {held[7'h29], held[7'h2b], held[7'h6a], held[7'h39],           // ESC TAB SHIFTLOCK CAPS
                   held[7'h1e], held[7'h43], held[7'h14],                        // 1 f0 Q
                   held[7'h69] | held[7'h6d] | autobooting};                     // SHIFT
    assign col1 = {held[7'h3a], held[7'h1d] | jl, held[7'h16], held[7'h04],      // f1 Z S A
                   held[7'h1f], held[7'h1a], held[7'h20],                        // 2 W 3
                   held[7'h68] | held[7'h6c]};                                   // CTRL
    assign col2 = {held[7'h3b], held[7'h2c] | jb, held[7'h06], held[7'h1b] | jr, // f2 SPACE C X
                   held[7'h07], held[7'h08], held[7'h21], 1'b0};                 // D E 4
    assign col3 = {held[7'h3c], held[7'h19], held[7'h0a], held[7'h09],           // f3 V G F
                   held[7'h15], held[7'h17], held[7'h22], 1'b0};                 // R T 5
    assign col4 = {held[7'h3e], held[7'h05], held[7'h0b], held[7'h1c],           // f5 B H Y
                   held[7'h23], held[7'h24], held[7'h3d], 1'b0};                 // 6 7 f4
    assign col5 = {held[7'h3f], held[7'h10], held[7'h11], held[7'h0d],           // f6 M N J
                   held[7'h18], held[7'h0c], held[7'h25], 1'b0};                 // U I 8
    assign col6 = {held[7'h41], held[7'h36], held[7'h0f], held[7'h0e],           // f8 , L K
                   held[7'h12], held[7'h26], held[7'h40], 1'b0};                 // O 9 f7
    assign col7 = {held[7'h42], held[7'h37], held[7'h33], held[7'h35],           // f9 . ; @
                   held[7'h13], held[7'h27], held[7'h2d], 1'b0};                 // P 0 -
    assign col8 = {held[7'h64], held[7'h38] | jd, held[7'h30], held[7'h34] | ju, // \ / ] :
                   held[7'h2f], held[7'h31] | held[7'h32], held[7'h2e], 1'b0};   // [ _ ^
    assign col9 = {held[7'h4f], held[7'h4d], held[7'h2a] | held[7'h4c],          // RIGHT COPY DELETE
                   held[7'h28] | held[7'h58] | ja,                               // RETURN
                   held[7'h52], held[7'h51], held[7'h50], 1'b0};                 // UP DOWN LEFT

    // ---- column counter and the two outputs, as upstream ----------------
    reg [3:0] col;
    always @(posedge clk)
        if (reset) col <= 4'd0;
        else if (!autoscan_n) col <= pa[3:0];
        else if (clken_1mhz) col <= col + 4'd1;

    reg [7:0] k;
    always @* case (col)
        4'd0: k = col0;
        4'd1: k = col1;
        4'd2: k = col2;
        4'd3: k = col3;
        4'd4: k = col4;
        4'd5: k = col5;
        4'd6: k = col6;
        4'd7: k = col7;
        4'd8: k = col8;
        4'd9: k = col9;
        default: k = 8'd0;        // columns 10-12 exist only on the Master
    endcase

    assign ca2 = |k[7:1];
    assign pa7 = !autoscan_n && k[pa[6:4]];
endmodule
`default_nettype wire
