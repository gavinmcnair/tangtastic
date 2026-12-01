// The overlay menu (SPI target 2) over the 640x480 picture. The companion draws into
// a 128x64 one-bit buffer in the layout of u8g2 displays (tiles of 8 bytes, a byte is
// a column of 8 pixels); it is shown twice the size in the middle of the screen.
// The buffer is written on the system clock and read on the pixel clock.
//
//   command 1: show (1) or hide (0)
//   command 2: first byte the tile, then pixel bytes
//
// Copyright (C) 2026. GPL-3.0-or-later. Command set, buffer layout and colours follow
// MiSTeryNano's osd_u8g2.v; this one places itself from the pixel position and has two
// clocks.
`timescale 1ns/1ps
module osd_pc (
    input  logic       clk,
    input  logic       reset,
    input  logic       data_in_strobe,
    input  logic       data_in_start,
    input  logic [7:0] data_in,
    output logic       enabled,              // system clock
    // picture, pixel clock: rgb_in is the pixel at cx, cy
    input  logic        clk_pix,
    input  logic [9:0]  cx, cy,
    input  logic [23:0] rgb_in,
    output logic [23:0] rgb_out
);
    logic [7:0] buffer [0:1023];
    logic [9:0] waddr;
    logic [7:0] command;
    logic       first;
    wire        we = data_in_strobe && !data_in_start && command == 8'd2 && !first;
    always_ff @(posedge clk) begin
        if (data_in_strobe) begin
            if (data_in_start) begin
                command <= data_in; first <= 1'b1;
            end else begin
                first <= 1'b0;
                if (command == 8'd1 && first) enabled <= data_in[0];
                if (command == 8'd2) begin
                    if (first) waddr <= {data_in[6:0], 3'b000};
                    else waddr <= waddr + 10'd1;
                end
            end
        end
        if (we) buffer[waddr] <= data_in;
        if (reset) begin enabled <= 1'b0; command <= 8'hFF; first <= 1'b0; waddr <= '0; end
    end

    // the window: 256x128 at (192,176), a border of 4 and a shadow of 8 pixels
    localparam int X0 = 192, Y0 = 176, W = 256, H = 128, B = 4, S = 8;
    logic [1:0] on_s;
    always_ff @(posedge clk_pix) on_s <= {on_s[0], enabled};

    // the byte is read a clock before its pixel
    wire [9:0] ax = cx + 10'd1 - 10'(X0);
    wire [9:0] ay = cy - 10'(Y0);
    logic [7:0] column;
    always_ff @(posedge clk_pix) column <= buffer[{ay[6:4], ax[7:1]}];

    wire text   = cx >= 10'(X0) && cx < 10'(X0 + W) && cy >= 10'(Y0) && cy < 10'(Y0 + H);
    wire window = cx >= 10'(X0 - B) && cx < 10'(X0 + W + B) && cy >= 10'(Y0 - B) && cy < 10'(Y0 + H + B);
    wire shadow = cx >= 10'(X0 - B + S) && cx < 10'(X0 + W + B + S) &&
                  cy >= 10'(Y0 - B + S) && cy < 10'(Y0 + H + B + S);
    wire dot    = text && column[ay[3:1]];

    wire [23:0] dim  = {1'b0, rgb_in[23:17], 1'b0, rgb_in[15:9], 1'b0, rgb_in[7:1]};
    wire [23:0] back = {3'b0, rgb_in[23:19], 3'b010, rgb_in[15:11], 3'b0, rgb_in[7:3]};
    assign rgb_out = !on_s[1] ? rgb_in
                   : window ? (dot ? 24'hFFFFFF : back)
                   : shadow ? dim : rgb_in;
endmodule
