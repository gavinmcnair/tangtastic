// The sound sent to HDMI, by the F12 setting "Sound".
//
// Original: the core's output, untouched.  The others: the chip is left out of
// the core's mix (chip_mute; speech, SID and Music 5000 stay in it) and
// rtl/bbc_sound.v's version of the chip is added to what the core puts out.
// Their loudness is fixed, 8 dB above Original on a full tune, with a soft
// limit; the volume setting works on them too, except that Maximum gives them
// 6 dB more than High, not 12 (they would spend a fifth of a loud tune in the
// limit).
`default_nettype none
module bbc_sound_out (
    input  wire        clk,                    // 48 MHz
    input  wire [2:0]  setting,                // 0 Original, 1 Clean ... 5 Bass
    input  wire        psg_strobe,             // the chip's 250 kHz tick
    input  wire [78:0] psg_regs,               // see the patched sn76489.vhd
    input  wire [9:0]  volume,                 // 256 is the default
    input  wire [15:0] core_l, core_r,         // the core's output
    output wire        chip_mute,
    output wire [15:0] out_l, out_r
);
    wire better = setting != 3'd0 && setting <= 3'd5;
    assign chip_mute = better;

    wire [15:0] synth_l, synth_r;
    bbc_sound engine (
        .clk(clk), .psg_strobe(psg_strobe),
        .per0(psg_regs[9:0]), .per1(psg_regs[19:10]), .per2(psg_regs[29:20]),
        .lvl0(psg_regs[41:30]), .lvl1(psg_regs[53:42]), .lvl2(psg_regs[65:54]),
        .lvl3(psg_regs[77:66]), .noise(psg_regs[78]),
        .mode(better ? setting : 3'd0),
        .volume(volume > 10'd512 ? 10'd512 : volume),
        .left(synth_l), .right(synth_r)
    );

    function [15:0] add(input [15:0] a, input [15:0] b);
        reg [16:0] s;
        begin
            s = {a[15], a} + {b[15], b};
            add = s[16] == s[15] ? s[15:0] : {s[16], {15{!s[16]}}};
        end
    endfunction
    reg [15:0] mix_l = 16'd0, mix_r = 16'd0;
    always @(posedge clk) begin
        mix_l <= add(synth_l, core_l);
        mix_r <= add(synth_r, core_r);
    end

    assign out_l = better ? mix_l : core_l;
    assign out_r = better ? mix_r : core_r;
endmodule
`default_nettype wire
