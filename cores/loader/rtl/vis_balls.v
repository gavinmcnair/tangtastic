// Eighty-one shaded balls in space: the plane of dots of After Burner's attract
// mode and many demos, turning, rippling and changing from shape to shape.  The
// sound has no part.
//
// Where the balls are is worked out by the menu program (fw/balls.c), a picture
// ahead: it writes them here, furthest first, with their four colours, and says
// so; they are taken up between two pictures.  There are two tables of balls,
// the one being shown and the one being written.
// While a line is shown, the next is drawn into the other of the two shared
// memories: each ball that crosses it, one pixel a clock, later over earlier.
// As a line is shown its memory is wiped behind it.
//
// "paint" at "light" (256ths) is for px, py three clocks later; the window is
// px 128..1151.
module vis_balls (
    input  wire              clk,
    input  wire [10:0]       x,
    input  wire [9:0]        coming,
    input  wire [10:0]       px,
    input  wire [9:0]        py,
    input  wire              frame,
    input  wire              put,       // from the program, one clock: word
    input  wire [7:0]        put_at,    // 0..80 a ball (x 10:0, y 21:11,
    input  wire [31:0]       put_word,  // radius 26:22, colour 28:27), 128..131
    output reg               pending,   // a colour, 132 take them all up; set
    output wire [1:0]        we,        // from then until they are.
    output wire [19:0]       waddr,     // The shared memory: a line of x in
    output wire [15:0]       wdata,     // each, by the line's parity; a pixel is
    output wire [9:0]        raddr,     // a colour and how lit, 0 empty
    input  wire [15:0]       rdata,
    output reg  [23:0]       paint,
    output reg  [8:0]        light
);
    // ---- what the program gives ----
    reg        shown = 1'b0;            // which table
    reg [28:0] ball [0:255];
    reg [23:0] colour [0:3], next_colour [0:3];
    initial pending = 1'b0;
    always @(posedge clk) begin
        if (put && !put_at[7])
            ball[{~shown, put_at[6:0]}] <= put_word[28:0];
        if (put && put_at[7:2] == 6'b100000)
            next_colour[put_at[1:0]] <= put_word[23:0];
        if (frame && pending) begin
            shown <= ~shown;
            colour[0] <= next_colour[0];
            colour[1] <= next_colour[1];
            colour[2] <= next_colour[2];
            colour[3] <= next_colour[3];
            pending <= 1'b0;
        end
        if (put && put_at == 8'd132)
            pending <= 1'b1;
    end

    // ---- the multiplier ----
    reg signed [11:0] ma = 12'sd0, mb = 12'sd0;
    wire signed [23:0] m = ma * mb;

    // ---- a line ----
    localparam [3:0] IDLE = 4'd0, FETCH = 4'd1, DIFF = 4'd2, TEST = 4'd3,
                     ONE = 4'd4, TWO = 4'd5, THREE = 4'd6, FOUR = 4'd7,
                     FIVE = 4'd8, SPAN = 4'd9;
    reg [3:0] line_st = IDLE;
    reg [9:0] line = 10'd0;         // the one being drawn: "coming", held
    reg [6:0] k = 7'd0;
    reg [28:0] e;
    wire signed [11:0] e_x = {1'b0, e[10:0]};
    wire signed [10:0] e_y = e[21:11];
    wire [5:0] e_r = {1'b0, e[26:22]};
    reg signed [10:0] dy, hy, hx0;
    wire [10:0] dy_far = dy[10] ? -dy : dy;
    // the light falls from above on the left, a third of the way out
    wire signed [10:0] off = {7'd0, e_r[5:2]} + {9'd0, e_r[5:4]};
    reg signed [10:0] dx, hx;
    reg [11:0] dy2, hy2, d2, h2, r2;
    reg        due = 1'b0;
    reg [1:0]  shade_colour;
    reg [12:0] sum_d, sum_h;
    reg signed [11:0] pos;
    wire y_drawn = coming >= 10'd60 && coming < 10'd640;
    wire next_ball = line_st == TEST && dy_far > {5'd0, e_r} ||
                     line_st == SPAN && dx == $signed({5'd0, e_r});

    always @(posedge clk) begin
        // a line
        due <= line_st == SPAN;
        case (line_st)
            FETCH: begin e <= ball[{shown, k}]; line_st <= DIFF; end
            // (little before the multiplier in any one clock)
            DIFF: begin
                dy <= $signed({1'b0, line}) - e_y;
                line_st <= TEST;
            end
            TEST: if (dy_far <= {5'd0, e_r})
                line_st <= ONE;
            ONE: begin
                ma <= dy; mb <= dy;
                hy <= dy + off;
                hx0 <= off - $signed({5'd0, e_r});
                line_st <= TWO;
            end
            TWO: begin
                dy2 <= m[11:0];
                ma <= hy; mb <= hy;
                line_st <= THREE;
            end
            THREE: begin
                hy2 <= m[11:0];
                ma <= {5'd0, e_r}; mb <= {5'd0, e_r};
                line_st <= FOUR;
            end
            FOUR: begin
                r2 <= m[11:0];
                d2 <= m[11:0];
                dx <= -$signed({5'd0, e_r});
                hx <= hx0;
                ma <= hx0; mb <= hx0;
                line_st <= FIVE;
            end
            FIVE: begin h2 <= m[11:0]; line_st <= SPAN; end
            SPAN: begin
                sum_d <= d2 + dy2;
                sum_h <= h2 + hy2;
                pos <= e_x + dx;
                shade_colour <= e[28:27];
                d2 <= d2 + {dx, 1'b1};
                h2 <= h2 + {hx, 1'b1};
                dx <= dx + 11'sd1;
                hx <= hx + 11'sd1;
            end
            default: ;
        endcase
        if (next_ball) begin
            k <= k + 7'd1;
            line_st <= k == 7'd80 ? IDLE : FETCH;
        end
        if (x == 11'd1) begin
            line <= coming;
            if (y_drawn) begin
                k <= 7'd0;
                line_st <= FETCH;
            end
        end
        if (x == 11'd1630)
            line_st <= IDLE;
    end

    // a pixel of the span: inside the circle, and how lit
    reg [2:0] level;
    always @(*)
        if (sum_h < {4'd0, r2[11:3]})
            level = 3'd5;
        else if (sum_h < {2'd0, r2[11:1]})
            level = 3'd4;
        else if (sum_h < {1'b0, r2})
            level = 3'd3;
        else if (sum_h < {1'b0, r2} + {2'd0, r2[11:1]})
            level = 3'd2;
        else
            level = 3'd1;
    wire drawn = due && sum_d <= {1'b0, r2} + {7'd0, e_r} &&
                 pos >= 12'sd128 && pos < 12'sd1152;
    // written a clock after it is worked out
    reg       draw = 1'b0;
    reg [9:0] draw_at;
    reg [4:0] draw_data;
    always @(posedge clk) begin
        draw <= drawn;
        draw_at <= pos[9:0] - 10'd128;
        draw_data <= {shade_colour, level};
    end

    // ---- showing ----
    // 1: where; 2: the pixel read; 3: its colour, and it is wiped
    reg [9:0] get = 10'd0, got = 10'd0;
    reg       window = 1'b0, window2 = 1'b0;
    always @(posedge clk) begin
        get <= px[9:0] - 10'd128;
        window <= px >= 11'd128 && px < 11'd1152;
        got <= get;
        window2 <= window;
    end
    assign raddr = get;
    genvar h;
    generate for (h = 0; h < 2; h = h + 1) begin : half
        wire drawing = line[0] == h;        // the other is being shown
        assign we[h] = drawing ? draw : window2;
        assign waddr[10 * h +: 10] = drawing ? draw_at : got;
        assign wdata[8 * h +: 8] = drawing ? {3'd0, draw_data} : 8'd0;
    end endgenerate
    wire [4:0] pixel = py[0] ? rdata[12:8] : rdata[4:0];
    wire       there = window2 && pixel[2:0] != 3'd0;
    wire [23:0] body = colour[pixel[4:3]];
    always @(posedge clk) begin
        paint <= !there ? {16'h0204, 8'd16 + {2'b00, py[9:4]}} :
                 pixel[2:0] == 3'd5 ? {1'b1, body[23:17], 1'b1, body[15:9],
                                       1'b1, body[7:1]} : body;
        light <= !there || pixel[2:0] >= 3'd4 ? 9'd256 :
                 {1'b0, pixel[1:0], 6'd0};
    end
endmodule
