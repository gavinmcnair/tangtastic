// The menu's scrollers: the bottom four rows, and the top three, each as one
// line of large letters, in the manner of Amiga demos. Each character carries the effect it
// is drawn with, so the effect changes as the message passes. All of it is
// table look-ups, adds and one small multiply.
//
// banner: [5:0] top text row, [15:6] characters in the message (1..512),
//         [19:16] pixels a frame, [30] a change starts the message again,
//         [31] shown. Taken up between frames.
// The message is in the text memory's last 256 words, two characters a word:
// {effect, character, effect, character}, the first in the low bytes.
//
// Effects: 0 a wave of two sines with colour bands, 1 letters bouncing, 2 tall
// chrome letters, 3 letters swelling in a ripple, 4 letters spinning in turn;
// at the top 1 (a smaller bounce), 5 a title in silver and 6 a path in rose,
// both with a gleam passing, on a slower wave running the other way.
//
// topline: the top one, where the program says: [4:0] pixels into the character
// [11:5] at the left edge, [19:12] characters in its message (1..128), [31]
// shown. Its message is in the text memory's last 64 words.
//
// A pixel takes eight clocks from x/y. Clock by clock: the message word (from
// "word", in "cells" a clock later), the character and its phases, the sines,
// where the letter stands and how tall, the line within it, the glyph row, the
// font line ("glyph", in "dots" a clock later), the colour (rgb, not
// registered here).
module scroller (
    input  wire        clk,
    input  wire [10:0] x,
    input  wire [9:0]  y,
    input  wire [31:0] banner,
    input  wire [31:0] topline,
    output reg         active,      // this line is a scroller's
    output wire [9:0]  word,
    input  wire [31:0] cells,
    output wire [9:0]  glyph,
    input  wire [7:0]  dots,
    output wire        shown,       // this pixel is the scroller's
    output reg  [23:0] rgb
);
    localparam H_LAST = 11'd1649, V_LAST = 10'd749;
    localparam BACK = 24'h00002a, BACK_TOP = 24'h1a0030;


    // a colour band: each of red, green and blue rises and falls, a third apart
    function [7:0] ramp(input [7:0] p);
        reg [6:0] v;
        reg [7:0] k;
        begin
            v = p[7] ? ~p[6:0] : p[6:0];
            k = v < 7'd32 ? 8'd0 : v >= 7'd96 ? 8'd255 : {v - 7'd32, 2'b00};
            ramp = 8'd96 + {1'b0, k[7:1]} + {3'b000, k[7:3]};
        end
    endfunction
    function [23:0] rainbow(input [7:0] p);
        rainbow = {ramp(p), ramp(p + 8'd85), ramp(p + 8'd170)};
    endfunction
    function [6:0] triangle(input [7:0] p);
        triangle = p[7] ? ~p[6:0] : p[6:0];
    endfunction

    // 4096 / height, rounded up, for a height of 4 * (level + 1)
    function [10:0] per_line(input [3:0] level);
        case (level)
            4'd0:  per_line = 11'd1024; 4'd1:  per_line = 11'd512;
            4'd2:  per_line = 11'd342;  4'd3:  per_line = 11'd256;
            4'd4:  per_line = 11'd205;  4'd5:  per_line = 11'd171;
            4'd6:  per_line = 11'd147;  4'd7:  per_line = 11'd128;
            4'd8:  per_line = 11'd114;  4'd9:  per_line = 11'd103;
            4'd10: per_line = 11'd94;   4'd11: per_line = 11'd86;
            4'd12: per_line = 11'd79;   4'd13: per_line = 11'd74;
            4'd14: per_line = 11'd69;   default: per_line = 11'd64;
        endcase
    endfunction

    // ---- between frames: what to show, and how far it has moved ------------
    reg        on = 1'b0, again = 1'b0;
    reg [5:0]  top = 6'd0;
    reg [9:0]  count = 10'd1;
    reg [9:0]  place = 10'd0;       // the character at the left edge
    reg [4:0]  part = 5'd0;         // and how far into its 32 pixels
    reg [11:0] t = 12'd0;           // frames
    reg        over = 1'b0;         // the top one: as banner's, from topline
    reg [9:0]  over_count = 10'd1, over_place = 10'd0;
    reg [4:0]  over_part = 5'd0;

    wire [9:0] new_count = banner[15:6] == 10'd0 ? 10'd1 : banner[15:6];
    wire [5:0] moved = {1'b0, part} + {2'b00, banner[19:16]};
    wire [9:0] next_place = place + {9'd0, moved[5]};
    always @(posedge clk)
        if (x == 11'd0 && y == 10'd720) begin
            on <= banner[31];
            top <= banner[5:0];
            count <= new_count;
            t <= t + 12'd1;
            over <= topline[31];
            over_count <= topline[19:12] == 8'd0 ? 10'd1 : {2'd0, topline[19:12]};
            over_place <= {3'd0, topline[11:5]};
            over_part <= topline[4:0];
            if (banner[30] != again) begin
                again <= banner[30];
                place <= 10'd0;
                part <= 5'd0;
            end else if (banner[31]) begin
                part <= moved[4:0];
                place <= next_place >= new_count ? 10'd0 : next_place;
            end
        end

    // ---- between lines ------------------------------------------------------
    // the line after y, a clock behind it: nothing looks before the second
    // clock of a line, and held in a register the sums on it have time
    reg [9:0] coming = 10'd1;
    always @(posedge clk)
        coming <= y == V_LAST ? 10'd0 : y + 10'd1;
    wire [10:0] top_line = {1'b0, top, 4'd0} + {3'd0, top, 2'd0};     // row * 20
    wire [10:0] into = {1'b0, coming} - top_line;     // large above, as it wraps
    wire       upper = over && coming < 10'd60;
    reg        high = 1'b0;                           // the line is the top one's
    reg [6:0]  line = 7'd0;                           // 0..79, or 0..59
    reg [23:0] wave_colour, gold_colour, ripple_colour, rose_colour;
    wire [7:0] drift = {line, 1'b0} + {1'b0, line} + {t[6:0], 1'b0};   // 3l + 2t
    wire [7:0] gleam = {line[5:0], 2'b00} - {t[5:0], 2'b00};           // 4l - 4t
    wire [7:0] swell = {line[5:0], 2'b00} + {1'b0, line} +             // 5l + 3t
                       {t[6:0], 1'b0} + t[7:0];
    initial active = 1'b0;
    always @(posedge clk) begin
        if (x == H_LAST) begin
            active <= upper || (on && coming < 10'd720 && into < 11'd80);
            high <= upper;
            line <= upper ? coming[6:0] : into[6:0];
        end
        wave_colour <= rainbow(drift);                // steady along the line
        gold_colour <= {8'd255, 8'd128 + {1'b0, triangle(gleam)}, 8'd32};
        ripple_colour <= {8'd64, 8'd255, 8'd96 + {1'b0, triangle(swell)}};
        rose_colour <= {8'd255, 8'd96 + {1'b0, triangle(gleam)}, 8'd160};
    end

    // along the line: the character under x, and the pixel within it
    reg [9:0] at = 10'd0;
    reg [4:0] sub = 5'd0;
    wire [9:0] length = high ? over_count : count;
    always @(posedge clk)
        if (x == H_LAST) begin
            at <= upper ? over_place : place;
            sub <= upper ? over_part : part;
        end else begin
            sub <= sub + 5'd1;
            if (sub == 5'd31)
                at <= at + 10'd1 >= length ? 10'd0 : at + 10'd1;
        end
    assign word = high ? {4'b1111, at[6:1]} : {2'b11, at[8:1]};

    // 1: the message word arrives
    reg [10:0] x1;
    reg [9:0]  at1;
    reg [4:0]  sub1;
    reg        in1;
    always @(posedge clk) begin
        x1 <= x;
        at1 <= at;
        sub1 <= sub;
        in1 <= active && x < 11'd1280;
    end
    wire [15:0] cell1 = at1[0] ? cells[31:16] : cells[15:0];

    // 2: the character, its effect, and the phases that effect wants
    wire [9:0] column = x1[10:1];                     // waves go in twos
    wire [13:0] wide = {4'd0, column};
    wire [13:0] by13 = (wide << 3) + (wide << 2) + wide;
    wire [14:0] by21 = ({1'b0, wide} << 4) + ({1'b0, wide} << 2) + {1'b0, wide};
    wire [7:0] t3 = t[7:0] + {t[6:0], 1'b0};
    wire [7:0] k = at1[7:0];                          // by the character
    wire [7:0] bounce_p = t3 - ({k[3:0], 4'd0} + {k[6:0], 1'b0});     // 3t - 18k
    wire [7:0] ripple_p = {t[5:0], 2'b00} - ({k[2:0], 5'd0} - {k[5:0], 2'b00}); // 4t - 28k
    wire [9:0] spin_p = {t[7:0], 2'b00} - {k[5:0], 4'd0};              // 4t - 16k
    reg [6:0] char2;
    reg [2:0] effect2;
    reg [7:0] pa2, pb2;
    reg       spinning2;
    reg [4:0] sub2;
    reg       in2;
    always @(posedge clk) begin
        char2 <= cell1[6:0];
        effect2 <= cell1[10:8];
        case (cell1[10:8])
            3'd1:    pa2 <= bounce_p;
            3'd3:    pa2 <= ripple_p;
            3'd4:    pa2 <= spin_p[7:0] + 8'd64;      // a cosine
            3'd5, 3'd6: pa2 <= by13[11:4] - t[7:0];
            default: pa2 <= by13[11:4] + t3;
        endcase
        pb2 <= by21[11:4] - {t[6:0], 1'b0};
        spinning2 <= spin_p[9:8] == 2'b00;
        sub2 <= sub1;
        in2 <= in1;
    end

    // 3: the sines
    wire [5:0] sine_a, sine_b;
    quarter_sine of_a (.i(pa2[6] ? ~pa2[5:0] : pa2[5:0]), .value(sine_a));
    quarter_sine of_b (.i(pb2[6] ? ~pb2[5:0] : pb2[5:0]), .value(sine_b));
    reg [5:0] ma3, mb3;
    reg       na3, nb3;
    reg [6:0] char3;
    reg [2:0] effect3;
    reg       spinning3;
    reg [4:0] sub3;
    reg       in3;
    always @(posedge clk) begin
        ma3 <= sine_a;
        mb3 <= sine_b;
        na3 <= pa2[7];
        nb3 <= pb2[7];
        char3 <= char2;
        effect3 <= effect2;
        spinning3 <= spinning2;
        sub3 <= sub2;
        in3 <= in2;
    end

    // 4: where the letter's top is, how tall it is, and whether it shows its back
    wire signed [7:0] sa = na3 ? -$signed({2'b00, ma3}) : $signed({2'b00, ma3});
    wire signed [7:0] sb = nb3 ? -$signed({2'b00, mb3}) : $signed({2'b00, mb3});
    wire signed [7:0] waving = 8'sd24 + (sa >>> 2) + (sb >>> 3);
    wire [7:0] rippled = 8'sd11 + (sa >>> 4);
    wire [3:0] level = effect3 == 3'd2 ? 4'd15 :
                       effect3 == 3'd3 ? rippled[3:0] :
                       effect3 == 3'd4 ? (spinning3 ? ma3[5:2] : 4'd11) : 4'd7;
    wire [6:0] centred = 7'd38 - {2'd0, level, 1'b0};  // 40 - height / 2
    reg [6:0] top4;
    reg [3:0] level4;
    reg       back4;
    reg [6:0] char4;
    reg [2:0] effect4;
    reg [4:0] sub4;
    reg       in4;
    wire signed [7:0] gently = 8'sd14 + (sa >>> 3);
    always @(posedge clk) begin
        if (high)           // sixty lines: 32 of letter, and less room to move
            top4 <= effect3 == 3'd1 ? 7'd24 - {3'd0, ma3[5:2]} : gently[6:0];
        else
            case (effect3)
                3'd1:    top4 <= 7'd44 - {2'd0, ma3[5:1]} - {4'd0, ma3[5:3]};
                3'd2:    top4 <= 7'd8;
                3'd3, 3'd4: top4 <= centred;
                default: top4 <= waving[6:0];
            endcase
        level4 <= high ? 4'd7 : level;
        back4 <= !high && effect3 == 3'd4 && spinning3 && na3;
        char4 <= char3;
        effect4 <= effect3;
        sub4 <= sub3;
        in4 <= in3;
    end

    // 5: how far down the letter this line is
    wire [7:0] below = {1'b0, line} - {1'b0, top4};
    wire [6:0] height = {{1'b0, level4} + 5'd1, 2'b00};
    reg [5:0] rel5;
    reg       letter5;
    reg [10:0] per5;
    reg       back5;
    reg [6:0] char5;
    reg [2:0] effect5;
    reg [4:0] sub5;
    reg       in5;
    always @(posedge clk) begin
        rel5 <= below[5:0];
        letter5 <= !below[7] && below[6:0] < height;
        per5 <= per_line(level4);
        back5 <= back4;
        char5 <= char4;
        effect5 <= effect4;
        sub5 <= sub4;
        in5 <= in4;
    end

    // 6: the glyph's row: line * 8 / height
    wire [16:0] scaled = rel5 * per5;
    reg [2:0] row6;
    reg       letter6, back6;
    reg [6:0] char6;
    reg [2:0] effect6;
    reg [4:0] sub6;
    reg       in6;
    always @(posedge clk) begin
        row6 <= back5 ? ~scaled[11:9] : scaled[11:9];
        letter6 <= letter5;
        back6 <= back5;
        char6 <= char5;
        effect6 <= effect5;
        sub6 <= sub5;
        in6 <= in5;
    end
    assign glyph = {char6, row6};

    // 7: the font line arrives
    reg [10:0] x2, x3, x4, x5, x6;
    reg [2:0] row7, effect7, dot7;
    reg       letter7, back7, in7;
    always @(posedge clk) begin
        {x2, x3, x4, x5, x6} <= {x1, x2, x3, x4, x5};
        row7 <= row6;
        effect7 <= effect6;
        dot7 <= sub6[4:2];          // a font pixel is four across
        letter7 <= letter6;
        back7 <= back6;
        in7 <= in6;
    end
    // along the rules, and whether a gleam crossing the top letters, slanting,
    // is on this pixel: added up a stage early, for the clock's sake
    reg [8:0] slant = 9'd0;
    reg [7:0] along;
    reg       gleaming;
    wire [8:0] across = x6[10:2] + slant;
    always @(posedge clk) begin
        slant <= {2'd0, line} - {t[6:0], 2'b00} - {t[7:0], 1'b0};
        along <= high ? x6[10:3] - {t[6:0], 1'b0} : x6[10:3] + {t[6:0], 1'b0};
        gleaming <= across < 9'd12;
    end
    assign shown = in7;

    wire rule = line < 7'd2 || line >= (high ? 7'd58 : 7'd78);
    reg [23:0] silver;
    always @(*)
        case (row7)
            3'd0: silver = 24'hffffff; 3'd1: silver = 24'hc0fff0;
            3'd2: silver = 24'h60f0e0; 3'd3: silver = 24'h20c0c0;
            3'd4: silver = 24'he0ffff; 3'd5: silver = 24'h80e0ff;
            3'd6: silver = 24'h50b0ff; default: silver = 24'h3080e0;
        endcase
    reg [23:0] chrome;
    always @(*)
        case (row7)
            3'd0: chrome = 24'hffffff; 3'd1: chrome = 24'he0f0ff;
            3'd2: chrome = 24'ha8d0ff; 3'd3: chrome = 24'h70a8ff;
            3'd4: chrome = 24'hffffff; 3'd5: chrome = 24'hffe080;
            3'd6: chrome = 24'hffb030; default: chrome = 24'he07010;
        endcase
    always @(*)
        if (rule)
            rgb = rainbow(along);
        else if (letter7 && dots[dot7])
            case (effect7)
                3'd1:    rgb = gold_colour;
                3'd2:    rgb = chrome;
                3'd3:    rgb = ripple_colour;
                3'd4:    rgb = back7 ? 24'hff60c0 : 24'hffffff;
                3'd5:    rgb = gleaming ? 24'hffffff : silver;
                3'd6:    rgb = gleaming ? 24'hffffff : rose_colour;
                default: rgb = wave_colour;
            endcase
        else
            rgb = high ? BACK_TOP : BACK;
endmodule

// A quarter of a wave, 0..63, for the scrollers
module quarter_sine (
    input  wire [5:0] i,
    output reg  [5:0] value
);
    always @(*)
        case (i)
            6'd0 : value = 6'd1; 6'd1 : value = 6'd2; 6'd2 : value = 6'd4; 6'd3 : value = 6'd5;
            6'd4 : value = 6'd7; 6'd5 : value = 6'd8; 6'd6 : value = 6'd10; 6'd7 : value = 6'd12;
            6'd8 : value = 6'd13; 6'd9 : value = 6'd15; 6'd10: value = 6'd16; 6'd11: value = 6'd18;
            6'd12: value = 6'd19; 6'd13: value = 6'd20; 6'd14: value = 6'd22; 6'd15: value = 6'd23;
            6'd16: value = 6'd25; 6'd17: value = 6'd26; 6'd18: value = 6'd28; 6'd19: value = 6'd29;
            6'd20: value = 6'd30; 6'd21: value = 6'd32; 6'd22: value = 6'd33; 6'd23: value = 6'd34;
            6'd24: value = 6'd36; 6'd25: value = 6'd37; 6'd26: value = 6'd38; 6'd27: value = 6'd39;
            6'd28: value = 6'd41; 6'd29: value = 6'd42; 6'd30: value = 6'd43; 6'd31: value = 6'd44;
            6'd32: value = 6'd45; 6'd33: value = 6'd46; 6'd34: value = 6'd47; 6'd35: value = 6'd48;
            6'd36: value = 6'd49; 6'd37: value = 6'd50; 6'd38: value = 6'd51; 6'd39: value = 6'd52;
            6'd40: value = 6'd53; 6'd41: value = 6'd54; 6'd42: value = 6'd54; 6'd43: value = 6'd55;
            6'd44: value = 6'd56; 6'd45: value = 6'd57; 6'd46: value = 6'd57; 6'd47: value = 6'd58;
            6'd48: value = 6'd58; 6'd49: value = 6'd59; 6'd50: value = 6'd60; 6'd51: value = 6'd60;
            6'd52: value = 6'd61; 6'd53: value = 6'd61; 6'd54: value = 6'd61; 6'd55: value = 6'd62;
            6'd56: value = 6'd62; 6'd57: value = 6'd62; 6'd58: value = 6'd62; 6'd59: value = 6'd63;
            6'd60: value = 6'd63; 6'd61: value = 6'd63; 6'd62: value = 6'd63; 6'd63: value = 6'd63;
        endcase
endmodule
