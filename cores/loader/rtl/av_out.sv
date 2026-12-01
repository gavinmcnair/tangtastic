// The picture and the menu's sound out of the HDMI socket: hdl-util's HDMI
// encoder (../hdmi, MIT or Apache) at 720p60, giving the three TMDS symbols
// that top.v serialises.  With hdmi_on low it sends the same plain DVI picture
// the menu always has.
module av_out (
    input  wire        clk,             // 74.25 MHz
    input  wire        reset,
    input  wire [23:0] rgb,             // {red, green, blue}, from video.v
    input  wire        clk_audio,
    input  wire [15:0] audio_left,
    input  wire [15:0] audio_right,
    input  wire        hdmi_on,
    output wire [9:0]  tmds_blue,
    output wire [9:0]  tmds_green,
    output wire [9:0]  tmds_red
);
    logic [15:0] words [1:0];
    assign words[0] = audio_left;
    assign words[1] = audio_right;

    wire [29:0] symbols;
    assign {tmds_red, tmds_green, tmds_blue} = symbols;

    // three clocks behind video_timing, which starts at 0,0 on the same reset
    hdmi #(
        .VIDEO_ID_CODE(4), .VIDEO_REFRESH_RATE(60.0),
        .AUDIO_RATE(48000), .AUDIO_BIT_WIDTH(16),
        .VENDOR_NAME({"FPGA", 32'd0}), .PRODUCT_DESCRIPTION({"Menu", 96'd0}),
        .START_X(1647), .START_Y(749)
    ) encoder (
        .clk_pixel(clk), .clk_audio(clk_audio), .reset(reset),
        .dvi_only(!hdmi_on), .rgb(rgb), .audio_sample_word(words),
        .symbols(symbols),
        .cx(), .cy(), .frame_width(), .frame_height(),
        .screen_width(), .screen_height()
    );
endmodule
