// SPDX-License-Identifier: GPL-2.0-or-later
// The Companion's on screen display (SPI target 2): a 128 x 64 one bit picture
// in the layout of u8g2, drawn four screen pixels to a dot over the picture.
// Written for this project after the command set of MiSTeryNano's osd_u8g2.v:
// here the bytes arrive on the machine's clock and the picture is read on the
// pixel clock, and the place on the screen is given rather than measured.
//
//   command 1  byte: bit 0 shows or hides the display
//   command 2  tile number (8 byte steps), then data bytes
module zx_osd (
    input  wire        clk,             // SPI side
    input  wire        reset,
    input  wire        data_in_strobe,
    input  wire        data_in_start,
    input  wire [7:0]  data_in,
    output reg         enabled,

    input  wire        pclk,
    input  wire [10:0] x,               // position of the pixel being prepared
    input  wire [9:0]  y,
    input  wire [10:0] left,            // top left corner of the 512 x 256 text
    input  wire [9:0]  top,
    // two pclk after x, y
    input  wire [23:0] rgb_in,
    output reg  [23:0] rgb_out
);
    reg [7:0] buffer [0:1023];

    reg [7:0] command;
    reg       first;
    reg [9:0] addr;
    wire      we = data_in_strobe && !data_in_start && command == 8'd2 && !first;

    always @(posedge clk) begin
        if (reset) begin
            enabled <= 1'b0;
            command <= 8'hff;
            first <= 1'b0;
            addr <= 10'd0;
        end else if (data_in_strobe) begin
            if (data_in_start) begin
                command <= data_in;
                first <= 1'b1;
                addr <= 10'd0;
            end else begin
                first <= 1'b0;
                if (command == 8'd1 && first) enabled <= data_in[0];
                if (command == 8'd2) begin
                    if (first) addr <= {data_in[6:0], 3'b000};
                    else addr <= addr + 10'd1;
                end
            end
        end
    end
    always @(posedge clk) if (we) buffer[addr] <= data_in;

    // ------------------------------------------------------------ video side
    reg [1:0] en_sync;
    always @(posedge pclk) en_sync <= {en_sync[0], enabled};

    // a border of 8 pixels round the text, and a shadow below and right
    wire [10:0] dx = x - left;
    wire [9:0]  dy = y - top;
    wire in_text = x >= left && x < left + 11'd512 && y >= top && y < top + 10'd256;
    wire in_box = x + 11'd8 >= left && x < left + 11'd520 &&
                  y + 10'd8 >= top && y < top + 10'd264;
    wire in_shadow = x + 11'd0 >= left + 11'd8 && x < left + 11'd536 &&
                     y >= top + 10'd8 && y < top + 10'd280;

    reg [7:0] data;
    always @(posedge pclk) data <= buffer[{dy[7:5], dx[8:2]}];

    reg       text_d, box_d, shadow_d;
    reg [2:0] bit_d;
    always @(posedge pclk) begin
        text_d <= in_text;
        box_d <= in_box;
        shadow_d <= in_shadow;
        bit_d <= dy[4:2];
    end

    wire       dot = text_d && data[bit_d];
    wire [7:0] r = rgb_in[23:16], g = rgb_in[15:8], b = rgb_in[7:0];
    always @(posedge pclk) begin
        if (!en_sync[1]) rgb_out <= rgb_in;
        else if (dot) rgb_out <= 24'hFFFFFF;
        else if (box_d) rgb_out <= {3'b000, r[7:3], 3'b010, g[7:3], 3'b000, b[7:3]};
        else if (shadow_d) rgb_out <= {1'b0, r[7:1], 1'b0, g[7:1], 1'b0, b[7:1]};
        else rgb_out <= rgb_in;
    end
endmodule
