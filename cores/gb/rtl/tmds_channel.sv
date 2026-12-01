// TMDS channel encoder, the replacement for vendor/opgbc/rtl/hdmi/tmds_channel.sv
// (hdl-util/hdmi, Sameer Puri, MIT / Apache-2.0; HDMI 1.4a sections 5.2 and 5.4).
// The ports and the symbols are the same; the work is spread over three clocks
// instead of one, because Gowin's timing analysis gives the original about
// 50 MHz here and 720p needs 74.25 MHz. The symbols come out two pixel clocks
// later than the original's, on all three channels alike, which the stream
// does not notice. sim/tb_tmds.v compares the two symbol for symbol.
module tmds_channel
#(
    // TMDS Channel number.
    // There are only 3 possible channel numbers in HDMI 1.4a: 0, 1, 2.
    parameter int CN = 0
)
(
    input logic clk_pixel,
    input logic [7:0] video_data,
    input logic [3:0] data_island_data,
    input logic [1:0] control_data,
    input logic [2:0] mode,  // Mode select (0 = control, 1 = video, 2 = video guard, 3 = island, 4 = island guard)
    output logic [9:0] tmds = 10'b1101010100
);

function automatic logic [3:0] ones(input logic [7:0] v);
    logic [1:0] a, b, c, d;
    logic [2:0] e, f;
    a = {1'b0, v[0]} + {1'b0, v[1]};
    b = {1'b0, v[2]} + {1'b0, v[3]};
    c = {1'b0, v[4]} + {1'b0, v[5]};
    d = {1'b0, v[6]} + {1'b0, v[7]};
    e = {1'b0, a} + {1'b0, b};
    f = {1'b0, c} + {1'b0, d};
    ones = {1'b0, e} + {1'b0, f};
endfunction

// ---------------- clock 1: the ones in the byte, and its running parity
// (bit i of the transition-minimised word is the parity of bits 0..i, inverted
// on the odd positions when XNOR is used)
logic [3:0] n1_a = 4'd0;
logic [7:0] par_a = 8'd0;
logic       d0_a = 1'b0;
logic [3:0] island_a = 4'd0;
logic [1:0] control_a = 2'd0;
logic [2:0] mode_a = 3'd0;

always_ff @(posedge clk_pixel) begin
    n1_a <= ones(video_data);
    par_a[0] <= video_data[0];
    par_a[1] <= ^video_data[1:0];
    par_a[2] <= ^video_data[2:0];
    par_a[3] <= ^video_data[3:0];
    par_a[4] <= ^video_data[4:0];
    par_a[5] <= ^video_data[5:0];
    par_a[6] <= ^video_data[6:0];
    par_a[7] <= ^video_data[7:0];
    d0_a <= video_data[0];
    island_a <= data_island_data;
    control_a <= control_data;
    mode_a <= mode;
end

// ---------------- clock 2: q_m (HDMI figure 5-7) and its ones
wire use_xnor = n1_a > 4'd4 || (n1_a == 4'd4 && !d0_a);
wire [7:0] q_m_low = par_a ^ (use_xnor ? 8'b10101010 : 8'b00000000);

logic [8:0] q_m = 9'd0;
logic [3:0] n1q = 4'd0;
logic [3:0] island_b = 4'd0;
logic [1:0] control_b = 2'd0;
logic [2:0] mode_b = 3'd0;

always_ff @(posedge clk_pixel) begin
    q_m <= {~use_xnor, q_m_low};
    n1q <= ones(q_m_low);
    island_b <= island_a;
    control_b <= control_a;
    mode_b <= mode_a;
end

// ---------------- clock 3: DC balance and the symbol
logic signed [4:0] acc = 5'sd0;
logic signed [4:0] acc_add;
logic [9:0] q_out;

wire signed [4:0] N1q_m07 = $signed({1'b0, n1q});
wire signed [4:0] N0q_m07 = $signed({1'b0, 4'd8 - n1q});

always_comb
begin
    if (acc == 5'sd0 || n1q == 4'd4)
    begin
        if (q_m[8])
        begin
            acc_add = N1q_m07 - N0q_m07;
            q_out = {~q_m[8], q_m[8], q_m[7:0]};
        end
        else
        begin
            acc_add = N0q_m07 - N1q_m07;
            q_out = {~q_m[8], q_m[8], ~q_m[7:0]};
        end
    end
    else
    begin
        // more ones than zeros: n1q above 4
        if ((acc > 5'sd0 && n1q > 4'd4) || (acc < 5'sd0 && n1q < 4'd4))
        begin
            q_out = {1'b1, q_m[8], ~q_m[7:0]};
            acc_add = (N0q_m07 - N1q_m07) + (q_m[8] ? 5'sd2 : 5'sd0);
        end
        else
        begin
            q_out = {1'b0, q_m[8], q_m[7:0]};
            acc_add = (N1q_m07 - N0q_m07) - (~q_m[8] ? 5'sd2 : 5'sd0);
        end
    end
end

always_ff @(posedge clk_pixel) acc <= mode_b != 3'd1 ? 5'sd0 : acc + acc_add;

// See Section 5.4.2
logic [9:0] control_coding;
always_comb
begin
    unique case(control_b)
        2'b00: control_coding = 10'b1101010100;
        2'b01: control_coding = 10'b0010101011;
        2'b10: control_coding = 10'b0101010100;
        2'b11: control_coding = 10'b1010101011;
    endcase
end

// See Section 5.4.3
logic [9:0] terc4_coding;
always_comb
begin
    unique case(island_b)
        4'b0000 : terc4_coding = 10'b1010011100;
        4'b0001 : terc4_coding = 10'b1001100011;
        4'b0010 : terc4_coding = 10'b1011100100;
        4'b0011 : terc4_coding = 10'b1011100010;
        4'b0100 : terc4_coding = 10'b0101110001;
        4'b0101 : terc4_coding = 10'b0100011110;
        4'b0110 : terc4_coding = 10'b0110001110;
        4'b0111 : terc4_coding = 10'b0100111100;
        4'b1000 : terc4_coding = 10'b1011001100;
        4'b1001 : terc4_coding = 10'b0100111001;
        4'b1010 : terc4_coding = 10'b0110011100;
        4'b1011 : terc4_coding = 10'b1011000110;
        4'b1100 : terc4_coding = 10'b1010001110;
        4'b1101 : terc4_coding = 10'b1001110001;
        4'b1110 : terc4_coding = 10'b0101100011;
        4'b1111 : terc4_coding = 10'b1011000011;
    endcase
end

// See Section 5.2.2.1
logic [9:0] video_guard_band;
generate
    if (CN == 0 || CN == 2)
        assign video_guard_band = 10'b1011001100;
    else
        assign video_guard_band = 10'b0100110011;
endgenerate

// See Section 5.2.3.3
logic [9:0] data_guard_band;
generate
    if (CN == 1 || CN == 2)
        assign data_guard_band = 10'b0100110011;
    else
        assign data_guard_band = control_b == 2'b00 ? 10'b1010001110
            : control_b == 2'b01 ? 10'b1001110001
            : control_b == 2'b10 ? 10'b0101100011
            : 10'b1011000011;
endgenerate

// Apply selected mode.
always @(posedge clk_pixel)
begin
    case (mode_b)
        3'd0: tmds <= control_coding;
        3'd1: tmds <= q_out;
        3'd2: tmds <= video_guard_band;
        3'd3: tmds <= terc4_coding;
        3'd4: tmds <= data_guard_band;
    endcase
end

endmodule
