// An oscilloscope: the sound's two channels as two glowing lines across a faint
// grid, the left above in cyan, the right below in rose.  Reacts to the sound.
//
// The samples (lightly smoothed) are caught from where the sum next rises
// through nothing, or after 400 samples without that: 321 of them, 6.7 ms, into
// the half of a block memory not being shown; the halves change over between
// pictures.  Each is four pixels wide, with straight lines between.
// "paint" is for px, py twelve clocks later.
module vis_scope (
    input  wire        clk,
    input  wire [10:0] x,            // the picture's, for the grid
    input  wire [10:0] px,
    input  wire [9:0]  py,
    input  wire        frame,
    input  wire        clk_audio,    // rises once a sample, after left and right
    input  wire [15:0] left,
    input  wire [15:0] right,
    output wire        we,           // the shared memory, {half, sample}: the
    output wire [9:0]  waddr,        // left side in the first, the right in the
    output wire [15:0] wdata,        // second
    output wire [9:0]  raddr,
    input  wire [15:0] rdata,
    output reg  [23:0] paint
);
    // ---- catching ----
    reg signed [17:0] fl = 18'sd0, fr = 18'sd0;
    wire signed [17:0] in_l = {left, 2'b00}, in_r = {right, 2'b00};
    wire signed [18:0] off_l = in_l - fl, off_r = in_r - fr;
    wire signed [18:0] both = fl + fr;
    reg        was = 1'b0, fresh = 1'b0, below = 1'b0;
    reg        armed = 1'b1, filling = 1'b0, full = 1'b0, show = 1'b0;
    reg [8:0]  n = 9'd0, waited = 9'd0;
    wire       rising = below && !both[18];
    wire       start = fresh && armed && (rising || waited == 9'd400);
    wire       store = fresh && (start || filling);
    // twice the sound's height, and held at the ends of the scale
    function [7:0] tall(input [17:0] v);
        tall = v[17] != v[16] ? {v[17], {7{!v[17]}}} : v[16:9];
    endfunction
    assign we = store;
    assign waddr = {!show, start ? 9'd0 : n};
    assign wdata = {tall(fr), tall(fl)};

    always @(posedge clk) begin
        was <= clk_audio;
        fresh <= clk_audio && !was;
        if (clk_audio && !was) begin
            fl <= fl + (off_l >>> 2);
            fr <= fr + (off_r >>> 2);
        end
        if (fresh) begin
            below <= both[18];
            if (start) begin
                armed <= 1'b0;
                filling <= 1'b1;
                n <= 9'd1;
            end else if (filling) begin
                n <= n + 9'd1;
                if (n == 9'd320) begin
                    filling <= 1'b0;
                    full <= 1'b1;
                end
            end else if (armed)
                waited <= waited + 9'd1;
        end
        if (frame && full) begin
            show <= !show;
            full <= 1'b0;
            armed <= 1'b1;
            waited <= 9'd0;
        end
    end

    // ---- showing ----
    // the two samples a pixel lies between, one read on its first pixel and one
    // on its third, in hand five clocks after the first
    wire [8:0] here = px[10:2];
    assign raddr = {show, px[1] ? here + 9'd1 : here};
    reg [15:0] first = 16'd0, second = 16'd0;    // left in the upper halves
    reg [15:0] a = 16'd0, b = 16'd0;
    reg [1:0]  part1, part2, part3, part4, part5;
    always @(posedge clk) begin
        if (part1 == 2'd0)
            first <= {rdata[7:0], rdata[15:8]};
        if (part1 == 2'd2)
            second <= {rdata[7:0], rdata[15:8]};
        if (part1 == 2'd3) begin
            a <= first;
            b <= second;
        end
        {part1, part2, part3, part4, part5} <=
            {px[1:0], part1, part2, part3, part4};
    end
    // 6: where each line is at the pixel's near edge, in 1/4s of a sample step
    // (the far edge is the next pixel's near one)
    function signed [11:0] along(input signed [7:0] p, input signed [7:0] r,
                                 input [1:0] f);
        reg signed [8:0] d;
        begin
            d = r - p;
            along = (p <<< 2) + (f[1] ? d <<< 1 : 12'sd0) + (f[0] ? d : 12'sd0);
        end
    endfunction
    reg signed [11:0] l0, r0;
    always @(posedge clk) begin
        l0 <= along(a[15:8], b[15:8], part5);
        r0 <= along(a[7:0], b[7:0], part5);
    end
    // 7: lines of the picture, one and a quarter to a step; 8: the next pixel's
    // beside it; 9: low and high
    function [9:0] height(input signed [11:0] v, input [9:0] middle);
        reg signed [14:0] scaled;
        begin
            scaled = v + (v <<< 2);
            height = middle - scaled[13:4];
        end
    endfunction
    reg [9:0] ly, ly0, ry, ry0, llo, lhi, rlo, rhi;
    always @(posedge clk) begin
        ly <= height(l0, 10'd220);
        ry <= height(r0, 10'd480);
        ly0 <= ly;
        ry0 <= ry;
        llo <= ly0 < ly ? ly0 : ly;
        lhi <= ly0 < ly ? ly : ly0;
        rlo <= ry0 < ry ? ry0 : ry;
        rhi <= ry0 < ry ? ry : ry0;
    end
    // 10: how far the pixel is from each; 11: how bright
    reg [9:0] ld, rd;
    reg [1:0] lg, rg;
    always @(posedge clk) begin
        ld <= py < llo ? llo - py : py > lhi ? py - lhi : 10'd0;
        rd <= py < rlo ? rlo - py : py > rhi ? py - rhi : 10'd0;
        lg <= ld < 10'd2 ? 2'd3 : ld < 10'd5 ? 2'd2 : ld < 10'd12 ? 2'd1 : 2'd0;
        rg <= rd < 10'd2 ? 2'd3 : rd < 10'd5 ? 2'd2 : rd < 10'd12 ? 2'd1 : 2'd0;
    end
    // 12: the colour, over the grid (a line has one py, and the pixel painted
    // now is the one four behind the picture's)
    wire ruled = x[5:0] == 6'd4 || py[5:0] == 6'd30;
    always @(posedge clk)
        if (lg >= rg && lg != 2'd0)
            paint <= lg == 2'd3 ? 24'he0ffff : lg == 2'd2 ? 24'h20c0d0 : 24'h084858;
        else if (rg != 2'd0)
            paint <= rg == 2'd3 ? 24'hffe0f0 : rg == 2'd2 ? 24'he03888 : 24'h581034;
        else
            paint <= ruled ? 24'h0c2418 : 24'h02060a;
endmodule
