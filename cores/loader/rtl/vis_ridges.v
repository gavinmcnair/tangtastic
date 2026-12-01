// Ridges: the music as a landscape.  The front ridge rises and falls with the
// eight bands of pitch, the lowest in the middle; every eleventh picture it is
// left behind and rolls away up the screen with those before it, ten in all,
// each hiding what lies beyond.  Reacts to the sound; every motion is eased.
// "paint" is for px, py twelve clocks later.
module vis_ridges (
    input  wire        clk,
    input  wire [10:0] px,
    input  wire [9:0]  py,
    input  wire        frame,
    input  wire [31:0] levels,
    output reg  [23:0] paint
);
    // ---- the ridges, moved between pictures ----
    // A ridge is eight heights of 0..60, one for each band, in a little memory
    // of its own so that all ten can be looked at together.  In the eight clocks
    // after "frame" the front one follows the sound, and when the ridges move
    // each takes the one in front of it, all together, band by band.
    reg [3:0] band = 4'd8;              // being moved; 8: none
    reg [3:0] since = 4'd0;
    reg       moving = 1'b0;
    always @(posedge clk)
        if (frame) begin
            band <= 4'd0;
            moving <= since == 4'd10;
            since <= since == 4'd10 ? 4'd0 : since + 4'd1;
        end else if (!band[3])
            band <= band + 4'd1;
    wire changing = !band[3];

    // the front one follows by a quarter of the way each picture, in quarters
    reg [7:0] eased [0:7] /* synthesis syn_ramstyle = "distributed_ram" */;
    integer i;
    initial for (i = 0; i < 8; i = i + 1) eased[i] = 8'd0;
    wire [7:0] was = eased[band[2:0]];
    // music's levels mostly lie from 7 to 13: those above 5 are spread over the
    // whole height, six for each
    wire [3:0] level = levels[{band[2:0], 2'b00} +: 4];
    wire [3:0] over = level > 4'd5 ? level - 4'd5 : 4'd0;
    wire [7:0] toward = {over, 4'b0000} + {1'b0, over, 3'b000};     // 0..240
    wire signed [9:0] gap = $signed({2'b00, toward}) - $signed({2'b00, was});
    wire [7:0] now = was + gap[9:2];
    always @(posedge clk)
        if (changing)
            eased[band[2:0]] <= now;

    // ---- the picture ----
    // 1: along the line: points 64 apart from x 96, seventeen gaps
    wire [10:0] along = px - 11'd96;
    reg [4:0] seg;
    reg [4:0] part;
    reg       shown;
    always @(posedge clk) begin
        seg <= along[10:6];
        part <= along[5:1];
        shown <= px >= 11'd96 && px < 11'd1184;
    end
    // 2: the band at each end of the gap (none at the screen's two ends), and
    // how far between, rounded off at both
    function [3:0] point(input [4:0] n);        // {there, band}
        reg [4:0] left_of, right_of;
        begin
            left_of = 5'd8 - n;
            right_of = n - 5'd9;
            point = n == 5'd0 || n >= 5'd17 ? 4'd0 :
                    n <= 5'd8 ? {1'b1, left_of[2:0]} : {1'b1, right_of[2:0]};
        end
    endfunction
    reg [3:0] left2, right2;
    reg [5:0] share2;
    always @(posedge clk) begin
        left2 <= shown ? point(seg) : 4'd0;
        right2 <= shown ? point(seg + 5'd1) : 4'd0;
        case (part)
            5'd0: share2 <= 6'd0; 5'd1: share2 <= 6'd0; 5'd2: share2 <= 6'd0; 5'd3: share2 <= 6'd1;
            5'd4: share2 <= 6'd1; 5'd5: share2 <= 6'd2; 5'd6: share2 <= 6'd3; 5'd7: share2 <= 6'd4;
            5'd8: share2 <= 6'd5; 5'd9: share2 <= 6'd6; 5'd10: share2 <= 6'd7; 5'd11: share2 <= 6'd9;
            5'd12: share2 <= 6'd10; 5'd13: share2 <= 6'd12; 5'd14: share2 <= 6'd13; 5'd15: share2 <= 6'd15;
            5'd16: share2 <= 6'd16; 5'd17: share2 <= 6'd17; 5'd18: share2 <= 6'd19; 5'd19: share2 <= 6'd20;
            5'd20: share2 <= 6'd22; 5'd21: share2 <= 6'd23; 5'd22: share2 <= 6'd25; 5'd23: share2 <= 6'd26;
            5'd24: share2 <= 6'd27; 5'd25: share2 <= 6'd28; 5'd26: share2 <= 6'd29; 5'd27: share2 <= 6'd30;
            5'd28: share2 <= 6'd31; 5'd29: share2 <= 6'd31; 5'd30: share2 <= 6'd32; 5'd31: share2 <= 6'd32;
        endcase
    end
    // 3..6: each ridge's height here, and how far below it the pixel is; 8: with
    // the columns each side, so that its line is unbroken however steep.  A line
    // has one py, so "rel" needs no stages of its own.
    reg [5:0] share3;
    always @(posedge clk)
        share3 <= share2;
    // how far py is below the front ridge's foot
    wire [9:0] rise = {4'd0, since, 2'b00};
    reg signed [11:0] rel;
    always @(posedge clk)
        rel <= $signed({2'b00, py}) - 12'sd612 + $signed({2'b00, rise});
    reg [9:0] below, on, edge_of;
    // what each ridge holds of the band moving, for the one behind to take
    wire [5:0] held [0:9];
    genvar r;
    generate for (r = 0; r < 10; r = r + 1) begin : each
        // two copies, to be read at both ends of a gap at once
        reg [5:0] left_end [0:7] /* synthesis syn_ramstyle = "distributed_ram" */;
        reg [5:0] right_end [0:7] /* synthesis syn_ramstyle = "distributed_ram" */;
        integer k;
        initial for (k = 0; k < 8; k = k + 1) begin
            left_end[k] = 6'd0;
            right_end[k] = 6'd0;
        end
        wire [5:0] seen = left_end[changing ? band[2:0] : left2[2:0]];
        wire [5:0] other = right_end[right2[2:0]];
        assign held[r] = seen;
        wire       take = changing && (r == 0 || moving);
        wire [5:0] taken = r == 0 ? now[7:2] : held[r == 0 ? 0 : r - 1];
        always @(posedge clk)
            if (take) begin
                left_end[band[2:0]] <= taken;
                right_end[band[2:0]] <= taken;
            end
        // the height, with the ridge's place up the screen: 44 each, which is 22
        // in the units of the ends
        localparam [8:0] UP = 9'd22 * r;
        reg [5:0] a3, b3;
        reg [8:0] a4;
        reg signed [13:0] more4;
        reg [10:0] h5;
        reg signed [11:0] d6;
        reg       neg7, lt3, lt20, was2, before2;
        wire signed [6:0] climb = $signed({1'b0, b3}) - $signed({1'b0, a3});
        wire signed [14:0] sum = $signed({1'b0, a4, 5'b00000}) + more4;
        wire       lt2 = d6 < 12'sd2;
        always @(posedge clk) begin
            a3 <= left2[3] ? seen : 6'd0;
            b3 <= right2[3] ? other : 6'd0;
            a4 <= {3'd0, a3} + UP;
            more4 <= climb * $signed({1'b0, share3});
            h5 <= sum[14:4];
            d6 <= rel + $signed({1'b0, h5});
            // 7: what is known of this column, and of the one before
            neg7 <= d6[11];
            lt3 <= d6 < 12'sd3;
            lt20 <= d6 < 12'sd20;
            was2 <= lt2;
            before2 <= was2;
            below[r] <= !neg7;                                       // 8
            on[r] <= !neg7 && (lt3 || lt2 || before2);
            edge_of[r] <= !neg7 && lt20;
        end
    end endgenerate
    // 9: the nearest ridge that hides the pixel, in each five; 10: of both
    reg [2:0] who_a, who_b;
    reg       any_a, any_b, line_a, line_b, rim_a, rim_b;
    wire [2:0] first_a = below[0] ? 3'd0 : below[1] ? 3'd1 : below[2] ? 3'd2 :
                         below[3] ? 3'd3 : 3'd4;
    wire [2:0] first_b = below[5] ? 3'd0 : below[6] ? 3'd1 : below[7] ? 3'd2 :
                         below[8] ? 3'd3 : 3'd4;
    always @(posedge clk) begin
        who_a <= first_a;
        any_a <= below[4:0] != 5'd0;
        line_a <= on[first_a];
        rim_a <= edge_of[first_a];
        who_b <= first_b;
        any_b <= below[9:5] != 5'd0;
        line_b <= on[4'd5 + first_b];
        rim_b <= edge_of[4'd5 + first_b];
    end
    reg [3:0] who9;
    reg       any9, line9, rim9;
    always @(posedge clk) begin
        who9 <= any_a ? {1'b0, who_a} : 4'd5 + who_b;
        any9 <= any_a || any_b;
        line9 <= any_a ? line_a : line_b;
        rim9 <= any_a ? rim_a : rim_b;
    end
    // 11: its colour; 12: line, rim, slope or sky; the furthest dims as it goes
    reg [23:0] tint;
    reg        any10, line10, rim10;
    reg [1:0]  fade10;
    always @(posedge clk) begin
        case (who9)
            4'd0: tint <= 24'h60ffff; 4'd1: tint <= 24'h48e8ff;
            4'd2: tint <= 24'h48c8ff; 4'd3: tint <= 24'h58a8ff;
            4'd4: tint <= 24'h7090ff; 4'd5: tint <= 24'h9078ff;
            4'd6: tint <= 24'hb868f0; 4'd7: tint <= 24'hd858d8;
            4'd8: tint <= 24'hf048b8; default: tint <= 24'hff4090;
        endcase
        any10 <= any9;
        line10 <= line9;
        rim10 <= rim9;
        fade10 <= who9 != 4'd9 || since < 4'd5 ? 2'd0 : since < 4'd8 ? 2'd1 : 2'd2;
    end
    wire [23:0] half = {1'b0, tint[23:17], 1'b0, tint[15:9], 1'b0, tint[7:1]};
    wire [23:0] quarter = {2'b0, tint[23:18], 2'b0, tint[15:10], 2'b0, tint[7:2]};
    wire [23:0] rim = {3'b0, tint[23:19], 3'b0, tint[15:11], 3'b0, tint[7:3]};
    wire [23:0] slope = {4'b0, tint[23:20], 4'b0, tint[15:12], 4'b0, tint[7:4]};
    wire [7:0] dusk = 8'd16 + {2'b00, py[9:4]};
    always @(posedge clk) begin
        paint <= !any10 ? {8'd4, 8'd2, dusk} :
               line10 ? (fade10 == 2'd0 ? tint : fade10 == 2'd1 ? half : quarter) :
               rim10 ? rim : slope;
    end
endmodule
