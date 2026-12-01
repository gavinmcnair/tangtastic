// The companion's on-screen display (SPI target 2): a 128x64 one-bit picture in
// the layout of a u8g2 OLED frame buffer (byte = {page 0..7, column 0..127},
// bit 0 the top pixel of the page), drawn over the video, scaled, with a border
// and a shadow.
//
// Written for this project after the command set and look of MiSTeryNano's
// osd_u8g2.v, with separate clocks for the two sides: the Pico writes in clk,
// the picture is read in the pixel clock domain.
//
//   command 1  byte: bit 0 shows or hides the overlay
//   command 2  byte: first tile (column / 8 + page * 16), then picture bytes
module osd_overlay (
    input  wire        clk,
    input  wire        reset,
    input  wire        data_in_strobe,
    input  wire        data_in_start,
    input  wire [7:0]  data_in,
    output reg         enabled,

    input  wire        pclk,
    input  wire [10:0] x,          // position being computed, pixel clock domain
    input  wire [9:0]  y,
    input  wire [10:0] x0,         // top left corner of the 128x64 picture
    input  wire [9:0]  y0,
    input  wire [2:0]  scale,      // 2 .. 4
    // two clocks after x/y:
    output reg         in_box,     // inside the box (picture plus border)
    output reg         in_shadow,  // in the shadow, outside the box
    output wire        pixel       // lit pixel of the picture
);
    (* syn_ramstyle = "block_ram" *) reg [7:0] buffer [0:1023];

    reg [7:0] command;
    reg       first;
    reg [9:0] waddr;
    wire      we = data_in_strobe && !data_in_start && command == 8'd2 && !first;

    always @(posedge clk) begin
        if (reset) begin
            enabled <= 1'b0;
            command <= 8'hff;
            first <= 1'b0;
            waddr <= 10'd0;
        end else if (data_in_strobe) begin
            if (data_in_start) begin
                command <= data_in;
                first <= 1'b1;
            end else begin
                first <= 1'b0;
                if (command == 8'd1 && first) enabled <= data_in[0];
                if (command == 8'd2) begin
                    if (first) waddr <= {data_in[6:0], 3'b000};
                    else       waddr <= waddr + 10'd1;
                end
            end
        end
    end

    always @(posedge clk)
        if (we) buffer[waddr] <= data_in;

    // ------------------------------------------------------------ pixel side
    reg en_s1, en_s2;
    always @(posedge pclk) begin
        en_s1 <= enabled;
        en_s2 <= en_s1;
    end

    // positions count up through the picture, so the picture pixel is followed
    // with small counters instead of a division by the scale
    wire [10:0] w = {1'b0, scale, 7'd0};                    // 128 * scale
    wire [9:0]  h = {1'b0, scale, 6'd0};                    //  64 * scale
    wire [10:0] border = {7'd0, scale, 1'b0};               //   2 * scale
    wire [10:0] shadow = {6'd0, scale, 2'b00};              //   4 * scale

    reg [7:0]  col;          // picture column, 0..127 while inside
    reg [2:0]  subx;
    reg        in_x;
    reg [6:0]  line;         // picture line, 0..63 while inside
    reg [2:0]  suby;
    reg        in_y;

    // the edges of the box and of its shadow, kept in registers
    reg [10:0] left, right, sleft, sright;
    reg [10:0] top, bottom, stop, sbottom;
    always @(posedge pclk) begin
        left    <= x0 - border;
        right   <= x0 + w + border;
        sleft   <= x0 - border + shadow;
        sright  <= x0 + w + border + shadow;
        top     <= {1'b0, y0} - border;
        bottom  <= {1'b0, y0} + {1'b0, h} + border;
        stop    <= {1'b0, y0} - border + shadow;
        sbottom <= {1'b0, y0} + {1'b0, h} + border + shadow;
    end

    reg box1, shadow1;
    always @(posedge pclk) begin
        // stage 1, one clock after x/y
        if (x == x0) begin
            col <= 8'd0; subx <= 3'd0; in_x <= 1'b1;
        end else if (subx == scale - 3'd1) begin
            subx <= 3'd0;
            col <= col + 8'd1;
            if (col == 8'd127) in_x <= 1'b0;
        end else
            subx <= subx + 3'd1;

        // one step per line, taken where x is left of anything drawn
        if (x == 11'd8) begin
            if (y == y0) begin
                line <= 7'd0; suby <= 3'd0; in_y <= 1'b1;
            end else if (suby == scale - 3'd1) begin
                suby <= 3'd0;
                line <= line + 7'd1;
                if (line == 7'd63) in_y <= 1'b0;
            end else
                suby <= suby + 3'd1;
        end

        box1 <= x >= left && x < right &&
                {1'b0, y} >= top && {1'b0, y} < bottom;
        shadow1 <= x >= sleft && x < sright &&
                   {1'b0, y} >= stop && {1'b0, y} < sbottom;
    end

    // stage 2
    reg [7:0] rdata;
    reg [2:0] bitsel;
    reg       text2;
    always @(posedge pclk) begin
        rdata     <= buffer[{line[5:3], col[6:0]}];
        bitsel    <= line[2:0];
        text2     <= en_s2 && in_x && in_y;
        in_box    <= en_s2 && box1;
        in_shadow <= en_s2 && shadow1 && !box1;
    end

    assign pixel = text2 && rdata[bitsel];
endmodule
