// TMDS 8b/10b encoder for one DVI channel (DVI 1.0, section 3.2), written for
// this project. Two clocks of latency, to keep the paths short at 74.25 MHz.
// symbol[0] is sent first.
module tmds_encoder (
    input  wire       clk,
    input  wire       reset,
    input  wire       de,         // 1: send data, 0: send a control symbol
    input  wire [1:0] ctrl,       // {c1, c0}
    input  wire [7:0] data,
    output reg  [9:0] symbol
);
    function [3:0] ones(input [7:0] v);
        ones = {3'd0, v[0]} + {3'd0, v[1]} + {3'd0, v[2]} + {3'd0, v[3]} +
               {3'd0, v[4]} + {3'd0, v[5]} + {3'd0, v[6]} + {3'd0, v[7]};
    endfunction

    // stage 1: transition-minimised nine bit word
    wire [3:0] n1_data = ones(data);
    wire use_xnor = (n1_data > 4) || (n1_data == 4 && !data[0]);
    wire [8:0] qm;
    assign qm[0] = data[0];
    genvar i;
    generate
        for (i = 1; i < 8; i = i + 1) begin : chain
            assign qm[i] = use_xnor ? ~(qm[i-1] ^ data[i]) : (qm[i-1] ^ data[i]);
        end
    endgenerate
    assign qm[8] = ~use_xnor;

    reg [8:0] qm_r;
    reg [3:0] n1_r;
    reg       de_r;
    reg [1:0] ctrl_r;
    always @(posedge clk) begin
        qm_r   <= qm;
        n1_r   <= ones(qm[7:0]);
        de_r   <= de;
        ctrl_r <= ctrl;
    end

    // stage 2: keep the line DC balanced
    reg signed [4:0] disparity;
    wire signed [4:0] diff = $signed({1'b0, n1_r}) - $signed({1'b0, 4'd8 - n1_r}); // ones - zeros

    always @(posedge clk) begin
        if (reset || !de_r) begin
            disparity <= 5'sd0;
            case (ctrl_r)
                2'b00: symbol <= 10'b1101010100;
                2'b01: symbol <= 10'b0010101011;
                2'b10: symbol <= 10'b0101010100;
                2'b11: symbol <= 10'b1010101011;
            endcase
        end else if (disparity == 0 || diff == 0) begin
            symbol    <= {~qm_r[8], qm_r[8], qm_r[8] ? qm_r[7:0] : ~qm_r[7:0]};
            disparity <= qm_r[8] ? disparity + diff : disparity - diff;
        end else if ((disparity > 0 && diff > 0) || (disparity < 0 && diff < 0)) begin
            symbol    <= {1'b1, qm_r[8], ~qm_r[7:0]};
            disparity <= disparity + (qm_r[8] ? 5'sd2 : 5'sd0) - diff;
        end else begin
            symbol    <= {1'b0, qm_r[8], qm_r[7:0]};
            disparity <= disparity - (qm_r[8] ? 5'sd0 : 5'sd2) + diff;
        end
    end
endmodule
