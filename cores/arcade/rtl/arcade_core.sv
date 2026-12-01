// The arcade machine on its one clock: the clock enables, the VHDL hardware
// (rtl/vhdl/arcade_hw.vhd), Galaxian's sound, the cabinet's wiring (controls
// and DIP switches), and a plain pixel stream out of the video.
// SPDX-License-Identifier: GPL-3.0-only
//
// clk is four times the pixel rate (24.3 MHz on the board; the original is
// 24.576 MHz, so the game runs 1.1 % slow, which puts it at 59.9 frames a
// second beside the screen's 60).
module arcade_core (
    input  wire        clk,
    input  wire        reset,          // holds the machine; ROM loading works
    input  wire        galaxian,       // else Frogger

    input  wire        dl_wr,
    input  wire [15:0] dl_addr,
    input  wire [7:0]  dl_data,

    // controls, 1 = pressed: 0 right, 1 left, 2 up, 3 down, 4 fire,
    // 5 coin, 6 start 1, 7 start 2
    input  wire [7:0]  ctl,
    // DIP switches
    input  wire        gal_lives,      // 0: 2 ships, 1: 3
    input  wire [1:0]  gal_bonus,      // 7000, 10000, 12000, 20000
    input  wire [1:0]  gal_coinage,    // 1c/1p, 2c/1p, 1c/2p, free
    input  wire [1:0]  frog_lives,     // 3, 5, 7

    // visible picture, 256 x 224 as the beam draws it (the cabinet's monitor
    // stands on its side)
    output reg         pix_valid,      // one clock per visible pixel
    output reg  [8:0]  pix_x,          // 0..255
    output reg  [8:0]  pix_y,          // 0..223
    output reg  [14:0] pix_rgb,        // {red, green, blue}, 5 bits each
    output reg         frame_done,     // pulse when the picture is complete

    output wire [15:0] audio,          // unsigned, before the volume control

    // what this core takes as a game file: the bytes after the header, and the
    // two game numbers it accepts
    output wire [19:0] image_bytes,
    output wire [15:0] image_games
);
    assign image_bytes = 20'hE020;
    assign image_games = {8'd2, 8'd1};

    // ---- enables ----
    reg [1:0]  div = 2'd0;
    reg        ce_12 = 1'b0, ce_6p = 1'b0, ce_6n = 1'b0, ce_snd = 1'b0;
    reg [16:0] snd_acc = 17'd0;
    // the sound board's 1.789772 MHz against the original 24.576 MHz master:
    // 4773 / 65536, so that it keeps step with the game
    wire [16:0] snd_next = {1'b0, snd_acc[15:0]} + 17'd4773;
    always @(posedge clk) begin
        div <= div + 2'd1;
        ce_12 <= div[0];
        ce_6p <= div[0] & ~div[1];
        ce_6n <= div[0] & div[1];
        snd_acc <= snd_next;
        ce_snd <= snd_next[16];
    end

    // ---- cabinet wiring ----
    wire right = ctl[0], left = ctl[1], up = ctl[2], down = ctl[3];
    wire fire = ctl[4], coin = ctl[5], start1 = ctl[6], start2 = ctl[7];

    // Galaxian, active high. The upright cabinet's second player uses the same
    // controls, so they are wired to both.
    wire [7:0] in0 = {3'b000, fire, right, left, 1'b0, coin};
    wire [7:0] in1 = {gal_coinage, 1'b0, fire, right, left, start2, start1};
    wire [7:0] dsw = {5'b00000, gal_lives, gal_bonus};

    // Frogger, active low, as Arcade-Scramble.sv wires it. Upright cabinet,
    // one coin one play.
    wire [7:0] pa = ~{coin, 1'b0, left, right, fire, 1'b0, fire, up};
    wire [7:0] pb = {~{start1, start2, left, right, fire, fire}, frog_lives};
    wire [7:0] pc = {1'b1, ~down, 1'b1, ~up, 1'b0, 2'b00, ~down};
    wire [7:0] pd = 8'hff;

    wire [7:0] video_r, video_g, video_b;
    wire       hblank, vblank, hsync, vsync;
    wire [9:0] frog_audio;
    wire       wr_6000, wr_6800, wr_7800;
    wire [2:0] snd_addr;
    wire [7:0] snd_data;

    ARCADE_HW hw (
        .I_GALAXIAN(galaxian),
        .O_VIDEO_R(video_r), .O_VIDEO_G(video_g), .O_VIDEO_B(video_b),
        .O_HSYNC(hsync), .O_VSYNC(vsync), .O_HBLANK(hblank), .O_VBLANK(vblank),
        .O_AUDIO(frog_audio),
        .I_PA(pa), .I_PB(pb), .I_PC(pc), .I_PD(pd),
        .I_IN0(in0), .I_IN1(in1), .I_DSW(dsw),
        .O_WR_6000(wr_6000), .O_WR_6800(wr_6800), .O_WR_7800(wr_7800),
        .O_ADDR(snd_addr), .O_DATA(snd_data),
        .RESET(reset), .CLK(clk),
        .ENA_12(ce_12), .ENA_6(ce_6p), .ENA_6B(ce_6n), .ENA_1_79(ce_snd),
        .DL_ADDR(dl_addr), .DL_WR(dl_wr), .DL_DATA(dl_data)
    );

    wire [10:0] gal_audio;
    galaxian_sound #(
        .FIRE_FILE("../gen/fir.hex"), .HIT_FILE("../gen/hit.hex"),
        .SINE_FILE("../gen/sine.hex")
    ) sound (
        .clk(clk), .ce_6(ce_6p), .reset(reset || !galaxian),
        .wr_6000(wr_6000), .wr_6800(wr_6800), .wr_7800(wr_7800),
        .addr(snd_addr), .data(snd_data), .audio(gal_audio)
    );

    // Galaxian at the level MiSTer's core gives it. Frogger three times
    // MiSTer's, clipped: in the game runs its sound used a twentieth of the
    // range, a quarter of Galaxian's.
    wire [11:0] frog_loud = {2'b00, frog_audio} + {1'b0, frog_audio, 1'b0};
    wire [15:0] frog_level = frog_loud[11:10] != 2'b00 ? 16'hffff
                                                       : {frog_loud[9:0], 6'd0};
    assign audio = reset ? 16'd0 :
                   galaxian ? {gal_audio, 5'd0} : frog_level;

    // ---- the picture ----
    reg       line_seen = 1'b0;    // the current line has had visible pixels
    reg       vblank_was = 1'b1;
    reg [8:0] x = 9'd0, y = 9'd0;
    always @(posedge clk) begin
        pix_valid <= 1'b0;
        frame_done <= 1'b0;
        if (ce_6p) begin
            vblank_was <= vblank;
            if (vblank) begin
                x <= 9'd0;
                y <= 9'd0;
                line_seen <= 1'b0;
                if (!vblank_was) frame_done <= 1'b1;
            end else if (hblank) begin
                x <= 9'd0;
                if (line_seen) y <= y + 9'd1;
                line_seen <= 1'b0;
            end else begin
                line_seen <= 1'b1;
                if (!x[8] && y < 9'd224) begin
                    pix_valid <= 1'b1;
                    pix_x <= x;
                    pix_y <= y;
                    pix_rgb <= {video_r[7:3], video_g[7:3], video_b[7:3]};
                end
                if (x != 9'd511) x <= x + 9'd1;
            end
        end
    end
endmodule
