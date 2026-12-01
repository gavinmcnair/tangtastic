// The three TMDS data channels of a DVI link. Channel 0 (blue) carries syncs.
module tmds_out (
    input  wire        clk,
    input  wire        reset,
    input  wire [23:0] rgb,
    input  wire        de,
    input  wire        hsync,
    input  wire        vsync,
    output wire [9:0]  tmds_blue,
    output wire [9:0]  tmds_green,
    output wire [9:0]  tmds_red
);
    tmds_encoder enc_b (.clk(clk), .reset(reset), .de(de),
                        .ctrl({vsync, hsync}), .data(rgb[7:0]),   .symbol(tmds_blue));
    tmds_encoder enc_g (.clk(clk), .reset(reset), .de(de),
                        .ctrl(2'b00),          .data(rgb[15:8]),  .symbol(tmds_green));
    tmds_encoder enc_r (.clk(clk), .reset(reset), .de(de),
                        .ctrl(2'b00),          .data(rgb[23:16]), .symbol(tmds_red));
endmodule
