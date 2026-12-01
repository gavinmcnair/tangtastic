// The menu picture: 80 x 36 characters at 1280x720, an 8x8 font doubled to
// 16x16 in cells 20 lines high, on a coloured background with a red bar across
// the whole screen behind the selected row.
// A cell byte is {accent, 7-bit character}. rgb follows x/y by nine clocks.
// The bottom rows and the top ones can be scrollers instead (scroller.v), which
// share the text memory (its last 256 words) and the font: on their lines both
// are theirs.
module text_video #(
    parameter FONT = "gen/font.hex"
) (
    input  wire        clk,
    input  wire [10:0] x,
    input  wire [9:0]  y,

    input  wire [3:0]  text_we,
    input  wire [9:0]  text_addr,    // word address: cell / 4
    input  wire [31:0] text_wdata,

    input  wire [5:0]  band_row,     // 0..35; larger = no bar
    input  wire        band_glide,   // slide there rather than jump
    input  wire [5:0]  status_row,   // shaded across; larger = none
    input  wire [23:0] background,
    input  wire [31:0] banner,       // the bottom scroller: see scroller.v
    input  wire [31:0] topline,      // and the top one
    // [4:0] how bright the menu is, [9:5] how bright the visualisation in the
    // middle (visuals.v), 0..16 each, [11:10] which that is; the scrollers stay
    // as they are
    input  wire [31:0] visual,
    input  wire [31:0] levels,       // the music's, for it (spectrum.v)
    input  wire        ball_put,     // the ball plane's: see vis_balls.v
    input  wire [7:0]  ball_at,
    input  wire [31:0] ball_word,
    output wire        ball_pending,
    input  wire        clk_audio,    // and the sound itself
    input  wire [15:0] left,
    input  wire [15:0] right,

    output reg  [23:0] rgb
);
    localparam H_LAST = 11'd1649, V_LAST = 10'd749;
    localparam NORMAL = 24'hffffff, ACCENT = 24'h88ccff, BAR = 24'haa0000;
    localparam STATUS = 24'h223388;

    // registers change only between frames, so a picture is never half and half.
    // The bar is kept as the line it starts on; sliding, it covers three
    // eighths of what is left each frame (at least a line), so a step of one
    // row takes about an eighth of a second.
    // Worked out in stages, each registered, for the clock's sake: all of it is
    // used once a frame, long after band_row and bar_top last changed.
    reg [9:0]  target = 10'd0;
    reg        wanted = 1'b0;
    reg        bar_on = 1'b0;
    reg [9:0]  bar_top = 10'd0;
    reg        downward = 1'b0;
    reg [9:0]  distance = 10'd0, step = 10'd0;
    wire [9:0] eighths = (distance >> 2) + (distance >> 3);
    always @(posedge clk) begin
        target <= {band_row, 4'd0} + {2'd0, band_row, 2'd0};        // row * 20
        wanted <= band_row < 6'd36;
        downward <= target > bar_top;
        distance <= target > bar_top ? target - bar_top : bar_top - target;
        step <= distance == 10'd0 ? 10'd0 : eighths == 10'd0 ? 10'd1 : eighths;
    end
    reg [23:0] back;
    reg [5:0]  status = 6'd63;
    always @(posedge clk)
        if (x == 11'd0 && y == 10'd720) begin
            status <= status_row;
            bar_on <= wanted;
            if (!band_glide || !bar_on || !wanted)
                bar_top <= target;
            else
                bar_top <= downward ? bar_top + step : bar_top - step;
            back <= background;
        end
    wire [9:0] into_bar = y - bar_top;   // large above the bar, as it wraps

    // character row, line inside it and first cell of the row, counted
    reg [5:0]  row;
    reg [4:0]  line;                 // 0..19
    reg [11:0] first;                // row * 80
    always @(posedge clk)
        if (x == H_LAST) begin
            if (y == V_LAST) begin
                row <= 6'd0;
                line <= 5'd0;
                first <= 12'd0;
            end else if (line == 5'd19) begin
                line <= 5'd0;
                row <= row + 6'd1;
                first <= first + 12'd80;
            end else
                line <= line + 5'd1;
        end

    wire        visible = x < 11'd1280 && y < 10'd720;
    wire [11:0] cell_at = first + {5'd0, x[10:4]};
    wire [4:0]  glyph_line = line - 5'd2;       // glyph on lines 2..17

    // stage 1: the cell byte arrives (four byte lanes, one block RAM each)
    reg [7:0] lane0 [0:1023], lane1 [0:1023], lane2 [0:1023], lane3 [0:1023];
    reg [7:0] q0, q1, q2, q3;
    always @(posedge clk) begin
        if (text_we[0]) lane0[text_addr] <= text_wdata[7:0];
        if (text_we[1]) lane1[text_addr] <= text_wdata[15:8];
        if (text_we[2]) lane2[text_addr] <= text_wdata[23:16];
        if (text_we[3]) lane3[text_addr] <= text_wdata[31:24];
    end
    wire        scroll_line, scroll_shown;
    wire [9:0]  scroll_word, scroll_glyph;
    wire [23:0] scroll_rgb;
    wire [9:0]  read_at = scroll_line ? scroll_word : cell_at[11:2];
    always @(posedge clk) q0 <= lane0[read_at];
    always @(posedge clk) q1 <= lane1[read_at];
    always @(posedge clk) q2 <= lane2[read_at];
    always @(posedge clk) q3 <= lane3[read_at];

    reg [1:0] lane_1;
    reg [2:0] column_1, line_1;
    reg       text_1, band_1, status_1, visible_1;
    always @(posedge clk) begin
        lane_1 <= cell_at[1:0];
        column_1 <= x[3:1];
        line_1 <= glyph_line[3:1];
        text_1 <= visible && line >= 5'd2 && line < 5'd18;
        band_1 <= visible && bar_on && into_bar < 10'd20;
        status_1 <= visible && row == status;
        visible_1 <= visible;
    end
    wire [7:0] code = lane_1 == 2'd0 ? q0 : lane_1 == 2'd1 ? q1 :
                      lane_1 == 2'd2 ? q2 : q3;

    // stage 2: the font line arrives; bit 0 is the leftmost pixel
    reg [7:0] font [0:1023];
    initial $readmemh(FONT, font);
    reg [7:0] dots;
    wire [9:0] font_at = scroll_line ? scroll_glyph : {code[6:0], line_1};
    always @(posedge clk) dots <= font[font_at];

    scroller scroll (.clk(clk), .x(x), .y(y), .banner(banner),
        .topline(topline),
        .active(scroll_line), .word(scroll_word), .cells({q3, q2, q1, q0}),
        .glyph(scroll_glyph), .dots(dots), .shown(scroll_shown),
        .rgb(scroll_rgb));

    reg [2:0] column_2;
    reg       text_2, band_2, status_2, accent_2, visible_2;
    always @(posedge clk) begin
        column_2 <= column_1;
        text_2 <= text_1;
        band_2 <= band_1;
        status_2 <= status_1;
        accent_2 <= code[7];
        visible_2 <= visible_1;
    end

    // stage 3: colour
    wire lit = text_2 && dots[column_2];
    reg [23:0] plain;
    always @(posedge clk)
        plain <= lit ? (accent_2 ? ACCENT : NORMAL) :
                 band_2 ? BAR : status_2 ? STATUS : back;

    // between frames: the levels; between lines: whether this one is in the
    // middle, clear of both scrollers
    wire [23:0] effect_rgb;
    reg [4:0] menu_level = 5'd16, effect_level = 5'd0;
    reg       middle = 1'b0;
    reg [2:0] effect_kind = 3'd0;
    visuals effects (.clk(clk), .x(x), .y(y), .kind(effect_kind),
        .levels(levels), .clk_audio(clk_audio), .left(left), .right(right),
        .ball_put(ball_put), .ball_at(ball_at), .ball_word(ball_word),
        .ball_pending(ball_pending), .rgb(effect_rgb));
    always @(posedge clk) begin
        if (x == 11'd0 && y == 10'd720) begin
            menu_level <= visual[4:0] > 5'd16 ? 5'd16 : visual[4:0];
            effect_level <= visual[9:5] > 5'd16 ? 5'd16 : visual[9:5];
            effect_kind <= visual[12:10];
        end
        if (x == 11'd1649)
            middle <= y >= 10'd59 && y < 10'd639;       // the line to come
    end

    // four more clocks, so as to arrive with the scroller's pixels; then one to
    // choose what shows, and one to dim it
    // the last of the delay in flip-flops: out of the memory the tool would
    // otherwise make it of, the choice below is too slow
    reg [23:0] plain_4, plain_5, plain_6, chosen;
    reg [23:0] plain_7 /* synthesis syn_srlstyle = "registers" */;
    reg [4:0]  by;
    reg        visible_3, visible_4, visible_5, visible_6, visible_7;
    reg        showing = 1'b0;
    always @(posedge clk) begin
        {plain_4, plain_5, plain_6, plain_7} <= {plain, plain_4, plain_5, plain_6};
        {visible_3, visible_4, visible_5, visible_6, visible_7} <=
            {visible_2, visible_3, visible_4, visible_5, visible_6};
        showing <= middle && effect_level != 5'd0 && visible_6;
        chosen <= scroll_shown ? scroll_rgb : showing ? effect_rgb : plain_7;
        by <= scroll_shown ? 5'd16 : showing ? effect_level : menu_level;
        rgb <= {dim(chosen[23:16], by), dim(chosen[15:8], by), dim(chosen[7:0], by)};
    end
    function [7:0] dim(input [7:0] c, input [4:0] level);
        reg [11:0] sum;
        begin
            sum = (level[4] ? {c, 4'd0} : 12'd0) + (level[3] ? {1'b0, c, 3'd0} : 12'd0) +
                  (level[2] ? {2'd0, c, 2'd0} : 12'd0) +
                  (level[1] ? {3'd0, c, 1'b0} : 12'd0) + (level[0] ? {4'd0, c} : 12'd0);
            dim = sum[11:4];
        end
    endfunction
endmodule
