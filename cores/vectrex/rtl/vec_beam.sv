// The Vectrex's vector generator as a model, and the turning of the beam into
// pixels. Written for this project, no code copied. It models the console's
// circuit: a DAC on VIA port A feeding sample and holds and two integrators;
// ZERO, RAMP and BLANK from VIA lines; the integrators' controls acting a
// fixed time after BLANK (see LICENCES.md for what was read while writing it).
// The picture's scale was measured against MAME's picture of the same system
// ROM (porting notes).
// SPDX-License-Identifier: GPL-3.0-only
//
// One step every `ce12` (12.15 MHz here, the original model used 12 MHz):
//   sample and hold: PB0 low lets the DAC value through to the unit PB2:PB1
//   selects: 0 Y velocity, 1 reference (offset), 2 brightness, 3 sound.
//   ZERO (CA2 low) clears the integrators. RAMP (PB7 low) lets them run:
//     x += ref - y_hold      (the vertical axis; positive moves up)
//     y -= ref - dac         (the horizontal axis; positive moves right)
//   The control signals reach the integrators 94 steps (7.7 us) after the
//   VIA changed them, BLANK (CB2) does not.
//
// The picture is COLS x ROWS pixels of one byte (brightness). 283500 x 378000
// of the beam's units are mapped onto it with a reciprocal multiplier.
// Pixels the beam stays in are merged: a pixel is reported when the beam
// leaves it, with the brightest sample plus a little for the time spent.
module vec_beam #(
    parameter integer DELAY = 94
) (
    input  wire        clk,
    input  wire        ce12,
    input  wire        reset,

    input  wire [7:0]  pa,          // VIA port A
    input  wire [7:0]  pb,          // VIA port B
    input  wire        zero_n,      // CA2
    input  wire        blank_n,     // CB2 (high: beam on)

    // settings
    input  wire        lcd,       // 1024x600 picture: 450 x 600
    input  wire [1:0]  orient,      // 0 normal, 1 upside down, 2 a quarter turn
                                    // clockwise (landscape)
    input  wire [1:0]  gain,        // 0 x1, 1 x1.5, 2 x2, 3 x3 brightness
    input  wire        thick,

    output reg  [7:0]  dac_sound,

    // a pixel to write, one clock
    output reg         px_valid,
    output reg  [9:0]  px_row,
    output reg  [9:0]  px_col,
    output reg  [7:0]  px_val,
    output reg         px_thick,

    // beam position now (for tests)
    output wire signed [20:0] pos_x,
    output wire signed [20:0] pos_y
);
    // ---- delay line for the integrator's controls ----
    reg [12:0] dl [0:127];
    reg [6:0]  wp = 7'd0;
    reg [12:0] d_out = 13'h0000;
    wire [12:0] d_in = {zero_n, pb[7], pb[2:0], pa};
    always @(posedge clk) if (ce12) begin
        dl[wp] <= d_in;
        d_out <= dl[wp - DELAY[6:0]];
        wp <= wp + 7'd1;
    end
    wire [7:0] pa_d = d_out[7:0];
    wire       sh_n = d_out[8];
    wire [1:0] mux_d = d_out[10:9];
    wire       ramp_n = d_out[11];
    wire       zero_d_n = d_out[12];

    // ---- sample and holds, integrators ----
    reg signed [8:0]  dac_y, ref_l;
    reg        [7:0]  dac_z;
    reg signed [20:0] ix, iy;                       // +-2^20
    wire signed [8:0] dac = {pa_d[7], pa_d};
    assign pos_x = ix;
    assign pos_y = iy;
    always @(posedge clk) if (ce12) begin
        if (!sh_n) case (mux_d)
            2'd0: dac_y <= dac;
            2'd1: ref_l <= dac;
            2'd2: dac_z <= pa_d;
            2'd3: dac_sound <= pa_d;
        endcase
        if (!zero_d_n) begin
            ix <= 21'sd0; iy <= 21'sd0;
        end else if (!ramp_n) begin
            ix <= ix + (ref_l - dac_y);
            iy <= iy - (ref_l - dac);
        end
        if (reset) begin
            ix <= 21'sd0; iy <= 21'sd0; dac_y <= 9'sd0; ref_l <= 9'sd0;
            dac_z <= 8'd0; dac_sound <= 8'd0;
        end
    end

    // ---- beam position to pixel ----
    localparam signed [20:0] MAXX = 21'sd189000, MAXY = 21'sd141750;
    // 2^22 / 525 and 2^22 / 630 : one pixel is 525 (or 630) units. The second is
    // rounded down so that the last unit stays inside the picture
    wire [13:0] k = lcd ? 14'd6657 : 14'd7989;
    wire [9:0]  rows = lcd ? 10'd600 : 10'd720;
    wire [9:0]  cols = lcd ? 10'd450 : 10'd540;

    reg signed [21:0] ux, uy;                       // shifted to 0 .. 2*MAX
    reg               in_range;
    reg [9:0]         r_n, c_n;
    reg               vis_n;
    reg [7:0]         b_n;
    reg               blank_p1, blank_p2;
    reg [7:0]         z_p1;
    wire [31:0]       mx = ux[20:0] * k;
    wire [31:0]       my = uy[20:0] * k;
    always @(posedge clk) if (ce12) begin
        // stage 1
        ux <= ix + MAXX;
        uy <= iy + MAXY;
        blank_p1 <= blank_n;
        z_p1 <= dac_z;
        // stage 2
        in_range <= ux >= 0 && ux < 22'sd378000 && uy >= 0 && uy < 22'sd283500;
        r_n <= mx[31:22];
        c_n <= my[31:22];
        blank_p2 <= blank_p1;
        // brightness: 7 bit value, doubled, then the gain; the sign bit blanks
        begin : bri
            reg [9:0] t;
            t = {z_p1[6:0], 1'b0};
            case (gain)
                2'd0: t = t;
                2'd1: t = t + (t >> 1);
                2'd2: t = t << 1;
                2'd3: t = t + (t << 1);
            endcase
            b_n <= t > 10'd255 ? 8'd255 : t[7:0];
            vis_n <= !z_p1[7] && z_p1[6:0] != 7'd0;
        end
    end
    // stage 3: pick the orientation
    wire on = in_range && blank_p2 && vis_n;
    reg [9:0] row_o, col_o;
    always @* begin
        case (orient)
            2'd0: begin row_o = r_n; col_o = c_n; end
            2'd1: begin row_o = rows - 10'd1 - r_n; col_o = cols - 10'd1 - c_n; end
            // a quarter turn clockwise: the top goes to the right (swapping
            // row and column alone would mirror the picture)
            default: begin row_o = c_n; col_o = rows - 10'd1 - r_n; end
        endcase
    end

    // ---- merge samples in one pixel ----
    reg        h_on;
    reg [9:0]  h_row, h_col;
    reg [7:0]  h_max;
    reg [9:0]  h_n;
    always @(posedge clk) begin
        px_valid <= 1'b0;
        if (ce12) begin
            if (on && h_on && row_o == h_row && col_o == h_col) begin
                if (b_n > h_max) h_max <= b_n;
                if (h_n != 10'd1023) h_n <= h_n + 10'd1;
            end else begin
                if (h_on) begin
                    px_valid <= 1'b1;
                    px_row <= h_row; px_col <= h_col;
                    px_val <= ({1'b0, h_max} + {3'd0, h_n[9:2] > 8'd63 ? 6'd63 : h_n[7:2]}) > 9'd255 ?
                              8'd255 : h_max + {2'd0, h_n[9:2] > 8'd63 ? 6'd63 : h_n[7:2]};
                    px_thick <= thick;
                end
                h_on <= on;
                h_row <= row_o; h_col <= col_o; h_max <= b_n; h_n <= 10'd1;
            end
        end
        if (reset) begin h_on <= 1'b0; px_valid <= 1'b0; h_n <= 10'd0; h_max <= 8'd0; end
    end
endmodule
