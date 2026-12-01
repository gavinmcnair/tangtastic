// Plasma: four waves added (across, down, slanting, and out from a wandering
// centre), the sum cut into bands of colour, vivid and deep by turns, each lit
// along one edge and shaded towards the other, so that they stay distinct.  All
// of it moves every picture; the sound has no part.
//
// "paint" at "light" (256ths) is for px, py ten clocks later.  "ask" goes to the
// shared wave, whose "answer" is three clocks behind.
module vis_plasma (
    input  wire              clk,
    input  wire [10:0]       x,
    input  wire [9:0]        coming,
    input  wire [10:0]       px,
    input  wire [9:0]        py,
    input  wire              frame,     // one clock between pictures
    input  wire [11:0]       at,        // the picture's number
    output wire [9:0]        ask,
    input  wire signed [9:0] answer,
    output wire [23:0]       paint,
    output wire [8:0]        light
);
    wire [9:0] slow = {at[8:0], 1'b0}, quick = {at[7:0], 2'b00};

    // between pictures where the centre is; between lines the wave that goes
    // down the screen, which a line has only one value of
    reg [2:0] st = 3'd7;
    reg [10:0] centre_x = 11'd640;
    reg [9:0]  centre_y = 10'd350;
    reg signed [7:0] down = 8'sd0;
    reg [9:0] its_phase = 10'd0;
    always @(posedge clk)
        if (x == 11'd1289)
            its_phase <= {coming[7:0], 2'b00} - slow;
    assign ask = x >= 11'd1290 ? its_phase :
                 st == 3'd0 ? {at[8:0], 1'b0} : at[9:0] + 10'd256;
    always @(posedge clk) begin
        if (frame)
            st <= 3'd0;
        else if (st != 3'd7)
            st <= st + 3'd1;
        if (st == 3'd3)
            centre_x <= 11'd640 + {{2{answer[9]}}, answer[9:1]};
        if (st == 3'd4)
            centre_y <= 10'd350 + {{2{answer[9]}}, answer[9:2]};
        if (x == 11'd1293)
            down <= answer[9:2];
    end

    // 1: how far from the centre, each way
    reg [10:0] ax, ay, x1;
    reg [9:0]  y1;
    always @(posedge clk) begin
        ax <= px > centre_x ? px - centre_x : centre_x - px;
        ay <= py > centre_y ? {1'b0, py - centre_y} : {1'b0, centre_y - py};
        x1 <= px;
        y1 <= py;
    end
    // 2: two phases, and the distance near enough: the longer and 3/8 of the
    // shorter; 3: the third
    wire [10:0] longer = ax > ay ? ax : ay, shorter = ax > ay ? ay : ax;
    reg [11:0] far;
    reg [9:0]  qa, qc, pa, pc, pd;
    always @(posedge clk) begin
        far <= {1'b0, longer} + {3'd0, shorter[10:2]} + {4'd0, shorter[10:3]};
        qa <= {x1[8:0], 1'b0} + quick;
        qc <= x1[9:0] + y1 + slow;
        pa <= qa;
        pc <= qc;
        pd <= {far[8:0], 1'b0} - quick;
    end
    // 4..6: the waves; 7, 8: their sum
    wire signed [7:0] wa, wc, wd;
    vis_wave sa (.clk(clk), .phase(pa), .value(wa), .fine());
    vis_wave sc (.clk(clk), .phase(pc), .value(wc), .fine());
    vis_wave sd (.clk(clk), .phase(pd), .value(wd), .fine());
    reg signed [8:0] ab, cd;
    reg signed [9:0] sum;
    always @(posedge clk) begin
        ab <= wa + down;
        cd <= wc + wd;
        sum <= ab + cd;
    end
    // 9: moved on through the colours; 10: the band's colour and its light
    reg [9:0] hue;
    always @(posedge clk)
        hue <= sum + slow;
    wire [5:0] place = hue[5:0];
    reg [23:0] band;
    reg [4:0]  shade;
    reg        glint;
    always @(posedge clk) begin
        case (hue[9:6])
            4'h0: band <= 24'hff2060; 4'h1: band <= 24'h50082c;
            4'h2: band <= 24'hff8000; 4'h3: band <= 24'h50200c;
            4'h4: band <= 24'hffd820; 4'h5: band <= 24'h20480c;
            4'h6: band <= 24'h30e850; 4'h7: band <= 24'h06443c;
            4'h8: band <= 24'h00d0e8; 4'h9: band <= 24'h082c58;
            4'ha: band <= 24'h2870ff; 4'hb: band <= 24'h181460;
            4'hc: band <= 24'h8838f8; 4'hd: band <= 24'h300c58;
            4'he: band <= 24'he028c8; default: band <= 24'h500848;
        endcase
        glint <= place < 6'd4;
        shade <= 5'd16 - {2'b00, place[5:3]};
    end
    // lit, or half-way to white along the edge
    assign paint = glint ? {1'b1, band[23:17], 1'b1, band[15:9], 1'b1, band[7:1]}
                         : band;
    assign light = glint ? 9'd256 : {shade, 4'd0};
endmodule
