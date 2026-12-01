// A kaleidoscope: the screen folded eight ways about its middle, looking at a
// tiled pattern that turns, grows, shrinks and drifts underneath.  The sound
// has no part.  After the rotating, zooming pictures and mirrored tiles of many
// demos.  "paint" at "light" is for px, py eight clocks later; the rest as
// vis_plasma.v.
module vis_kaleido (
    input  wire              clk,
    input  wire [10:0]       px,
    input  wire [9:0]        py,
    input  wire              frame,
    input  wire [11:0]       at,
    output wire [9:0]        ask,
    input  wire signed [9:0] answer,
    output reg  [23:0]       paint,
    output wire [8:0]        light
);
    // between pictures: the step across the pattern for one pixel, in 2048ths:
    // a direction that turns, times a size that breathes.  The turn, the size
    // and the drift all move every picture, and finely: a step one out is five
    // pixels at the screen's edge.
    reg [2:0] st = 3'd7;
    reg signed [9:0] cos_a = 10'sd511, sin_a = 10'sd0;
    reg [9:0] size = 10'd640;
    reg signed [11:0] step_u = 12'sd0, step_v = 12'sd0;
    wire signed [20:0] u_wide = cos_a * $signed({1'b0, size});
    wire signed [20:0] v_wide = sin_a * $signed({1'b0, size});
    wire [12:0] drift_u = {at[10:0], 2'b00};            // in quarters
    wire [12:0] drift_v = {at[9:0], 3'b000} - {1'b0, at};
    assign ask = st == 3'd0 ? at[9:0] + 10'd256 : st == 3'd1 ? at[9:0]
                 : {at[8:0], 1'b0};
    always @(posedge clk) begin
        if (frame)
            st <= 3'd0;
        else if (st != 3'd7)
            st <= st + 3'd1;
        case (st)
            3'd3: cos_a <= answer;
            3'd4: sin_a <= answer;
            3'd5: size <= 10'd640 + {answer[9], answer[9:1]} +
                          {{2{answer[9]}}, answer[9:2]};
            3'd6: begin
                step_u <= u_wide[19:8];
                step_v <= v_wide[19:8];
            end
            default: ;
        endcase
    end

    // 1: from the middle; 2: folded, so that "along" is the longer
    reg [9:0] ax, ay, along, aside;
    always @(posedge clk) begin
        ax <= px > 11'd640 ? px[9:0] - 10'd640 : 10'd640 - px[9:0];
        ay <= py > 10'd350 ? py - 10'd350 : 10'd350 - py;
        along <= ax > ay ? ax : ay;
        aside <= ax > ay ? ay : ax;
    end
    // 3: four products; 4: turned; 5: quarters of a texel, drifted
    // ("syn_preserve" keeps these, and so the sums on them, out of
    // multiply-and-accumulate blocks, which Gowin 1.9.11.03 built wrongly:
    // see qoa_decoder.v.  Checked as built by sim/netlist_visuals.sh)
    reg signed [22:0] p0 /* synthesis syn_preserve=1 */;
    reg signed [22:0] p1 /* synthesis syn_preserve=1 */;
    reg signed [22:0] p2 /* synthesis syn_preserve=1 */;
    reg signed [22:0] p3 /* synthesis syn_preserve=1 */;
    reg signed [23:0] u4, v4;
    reg [12:0] u5, v5;
    always @(posedge clk) begin
        p0 <= $signed({1'b0, along}) * step_u;
        p1 <= $signed({1'b0, aside}) * step_v;
        p2 <= $signed({1'b0, along}) * step_v;
        p3 <= $signed({1'b0, aside}) * step_u;
        u4 <= p0 - p1;
        v4 <= p2 + p3;
        u5 <= u4[21:9] + drift_u;
        v5 <= v4[21:9] + drift_v;
    end
    // 6: the place in a tile 128 texels square, from its middle; 7: the shapes
    reg [8:0] from_u, from_v;
    reg [1:0] tile6;
    always @(posedge clk) begin
        from_u <= u5[8] ? {1'b0, u5[7:0]} : 9'd256 - {1'b0, u5[7:0]};
        from_v <= v5[8] ? {1'b0, v5[7:0]} : 9'd256 - {1'b0, v5[7:0]};
        tile6 <= {u5[10] ^ v5[10], u5[9] ^ v5[9]};
    end
    wire [9:0] diamond = {1'b0, from_u} + {1'b0, from_v};
    wire [8:0] square = from_u > from_v ? from_u : from_v;
    reg [2:0] which;            // of eight colours
    reg [3:0] shade;
    always @(posedge clk) begin
        if (diamond < 10'd88) begin
            which <= {2'b00, tile6[1]};                 // jewel: gold or rose
            shade <= 4'd15 - diamond[6:3];
        end else if (square < 9'd120) begin
            which <= 3'd2 + {2'b00, tile6[0]};
            shade <= {1'b1, square[4:2]};
        end else if (diamond[6]) begin
            which <= 3'd4 + {2'b00, tile6[1]};
            shade <= {1'b1, diamond[5:3]};
        end else begin
            which <= 3'd6 + {2'b00, tile6[0] ^ tile6[1]};
            shade <= {1'b0, 1'b1, square[5:4]};
        end
    end
    // 8: the colour and its light
    reg [4:0] shaded;
    always @(posedge clk) begin
        case (which)
            3'd0: paint <= 24'hffc040; 3'd1: paint <= 24'hff5090;
            3'd2: paint <= 24'h40e0d0; 3'd3: paint <= 24'h9060ff;
            3'd4: paint <= 24'h2060e0; 3'd5: paint <= 24'hc02870;
            3'd6: paint <= 24'h40208a; default: paint <= 24'h106078;
        endcase
        shaded <= {1'b0, shade} + 5'd1;
    end
    assign light = {shaded, 4'd0};
endmodule
