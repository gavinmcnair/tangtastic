// The visualisations shown in the middle of the screen while nobody is at the
// menu: "kind" 0 copper bars, 1 stars with an equaliser in front of them,
// 2 plasma, 3 oscilloscope, 4 kaleidoscope, 5 ridges, 6 twister, 7 a plane of
// balls.  1, 3 and 5 follow the sound; the others take no notice of it.  rgb
// follows x/y by seven clocks.  0 and 1 are here, the others in vis_*.v with
// what they share in vis_common.v.
//
// Copper bars, as the Amiga's co-processor drew them: one colour a line, all
// of it worked out in the blanking before.
// Bars cross one another on sine paths; the later of two is in front. In the
// blanking before each line they are taken in turn, one a clock, through five
// stages: where along its path, the wave (three), and how this line stands to
// it.
//
// Stars, falling at three depths: dim small ones 1 line a frame, brighter
// ones at 2, and large white ones with tails above them at 4. A column (2, 4 or
// 8 pixels wide, by depth) has at most one of each, its place and whether it is
// there taken from the column's number, scrambled, so there is nothing to
// remember: each pixel's three columns are scrambled in stages as it goes by.
// The equaliser, after the voice box in Knight Rider: fifteen columns of red
// segments that grow up and down from the middle line, the lowest notes in the
// middle column and higher ones outwards, both ways ("levels": spectrum.v).
// Stars show between the columns and through the segments that are not lit.
module visuals #(
    // which of kinds 2..7 are built, bit k for kind k: with all of them the menu
    // core takes about a quarter of the chip.  The menu program's list must say
    // the same (VISUALS_BUILT in fw/menu.h).  Copper bars and stars always are.
    parameter [7:0] BUILT = 8'hff
) (
    input  wire        clk,
    input  wire [10:0] x,
    input  wire [9:0]  y,
    input  wire [2:0]  kind,      // taken up between frames by the caller
    input  wire [31:0] levels,    // eight of 0..15, changed between frames
    input  wire        clk_audio, // rises once a sample, after left and right
    input  wire [15:0] left,
    input  wire [15:0] right,
    input  wire        ball_put,  // from the menu program: see vis_balls.v
    input  wire [7:0]  ball_at,
    input  wire [31:0] ball_word,
    output wire        ball_pending,
    output reg  [23:0] rgb
);
    localparam H_LAST = 11'd1649, V_LAST = 10'd749;
    localparam BARS_AT = 11'd1290;


    reg [11:0] t = 12'd0;           // frames
    always @(posedge clk)
        if (x == 11'd0 && y == 10'd720)
            t <= t + 12'd1;

    // the line after y, a clock behind it: nothing looks before the second
    // clock of a line, and held in a register the sums on it have time
    reg [9:0] coming = 10'd1;
    always @(posedge clk)
        coming <= y == V_LAST ? 10'd0 : y + 10'd1;

    // 1: bar "k"'s place along its path (1024 a turn), at one of two speeds
    wire [10:0] step = x - BARS_AT;
    wire        asking = x >= BARS_AT && x < BARS_AT + 11'd8;
    wire [2:0]  k = step[2:0];
    reg [9:0] bar_ask;
    reg [2:0] k1, k2, k3, k4, k5;
    reg       valid1, valid2, valid3, valid4, valid5;
    always @(posedge clk) begin
        bar_ask <= {t[7:0], 2'b00} + (k[0] ? {t[8:0], 1'b0} : 10'd0) +
                   {k, 7'd0} - {3'd0, k, 4'd0};                 // 112 a bar
        {k1, k2, k3, k4, k5} <= {k, k1, k2, k3, k4};
        {valid1, valid2, valid3, valid4, valid5} <=
            {asking, valid1, valid2, valid3, valid4};
    end
    // 2..4: the wave (the shared one, below); 5: the middle of the bar is line
    // 350, give or take half of that, and how this line stands to it
    wire signed [9:0] fine_answer;          // from the shared wave
    wire [10:0] middle = 11'd350 + {{2{fine_answer[9]}}, fine_answer[9:1]};
    wire [10:0] from = {1'b0, coming} - middle;
    wire [10:0] distance = from[10] ? -from : from;
    reg [4:0] near5;                // 24 at the middle, 0 outside
    always @(posedge clk)
        near5 <= distance < 11'd24 ? 5'd24 - distance[4:0] : 5'd0;

    // brightness from nearness, with a white shine along the middle
    wire [7:0] bright = {near5, 3'd0} + {2'd0, near5, 1'b0} + 8'd15;   // 25..255
    wire [7:0] shine = near5 >= 5'd21 ? 8'd160 : near5 >= 5'd18 ? 8'd64 : 8'd0;
    reg [2:0] hue;                  // {red, green, blue} full or faint
    always @(*)
        case (k5)
            3'd0: hue = 3'b100; 3'd1: hue = 3'b110; 3'd2: hue = 3'b010;
            3'd3: hue = 3'b011; 3'd4: hue = 3'b001; 3'd5: hue = 3'b101;
            3'd6: hue = 3'b100; default: hue = 3'b011;
        endcase
    function [7:0] channel(input full);
        channel = full ? bright : shine < bright ? shine + {3'd0, bright[7:3]}
                                                 : bright;
    endfunction

    // the sky behind: dark blue, deeper towards the top and bottom
    wire [9:0] off = coming < 10'd350 ? 10'd350 - coming : coming - 10'd350;
    reg [23:0] building, bar_rgb = 24'd0;
    always @(posedge clk) begin
        if (x == BARS_AT - 11'd1)
            building <= {16'd0, 8'd72 - {1'b0, off[9:3]}};
        else if (valid5 && near5 != 5'd0)
            building <= {channel(hue[2]), channel(hue[1]), channel(hue[0])};
        if (x == H_LAST)
            bar_rgb <= building;
    end

    // ---- the stars ------------------------------------------------------------
    // a column's number, scrambled, in three stages
    wire [9:0]  place0, place1, place2;
    wire        there0, there1, there2;
    wire [15:0] n0 = {6'b000000, x[10:1]};
    wire [15:0] n1 = {6'b000001, 1'b0, x[10:2]};
    wire [15:0] n2 = {6'b000010, 2'b00, x[10:3]};
    scramble s0 (.clk(clk), .n(n0), .out({there0, place0}));
    wire [12:0] w1, w2;
    scramble #(.BITS(13)) s1 (.clk(clk), .n(n1), .out(w1));
    scramble #(.BITS(13)) s2 (.clk(clk), .n(n2), .out(w2));
    assign {there1, place1} = {w1[11], w1[9:0]};
    assign {there2, place2} = {w2[12], w2[9:0]};

    // places go round in 1024 lines, of which the middle shows 580; "from" is
    // this line less how far the depth has fallen
    reg [9:0] from0, from1, from2;
    always @(posedge clk) begin
        from0 <= y - t[9:0];
        from1 <= y - {t[8:0], 1'b0};
        from2 <= y - {t[7:0], 2'b00};
    end
    // 4: how far below its star's place the pixel is; 5: what it hits
    reg [2:0] low1, low2, low3, low4;      // the pixel's place in its columns
    reg [9:0] d0, d1, d2;
    reg       is0, is1, is2;
    reg [3:0] hit5, hit6;                  // {near, middle, far, tail}
    always @(posedge clk) begin
        {low1, low2, low3, low4} <= {x[2:0], low1, low2, low3};
        d0 <= from0 - place0;
        d1 <= from1 - place1;
        d2 <= from2 - place2;
        is0 <= there0;
        is1 <= there1;
        is2 <= there2;
        hit5[3] <= is2 && d2[9:3] == 7'd3 && d2[2:0] < 3'd6 && low4 < 3'd6;  // 24..29
        hit5[2] <= is1 && d1[9:2] == 8'd0 && d1[1:0] != 2'd3 && low4[1:0] != 2'd3;
        hit5[1] <= is0 && d0[9:1] == 9'd0;
        hit5[0] <= is2 && d2[9:5] == 5'd0 && d2[4:0] < 5'd24 && low4[2:1] == 2'd1;
        hit6 <= hit5;
    end
    wire [23:0] star_rgb = hit6[3] ? 24'hffffff : hit6[2] ? 24'ha0a8d8 :
                           hit6[1] ? 24'h686c90 : hit6[0] ? 24'h405098 : 24'h000010;

    // ---- the equaliser --------------------------------------------------------
    // this line: which segment from the middle, and where in it (16 lines, of
    // which the last 4 are the gap)
    reg [9:0] away = 10'd0;
    always @(posedge clk)
        away <= y < 10'd350 ? 10'd350 - y : y - 10'd350;
    wire [5:0] segment = away[9:4];
    wire       solid = away[3:2] != 2'b11 && segment < 6'd15;
    // 1: the column, 80 pixels wide from x 40, and the place in it
    reg [3:0] column = 4'd15;
    reg [6:0] offset_x = 7'd0;
    always @(posedge clk)
        if (x == 11'd40) begin
            column <= 4'd0;
            offset_x <= 7'd0;
        end else if (offset_x == 7'd79) begin
            offset_x <= 7'd0;
            if (column != 4'd15)
                column <= column + 4'd1;
        end else
            offset_x <= offset_x + 7'd1;
    // 2: its band's length; 3: what the pixel is
    wire [2:0] note = column <= 4'd7 ? 3'd7 - column[2:0] : column[2:0] + 3'd1;
    reg [3:0] length2;
    reg       inside2, edge2;
    reg [2:0] is3, is4, is5, is6;        // 0 black, 1 unlit, 2 lit, 3 its end,
    always @(posedge clk) begin          // 4 lit at the side, 5 lit in the core
        length2 <= levels[{note, 2'b00} +: 4];
        inside2 <= column != 4'd15 && offset_x >= 7'd8 && offset_x < 7'd72;
        edge2 <= offset_x < 7'd12 || offset_x >= 7'd68;
        is3 <= !inside2 || !solid ? 3'd0 :
               segment >= {2'd0, length2} ? 3'd1 :
               segment + 6'd1 == {2'd0, length2} ? 3'd3 :
               edge2 ? 3'd4 : away[3:2] == 2'b01 ? 3'd5 : 3'd2;
        {is4, is5, is6} <= {is3, is4, is5};
    end
    reg [23:0] voice_rgb;
    always @(*)
        case (is6)
            3'd3: voice_rgb = 24'hff8030;
            3'd4: voice_rgb = 24'h900400;
            3'd5: voice_rgb = 24'hff3818;
            default: voice_rgb = 24'hd00c00;
        endcase

    // ---- the others -----------------------------------------------------------
    // Each gives a colour and how much of it (256ths of "light"), so far after
    // its position is given: each position runs that much, less five, ahead of
    // the picture's, and the colours arrive together, five clocks behind it.
    wire frame = x == 11'd0 && y == 10'd720;
    reg [11:0] at = 12'd0;          // the picture's number, from "frame" on
    always @(posedge clk)
        if (frame)
            at <= t;
    wire [10:0] px7, px5, px3, px_;
    wire [9:0]  py7, py5, py3, py_;
    vis_pos #(.LEAD(5'sd7)) ahead7 (.clk(clk), .x(x), .y(y), .coming(coming),
        .px(px7), .py(py7));
    vis_pos #(.LEAD(5'sd5)) ahead5 (.clk(clk), .x(x), .y(y), .coming(coming),
        .px(px5), .py(py5));
    vis_pos #(.LEAD(5'sd3)) ahead3 (.clk(clk), .x(x), .y(y), .coming(coming),
        .px(px3), .py(py3));
    vis_pos #(.LEAD(-5'sd2)) behind (.clk(clk), .x(x), .y(y), .coming(coming),
        .px(px_), .py(py_));

    // one wave for what is worked out between lines and pictures, and for the
    // copper bars; the turning ones need it finer
    wire [9:0] plasma_ask, kaleido_ask, twister_ask;
    vis_wave shared (.clk(clk), .value(), .fine(fine_answer),
        .phase(kind == 3'd0 ? bar_ask : kind == 3'd2 ? plasma_ask : kind == 3'd4 ? kaleido_ask :
               twister_ask));
    // the memories: the ball plane's lines while it shows, else the sound
    wire        scope_we;
    wire [1:0]  balls_we;
    wire [9:0]  scope_waddr, scope_raddr, balls_raddr;
    wire [19:0] balls_waddr;
    wire [15:0] scope_wdata, balls_wdata, rdata;
    wire        balls = kind == 3'd7;
    vis_ram memory (.clk(clk),
        .we(balls ? balls_we : {2{scope_we}}),
        .waddr(balls ? balls_waddr : {2{scope_waddr}}),
        .wdata(balls ? balls_wdata : scope_wdata),
        .raddr({2{balls ? balls_raddr : scope_raddr}}), .rdata(rdata));

    wire [23:0] plasma_paint, scope_paint, kaleido_paint, ridge_paint,
                twister_paint, balls_paint;
    wire [8:0]  plasma_light, kaleido_light, twister_light, balls_light;
    generate
        if (BUILT[2]) begin : has_plasma
            vis_plasma plasma (.clk(clk), .x(x), .coming(coming), .px(px5), .py(py5),
                .frame(frame), .at(at), .ask(plasma_ask), .answer(fine_answer),
                .paint(plasma_paint), .light(plasma_light));
        end else begin : no_plasma
            assign plasma_ask = 10'd0;
            assign plasma_paint = 24'd0;
            assign plasma_light = 9'd0;
        end
        if (BUILT[3]) begin : has_scope
            vis_scope scope (.clk(clk), .x(x), .px(px7), .py(py7), .frame(frame),
                .clk_audio(clk_audio), .left(left), .right(right), .we(scope_we),
                .waddr(scope_waddr), .wdata(scope_wdata), .raddr(scope_raddr),
                .rdata(rdata), .paint(scope_paint));
        end else begin : no_scope
            assign scope_we = 1'b0;
            assign scope_waddr = 10'd0;
            assign scope_wdata = 16'd0;
            assign scope_raddr = 10'd0;
            assign scope_paint = 24'd0;
        end
        if (BUILT[4]) begin : has_kaleido
            vis_kaleido kaleido (.clk(clk), .px(px3), .py(py3), .frame(frame), .at(at),
                .ask(kaleido_ask), .answer(fine_answer), .paint(kaleido_paint),
                .light(kaleido_light));
        end else begin : no_kaleido
            assign kaleido_ask = 10'd0;
            assign kaleido_paint = 24'd0;
            assign kaleido_light = 9'd0;
        end
        if (BUILT[5]) begin : has_ridges
            vis_ridges ridges (.clk(clk), .px(px7), .py(py7), .frame(frame),
                .levels(levels), .paint(ridge_paint));
        end else begin : no_ridges
            assign ridge_paint = 24'd0;
        end
        if (BUILT[6]) begin : has_twister
            vis_twister twister (.clk(clk), .x(x), .px(px_), .py(py_), .coming(coming),
                .frame(frame), .active(kind == 3'd6), .t(t), .at(at),
                .ask(twister_ask), .answer(fine_answer), .paint(twister_paint),
                .light(twister_light));
        end else begin : no_twister
            assign twister_ask = 10'd0;
            assign twister_paint = 24'd0;
            assign twister_light = 9'd0;
        end
        if (BUILT[7]) begin : has_plane
            vis_balls plane (.clk(clk), .x(x), .coming(coming), .px(px_), .py(py_),
                .frame(frame), .put(ball_put), .put_at(ball_at),
                .put_word(ball_word), .pending(ball_pending), .we(balls_we), .waddr(balls_waddr), .wdata(balls_wdata),
                .raddr(balls_raddr), .rdata(rdata), .paint(balls_paint),
                .light(balls_light));
        end else begin : no_plane
            assign ball_pending = 1'b0;
            assign balls_we = 2'd0;
            assign balls_waddr = 20'd0;
            assign balls_wdata = 16'd0;
            assign balls_raddr = 10'd0;
            assign balls_paint = 24'd0;
            assign balls_light = 9'd0;
        end
    endgenerate

    // 6: the one that shows; then it is shaded, once for them all
    reg [23:0] paint6 = 24'd0;
    reg [8:0]  light6 = 9'd0;
    always @(posedge clk)
        case (kind)
            3'd2: {paint6, light6} <= {plasma_paint, plasma_light};
            3'd3: {paint6, light6} <= {scope_paint, 9'd256};
            3'd4: {paint6, light6} <= {kaleido_paint, kaleido_light};
            3'd5: {paint6, light6} <= {ridge_paint, 9'd256};
            3'd6: {paint6, light6} <= {twister_paint, twister_light};
            default: {paint6, light6} <= {balls_paint, balls_light};
        endcase
    wire [16:0] shaded_r = paint6[23:16] * light6,
                shaded_g = paint6[15:8] * light6,
                shaded_b = paint6[7:0] * light6;

    // 7: what shows
    always @(posedge clk)
        rgb <= kind[2:1] != 2'd0
               ? {shaded_r[15:8], shaded_g[15:8], shaded_b[15:8]} :
               !kind[0] ? bar_rgb :
               is6 >= 3'd2 ? voice_rgb :
               is6 == 3'd1 && hit6 == 4'd0 ? 24'h1c0000 : star_rgb;
    initial rgb = 24'd0;
endmodule

// "n" scrambled: three clocks, each an add and an exclusive or. The low BITS of
// the result, of which the caller takes a place (9:0) and a bit above it.
module scramble #(parameter BITS = 11) (
    input  wire            clk,
    input  wire [15:0]     n,
    output wire [BITS-1:0] out
);
    wire [15:0] mix_a = n + {n[9:0], 6'd0} + 16'h2c1b;
    reg [15:0] h1, h2, h3;
    wire [15:0] mix_b = h1 + {h1[12:0], 3'd0};
    wire [15:0] mix_c = h2 + {h2[6:0], 9'd0};
    always @(posedge clk) begin
        h1 <= mix_a ^ {7'd0, mix_a[15:7]};
        h2 <= mix_b ^ {5'd0, mix_b[15:5]};
        h3 <= mix_c ^ {8'd0, mix_c[15:8]};
    end
    assign out = h3[BITS-1:0];
endmodule
