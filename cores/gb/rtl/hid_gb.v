// The companion's input target (SPI target 1) for the Game Boy core: every USB
// gamepad and the USB keyboard drive the one set of Game Boy buttons.
//
// Written for this project, after loader/rtl/hid_loader.v and the Pico's
// hid.c / ps2helper.c.
//
//   command 0  status: replies version 1.0
//   command 1  key: bit 7 set = released, bits 6:0 = USB HID usage code
//              (modifier n is sent as 0x68 + n); further bytes are ignored
//   command 3  joystick: device, buttons {Y, X, B, A, up, down, left, right},
//              analog x, analog y, extra {.., start, select, R, L}
//
// The Pico sends nothing here while its menu is open (hid.c), so a button
// released then would stay pressed for good: while the menu is open everything
// counts as released.
//
// Gamepad, positions as on an SNES pad: Game Boy A = pad B or Y,
// Game Boy B = pad A or X (swap_ab exchanges them).
// Keyboard: cursor keys; X = A, Z = B, Enter = Start,
// right Shift, Backspace or Space = Select.
module hid_gb #(
    parameter [31:0] HOLD_CYCLES = 32'd33750000   // Select+Start held 1 s
) (
    input  wire       clk,
    input  wire       reset,
    input  wire       data_in_strobe,
    input  wire       data_in_start,
    input  wire [7:0] data_in,
    output reg  [7:0] data_out,

    input  wire       menu_open,      // the Companion's overlay is shown
    input  wire       swap_ab,
    input  wire       pad_menu_en,    // Select+Start held opens the menu
    output wire [7:0] gb_buttons,     // {start, select, B, A, down, up, left, right}
    output reg        menu_combo      // held while the combination is held long enough
);
    reg [7:0] command;
    reg [3:0] state;
    reg [7:0] device;
    reg [7:0] joy [0:7];
    reg [3:0] extra [0:7];

    reg k_right, k_left, k_down, k_up, k_a, k_b, k_start, k_rshift, k_back, k_space;

    wire pressed = !data_in[7];

    integer i;
    always @(posedge clk) begin
        if (reset) begin
            command <= 8'hff;
            state <= 4'd0;
            device <= 8'hff;
            data_out <= 8'h00;
            for (i = 0; i < 8; i = i + 1) begin
                joy[i] <= 8'd0;
                extra[i] <= 4'd0;
            end
            {k_right, k_left, k_down, k_up} <= 4'd0;
            {k_a, k_b, k_start, k_rshift, k_back, k_space} <= 6'd0;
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
                            7'h4f: k_right  <= pressed;
                            7'h50: k_left   <= pressed;
                            7'h51: k_down   <= pressed;
                            7'h52: k_up     <= pressed;
                            7'h1b: k_a      <= pressed;   // X
                            7'h1d: k_b      <= pressed;   // Z
                            7'h28: k_start  <= pressed;   // Enter
                            7'h6d: k_rshift <= pressed;   // modifier 5
                            7'h2a: k_back   <= pressed;   // Backspace
                            7'h2c: k_space  <= pressed;
                            default: ;
                        endcase
                    8'd3: begin
                        if (state == 4'd0) device <= data_in;
                        if (device < 8'd8) begin
                            if (state == 4'd1) joy[device[2:0]] <= data_in;
                            if (state == 4'd4) extra[device[2:0]] <= data_in[3:0];
                        end
                    end
                    default: ;
                endcase
            end
        end

        // (last, so that it wins over a report arriving now)
        if (menu_open) begin
            for (i = 0; i < 8; i = i + 1) begin
                joy[i] <= 8'd0;
                extra[i] <= 4'd0;
            end
            {k_right, k_left, k_down, k_up} <= 4'd0;
            {k_a, k_b, k_start, k_rshift, k_back, k_space} <= 6'd0;
        end
    end

    wire [7:0] pads = joy[0] | joy[1] | joy[2] | joy[3] |
                      joy[4] | joy[5] | joy[6] | joy[7];
    wire [3:0] more = extra[0] | extra[1] | extra[2] | extra[3] |
                      extra[4] | extra[5] | extra[6] | extra[7];

    wire pad_a = pads[5] | pads[7];
    wire pad_b = pads[4] | pads[6];
    wire raw_a = pad_a | k_a;
    wire raw_b = pad_b | k_b;

    wire right = pads[0] | k_right;
    wire left  = pads[1] | k_left;
    wire down  = pads[2] | k_down;
    wire up    = pads[3] | k_up;
    wire select = more[2] | k_rshift | k_back | k_space;
    wire start  = more[3] | k_start;

    // a real d-pad cannot report opposite directions at once; some games break
    assign gb_buttons = {start, select,
                         swap_ab ? raw_a : raw_b, swap_ab ? raw_b : raw_a,
                         down & !up, up & !down, left & !right, right & !left};

    wire combo = pad_menu_en && more[2] && more[3];
    reg [31:0] held;
    always @(posedge clk) begin
        if (reset || !combo) begin
            held <= 32'd0;
            menu_combo <= 1'b0;
        end else if (held != HOLD_CYCLES)
            held <= held + 32'd1;
        else
            menu_combo <= 1'b1;
    end
endmodule
