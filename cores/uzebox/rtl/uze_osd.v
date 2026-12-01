// The Companion's on screen menu over the 720x480 picture: 128x64 pixels, one
// bit each, doubled to 256x128 and centred, with a border and a shadow.
// SPI target 2: command 1 = show / hide, command 2 = tile number then bytes
// (each byte is 8 pixels downwards), as MiSTeryNano's osd_u8g2.v. Written for
// this project: the buffer is written on the console clock and read on the
// pixel clock.
// SPDX-License-Identifier: GPL-3.0-only
module uze_osd (
    input  wire        clk,            // companion clock
    input  wire        reset,
    input  wire        data_in_strobe,
    input  wire        data_in_start,
    input  wire [7:0]  data_in,

    input  wire        clk_pixel,
    input  wire [9:0]  cx,             // the encoder's counters
    input  wire [9:0]  cy,
    input  wire [23:0] rgb_in,         // belongs to pixel cx - 1
    output wire [23:0] rgb_out
);
    localparam [9:0] X0 = (720 - 256) / 2, Y0 = (480 - 128) / 2;

    reg       enabled = 1'b0;
    reg [7:0] command;
    reg       first;
    reg [9:0] wr_addr;
    reg [7:0] buffer [0:1023];

    wire we = data_in_strobe && !data_in_start && command == 8'd2 && !first;

    always @(posedge clk) begin
        if (data_in_strobe) begin
            if (data_in_start) begin
                command <= data_in;
                first <= 1'b1;
            end else begin
                first <= 1'b0;
                if (command == 8'd1 && first) enabled <= data_in[0];
                if (command == 8'd2) begin
                    if (first) wr_addr <= {data_in[6:0], 3'b000};
                    else wr_addr <= wr_addr + 10'd1;
                end
            end
        end
        if (reset) begin
            enabled <= 1'b0;
            command <= 8'hff;
        end
    end

    always @(posedge clk)
        if (we) buffer[wr_addr] <= data_in;

    // The byte for the pixel that will be shown next (pixel cx) is read now.
    wire [9:0] nx = cx - X0;
    wire [9:0] ny = cy - Y0;
    reg  [7:0] column;
    always @(posedge clk_pixel)
        column <= buffer[{ny[6:4], nx[7:1]}];

    reg [1:0] en_s;
    always @(posedge clk_pixel) en_s <= {en_s[0], enabled};

    wire [9:0] px = cx - 10'd1;        // the pixel rgb_in belongs to
    wire text   = px >= X0 && px < X0 + 10'd256 && cy >= Y0 && cy < Y0 + 10'd128;
    wire box    = px >= X0 - 10'd4 && px < X0 + 10'd260 &&
                  cy >= Y0 - 10'd4 && cy < Y0 + 10'd132;
    wire shadow = px >= X0 + 10'd4 && px < X0 + 10'd268 &&
                  cy >= Y0 + 10'd4 && cy < Y0 + 10'd140;
    wire dot = text && column[ny[3:1]];

    wire [23:0] dim    = {1'b0, rgb_in[23:17], 1'b0, rgb_in[15:9], 1'b0, rgb_in[7:1]};
    wire [23:0] back   = {3'b000, rgb_in[23:19], 3'b010, rgb_in[15:11],
                          3'b000, rgb_in[7:3]};

    assign rgb_out = !en_s[1] ? rgb_in :
                     dot ? 24'hffffff :
                     box ? back :
                     shadow ? dim : rgb_in;
endmodule
