// A twister: a square column that winds like a corkscrew, swinging to the side
// and nearer and farther, seen with perspective; each face striped, and lit by
// how squarely it faces and how near it is.  The sound has no part.  A line's
// corners and lights are worked out in the blanking before it, one multiplier
// serving for all.  "paint" at "light" is for px, py three clocks later;
// "coming" is the next line; "at" the picture's number and "t" the frames
// since; "ask" goes to the shared wave, whose "answer" is three clocks behind.
module vis_twister (
    input  wire              clk,
    input  wire [10:0]       x,
    input  wire [10:0]       px,
    input  wire [9:0]        py,
    input  wire [9:0]        coming,
    input  wire              frame,
    input  wire              active,    // it is the one showing
    input  wire [11:0]       t,
    input  wire [11:0]       at,
    output wire [9:0]        ask,
    input  wire signed [9:0] answer,
    output reg  [23:0]       paint,
    output reg  [8:0]        light
);
    // how much it twists, in angle's 1024ths a 1024 lines: a slow wave, taken
    // half way between its steps every other picture so that it creeps.  Asked
    // for at the start of the line the picture changes on: "earlier" is the
    // number of the picture before
    reg signed [12:0] twist = 13'sd0;
    reg [11:0] earlier = 12'd0;
    wire [12:0] later = {1'b0, earlier} + 13'd1;
    reg changed = 1'b0;
    reg signed [9:0] first_half;
    wire signed [10:0] halves = first_half + answer;
    always @(posedge clk) begin
        if (frame) begin
            earlier <= at;
            changed <= 1'b1;
        end
        if (x == 11'd6)
            first_half <= answer;
        if (x == 11'd15 && changed) begin
            changed <= 1'b0;
            if (active)
                twist <= $signed({halves[10], halves, 1'b0});
        end
    end

    // the blanking: one clock a step from x = 1290.  0..2 the angle's part from
    // the line; 2..7 the wave asked for the swing (aside, toward) and the four
    // corners, each answer three steps behind: 5..10; 11..16 the corners'
    // places; 16..21 the faces' light.  They then stand until the next
    // blanking; at 1630 what follows from them is worked out
    wire [10:0] step = x - 11'd1290;
    wire        working = x >= 11'd1290 && x < 11'd1312;
    reg signed [10:0] rel;              // the line from the middle one
    always @(posedge clk)
        rel <= $signed({1'b0, coming}) - 11'sd350;
    reg [9:0] angle, along;
    reg signed [9:0] aside, toward;
    reg signed [9:0] r0, r1, r2, r3;    // the corners' places on the circle
    reg [9:0] phase;
    assign ask = phase;
    always @(*)
        if (!working)
            phase = x[3] ? later[10:1] : earlier[10:1];
        else
            case (step[4:0])
                5'd2: phase = along;
                5'd3: phase = along + 10'd256;
                5'd5: phase = angle + 10'd256;
                5'd6: phase = angle + 10'd512;
                5'd7: phase = angle + 10'd768;
                default: phase = angle;
            endcase

    // 45 / 128 of the wave, to the nearest
    wire signed [16:0] wide = answer;
    wire signed [16:0] scaled = (wide <<< 5) + (wide <<< 3) + (wide <<< 2) +
                                wide + 17'sd64;
    wire signed [9:0] on_circle = scaled[16:7];
    // (a bit wider than the wave: at its top the sum passes 511)
    wire signed [10:0] raised = answer + 11'sd2;
    wire signed [9:0] eased = raised >>> 2;

    // the multiplier.  ("syn_preserve" keeps its register, and so the adding,
    // out of a multiply-and-accumulate block: see qoa_decoder.v)
    reg signed [12:0] ma = 13'sd0;
    reg signed [10:0] mb = 11'sd0;
    reg signed [23:0] product /* synthesis syn_preserve=1 */;
    always @(posedge clk)
        product <= ma * mb;

    // a corner: its place to the side, shown larger the nearer it is, which its
    // neighbour's place to the side says
    function [10:0] size(input signed [9:0] next);
        reg signed [10:0] near;
        begin
            near = toward + next;
            size = $signed(11'sd256) + (near >>> 2);
        end
    endfunction
    wire signed [23:0] placed = product + 24'sd128;
    wire signed [11:0] corner = 12'sd640 + $signed(placed[19:8]);
    // a face's light before nearness: its width on the circle
    function [12:0] facing(input signed [9:0] from_r, input signed [9:0] to_r);
        reg signed [12:0] width, three, faces;
        begin
            width = to_r - from_r;
            three = width + (width <<< 1);
            faces = three >>> 2;
            facing = faces > 13'sd192 ? 13'sd256 : 13'sd64 + faces;
        end
    endfunction
    wire signed [10:0] far_up = toward + 11'sd256;          // 0..511
    wire [10:0] deep = 11'd128 + {4'd0, far_up[8:2]};       // 128..255

    reg signed [11:0] k0, k1, k2, k3;
    reg [8:0] lit_by [0:3];
    always @(posedge clk)
        if (working)
            case (step[4:0])
                5'd0: begin
                    ma <= twist; mb <= rel;
                    along <= {coming[8:0], 1'b0} + {at[6:0], 3'b000};
                end
                5'd2: angle <= {at[7:0], 2'b00} + product[19:10];
                5'd5: aside <= eased;
                5'd6: toward <= answer >>> 1;
                5'd7: r0 <= on_circle;
                5'd8: r1 <= on_circle;
                5'd9: r2 <= on_circle;
                5'd10: r3 <= on_circle;
                5'd11: begin ma <= aside + r0; mb <= size(r1); end
                5'd12: begin ma <= aside + r1; mb <= size(r2); end
                5'd13: begin ma <= aside + r2; mb <= size(r3); k0 <= corner; end
                5'd14: begin ma <= aside + r3; mb <= size(r0); k1 <= corner; end
                5'd15: k2 <= corner;
                5'd16: begin ma <= facing(r0, r1); mb <= deep; k3 <= corner; end
                5'd17: begin ma <= facing(r1, r2); mb <= deep; end
                5'd18: begin ma <= facing(r2, r3); mb <= deep; lit_by[0] <= product[16:8]; end
                5'd19: begin ma <= facing(r3, r0); mb <= deep; lit_by[1] <= product[16:8]; end
                5'd20: lit_by[2] <= product[16:8];
                5'd21: lit_by[3] <= product[16:8];
                default: ;
            endcase

    // each face: its edges at a quarter, half and three quarters, and where its
    // bright edges end and begin
    reg signed [11:0] q1 [0:3], q2 [0:3], q3 [0:3], lip [0:3], hem [0:3];
    wire signed [11:0] from [0:3], to [0:3], width [0:3];
    assign from[0] = k0, from[1] = k1, from[2] = k2, from[3] = k3;
    assign to[0] = k1, to[1] = k2, to[2] = k3, to[3] = k0;
    genvar i;
    generate for (i = 0; i < 4; i = i + 1) begin : face
        assign width[i] = to[i] - from[i];
        always @(posedge clk)
            if (x == 11'd1630) begin
                q1[i] <= from[i] + (width[i] >>> 2);
                q2[i] <= from[i] + (width[i] >>> 1);
                q3[i] <= from[i] + (width[i] >>> 1) + (width[i] >>> 2);
                lip[i] <= from[i] + 12'sd2;
                hem[i] <= to[i] - 12'sd2;
            end
    end endgenerate

    // 1: which faces the pixel is in, and past which of their edges
    wire signed [11:0] here = $signed({1'b0, px});
    reg [3:0] in_face, past1, past2, past3, brink;
    reg [10:0] x1;
    integer j;
    always @(posedge clk) begin
        for (j = 0; j < 4; j = j + 1) begin
            in_face[j] <= here >= from[j] && here < to[j];
            past1[j] <= here >= q1[j];
            past2[j] <= here >= q2[j];
            past3[j] <= here >= q3[j];
            brink[j] <= here < lip[j] || here >= hem[j];
        end
        x1 <= px;
    end
    // 2: the face and stripe
    wire [1:0] n = in_face[0] ? 2'd0 : in_face[1] ? 2'd1 : in_face[2] ? 2'd2 : 2'd3;
    wire [1:0] stripe = past3[n] ? 2'd3 : past2[n] ? 2'd2 : past1[n] ? 2'd1 : 2'd0;
    reg [23:0] face_paint;
    reg [8:0]  face_light;
    reg        on2, edge2;
    reg [10:0] x2;
    always @(posedge clk) begin
        case ({n, stripe})
            4'h0: face_paint <= 24'hf0e0d0; 4'h1: face_paint <= 24'hd0a890;
            4'h2: face_paint <= 24'h704830; 4'h3: face_paint <= 24'ha89878;
            4'h4: face_paint <= 24'h40c0b0; 4'h5: face_paint <= 24'he0f0e0;
            4'h6: face_paint <= 24'h208080; 4'h7: face_paint <= 24'h104848;
            4'h8: face_paint <= 24'hffb040; 4'h9: face_paint <= 24'h804010;
            4'ha: face_paint <= 24'hffe0a0; 4'hb: face_paint <= 24'hc06820;
            4'hc: face_paint <= 24'he080a0; 4'hd: face_paint <= 24'h802858;
            4'he: face_paint <= 24'hffd0e0; default: face_paint <= 24'hb04878;
        endcase
        face_light <= lit_by[n];
        on2 <= in_face != 4'd0;
        edge2 <= brink[n];
        x2 <= x1;
    end
    // 3: the column, its bright edges, or behind it slow slanting bands
    wire [10:0] slope = x2 + {1'b0, py} + {1'b0, t[9:0]};
    always @(posedge clk) begin
        paint <= !on2 ? (slope[6] ? 24'h14101c : 24'h0c0a14) :
                 edge2 ? 24'hfff8f0 : face_paint;
        light <= on2 ? face_light : 9'd256;
    end
endmodule
