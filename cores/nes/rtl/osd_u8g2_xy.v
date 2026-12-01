// The companion's overlay (SPI target 2): a 128x64 one-bit picture laid out
// like a u8g2 display, shown as a window inside the console's own picture.
// Written for this project; the command set is that of MiSTle's osd_u8g2.v and
// the pixel-coordinate interface follows MiSTle-Dev/snescore's version.
//
//   command 1  byte: bit 0 shows or hides the overlay
//   command 2  tile number, then bytes written from that tile on
//
// x/y are the position in the console picture of the pixel being drawn
// (pixel clock domain). enable and color follow one pixel clock later.
module osd_u8g2_xy #(
    parameter [7:0] X0 = 8'd64,
    parameter [7:0] Y0 = 8'd80,
    parameter [14:0] FOREGROUND = 15'b11111_11111_11111,   // BGR 5:5:5
    parameter [14:0] BACKGROUND = 15'b01110_00010_00010
) (
    input  wire        clk,
    input  wire        reset,

    input  wire        data_in_strobe,
    input  wire        data_in_start,
    input  wire [7:0]  data_in,

    output reg         visible,      // in clk: the overlay is open

    input  wire        osd_clk,
    input  wire [7:0]  x,
    input  wire [7:0]  y,
    output reg         enable,
    output wire [14:0] color
);
    reg [7:0] buffer [0:1023] /* synthesis syn_ramstyle="block_ram" */;

    reg [9:0] data_cnt;
    reg [7:0] command;
    reg       first;

    wire write = data_in_strobe && !data_in_start && command == 8'd2 && !first;

    always @(posedge clk) begin
        if (write) buffer[data_cnt] <= data_in;
    end

    always @(posedge clk) begin
        if (reset) begin
            visible <= 1'b0;
            command <= 8'hff;
            first <= 1'b0;
            data_cnt <= 10'd0;
        end else if (data_in_strobe) begin
            if (data_in_start) begin
                command <= data_in;
                first <= 1'b1;
                data_cnt <= 10'd0;
            end else begin
                first <= 1'b0;
                if (command == 8'd1 && first) visible <= data_in[0];
                if (command == 8'd2) begin
                    if (first) data_cnt <= {data_in[6:0], 3'b000};
                    else data_cnt <= data_cnt + 10'd1;
                end
            end
        end
    end

    // pixel side
    wire [7:0] hpix = x - X0;
    wire [7:0] vpix = y - Y0;
    wire       window = x >= X0 && {1'b0, x} < {1'b0, X0} + 9'd128 &&
                        y >= Y0 && {1'b0, y} < {1'b0, Y0} + 9'd64;

    reg [7:0] pixel_byte;
    reg [2:0] pixel_bit;
    reg       visible_s1, visible_s2;

    always @(posedge osd_clk) begin
        pixel_byte <= buffer[{vpix[5:3], hpix[6:0]}];
    end

    always @(posedge osd_clk) begin
        visible_s1 <= visible;
        visible_s2 <= visible_s1;
        pixel_bit <= vpix[2:0];
        enable <= visible_s2 && window;
    end

    assign color = pixel_byte[pixel_bit] ? FOREGROUND : BACKGROUND;
endmodule
