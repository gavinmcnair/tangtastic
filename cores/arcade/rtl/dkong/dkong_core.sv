// Donkey Kong as an "arcade_core" for rtl/arcade_machine.sv: the same ports as
// rtl/arcade_core.sv (one of the two is compiled into a build), around the
// MiSTer Donkey Kong core's dkong_top, with its ROM memories, the cabinet's
// wiring and a plain pixel stream out of the video. The wiring follows
// Arcade-DonkeyKong.sv. Written for this project.
// SPDX-License-Identifier: GPL-3.0-only
//
// clk is 24.3 MHz for the original's 24.576 MHz.
//
// Game file (tools/make_arc.py), 64 KB after the header:
//   0000-3FFF program            4000-5FFF jump sample, 6000-77FF stomp
//   8000-F4FF graphics, sound program and colour PROMs, as the core loads them
//
// The jump and stomp sounds of this core are recordings (11025 Hz, 8 bit) that
// the MiSTer set-up supplies; walking is imitated in logic. Without samples
// (the file holds 0x80 there) those two effects are silent.
module arcade_core (
    input  wire        clk,
    input  wire        reset,
    input  wire        galaxian,       // unused

    input  wire        dl_wr,
    input  wire [15:0] dl_addr,
    input  wire [7:0]  dl_data,

    // 0 right, 1 left, 2 up, 3 down, 4 fire, 5 coin, 6 start 1, 7 start 2
    input  wire [7:0]  ctl,
    // DIP switches, from the settings the machine passes through
    input  wire        gal_lives,      // unused
    input  wire [1:0]  gal_bonus,      // bonus at 7000, 10000, 15000, 20000
    input  wire [1:0]  gal_coinage,    // 1c/1p, 2c/1p, 1c/2p, 3c/1p
    input  wire [1:0]  frog_lives,     // 3, 4, 5, 6 lives

    output reg         pix_valid,
    output reg  [8:0]  pix_x,
    output reg  [8:0]  pix_y,
    output reg  [14:0] pix_rgb,
    output reg         frame_done,

    output wire [15:0] audio,

    output wire [19:0] image_bytes,
    output wire [15:0] image_games
);
    assign image_bytes = 20'h10000;
    assign image_games = {8'd3, 8'd3};

    wire right = ctl[0], left = ctl[1], up = ctl[2], down = ctl[3];
    wire fire = ctl[4], coin = ctl[5], start1 = ctl[6], start2 = ctl[7];
    // bit 7: upright cabinet
    wire [7:0] dips = {1'b1, 1'b0, gal_coinage, gal_bonus, frog_lives};

    // ---- the memories outside dkong_top ----
    wire [15:0] main_a;
    wire [11:0] snd_a;
    wire [18:0] wav_a;
    reg  [7:0]  main_rom [0:16383];
    reg  [7:0]  snd_rom [0:4095];
    reg  [7:0]  main_q, snd_q;
    wire main_we = dl_wr && dl_addr[15:14] == 2'b00;
    wire snd_we = dl_wr && dl_addr[15:12] == 4'hE;
    always @(posedge clk) begin
        if (main_we) main_rom[dl_addr[13:0]] <= dl_data;
        main_q <= main_rom[main_a[13:0]];
    end
    always @(posedge clk) begin
        if (snd_we) snd_rom[dl_addr[11:0]] <= dl_data;
        snd_q <= snd_rom[snd_a];
    end

    // the samples where the core's sample player looks for them: jump at 1000,
    // stomp at 3000
    reg  [7:0] jump_rom [0:8191];
    reg  [7:0] stomp_rom [0:6143];
    wire       jump_we = dl_wr && dl_addr[15:13] == 3'b010;
    wire       stomp_we = dl_wr && dl_addr[15:13] == 3'b011 && dl_addr[12:11] != 2'b11;
    wire       in_jump = wav_a[15:0] >= 16'h1000 && wav_a[15:0] < 16'h3000;
    wire       in_stomp = wav_a[15:0] >= 16'h3000 && wav_a[15:0] < 16'h4800;
    wire [12:0] jump_a = wav_a[12:0] - 13'h1000;
    wire [12:0] stomp_a = wav_a[12:0] - 13'h1000;     // 3000 is 1000 mod 2000
    reg  [7:0] jump_q, stomp_q;
    reg        was_jump, was_stomp;
    always @(posedge clk) begin
        if (jump_we) jump_rom[dl_addr[12:0]] <= dl_data;
        jump_q <= jump_rom[jump_a];
    end
    always @(posedge clk) begin
        if (stomp_we) stomp_rom[dl_addr[12:0]] <= dl_data;
        stomp_q <= stomp_rom[stomp_a];
    end
    always @(posedge clk) begin
        was_jump <= in_jump;
        was_stomp <= in_stomp;
    end
    // elsewhere (the walking steps' recordings, not supplied): silence
    wire [7:0] wav_q = was_jump ? jump_q : was_stomp ? stomp_q : 8'h80;

    wire        o_pix, hblank_early, vblank;
    wire [3:0]  r, g, b;
    wire [15:0] sound;

    dkong_top game (
        .I_CLK_24576M(clk),
        .I_RESETn(!reset),
        .O_PIX(o_pix),
        .I_U1(!up), .I_D1(!down), .I_L1(!left), .I_R1(!right), .I_J1(!fire),
        .I_U2(!up), .I_D2(!down), .I_L2(!left), .I_R2(!right), .I_J2(!fire),
        .I_S1(!start1), .I_S2(!start2), .I_C1(!coin),
        .I_DIP_SW(dips),
        .I_DKJR(1'b0), .I_DK3B(1'b0), .I_RADARSCP(1'b0), .I_PESTPLCE(1'b0),
        .flip_screen(1'b0), .use_emulated_sfx(1'b1),
        .H_OFFSET(9'd0), .V_OFFSET(9'd0),
        .O_VGA_R(r), .O_VGA_G(g), .O_VGA_B(b),
        .O_H_BLANK(hblank_early), .O_V_BLANK(vblank),
        .O_VGA_H_SYNCn(), .O_VGA_V_SYNCn(),
        .O_SOUND_DAT(sound),
        .DL_ADDR(dl_addr), .DL_WR(dl_wr), .DL_DATA(dl_data),
        .MAIN_CPU_A(main_a), .MAIN_CPU_DO(main_q),
        .SND_ROM_A(snd_a), .SND_ROM_DO(snd_q),
        .WAV_ROM_A(wav_a), .WAV_ROM_DO(wav_q),
        .paused(1'b0),
        .hs_address(16'd0), .hs_data_out(), .hs_data_in(8'd0),
        .hs_write(1'b0), .hs_access(1'b0)
    );

    // Twice the core's level, clipped (in the game runs it stayed within 40 % of
    // the range, so nothing clips there); then signed to unsigned: the machine
    // takes the constant part away again.
    wire [15:0] loud = sound[15] == sound[14] ? {sound[14:0], 1'b0}
                                              : {sound[15], {15{!sound[15]}}};
    assign audio = reset ? 16'h8000 : {!loud[15], loud[14:0]};

    // ---- the picture ----
    // The core gives the colour PROM's bits as they are (red and green three
    // bits, blue two, each widened to four). The board mixes them with
    // resistors and an amplifier that are far from linear: these are the
    // brightnesses MAME computes for that circuit, rounded to five bits and
    // measured from its palette (per channel; MAME also mixes a little between
    // channels, up to about 16 of 255, which is left out).
    function [4:0] level_r(input [2:0] v);
        case (v)
            3'd0: level_r = 5'd0;   3'd1: level_r = 5'd7;
            3'd2: level_r = 5'd12;  3'd3: level_r = 5'd16;
            3'd4: level_r = 5'd19;  3'd5: level_r = 5'd21;
            3'd6: level_r = 5'd26;  default: level_r = 5'd30;
        endcase
    endfunction
    function [4:0] level_g(input [2:0] v);
        case (v)
            3'd0: level_g = 5'd0;   3'd1: level_g = 5'd6;
            3'd2: level_g = 5'd11;  3'd3: level_g = 5'd14;
            3'd4: level_g = 5'd19;  3'd5: level_g = 5'd23;
            3'd6: level_g = 5'd27;  default: level_g = 5'd31;
        endcase
    endfunction
    function [4:0] level_b(input [1:0] v);
        case (v)
            2'd0: level_b = 5'd0;   2'd1: level_b = 5'd19;
            2'd2: level_b = 5'd27;  default: level_b = 5'd31;
        endcase
    endfunction

    // Arcade-DonkeyKong.sv delays the horizontal blanking by nine pixels
    reg       pix_was = 1'b0;
    reg [8:0] hblank_line = 9'h1ff;
    wire      pixel = o_pix && !pix_was;       // one clock per pixel
    wire      hblank = hblank_line[8];
    reg       line_seen = 1'b0, vblank_was = 1'b1;
    reg [8:0] x = 9'd0, y = 9'd0;
    always @(posedge clk) begin
        pix_was <= o_pix;
        pix_valid <= 1'b0;
        frame_done <= 1'b0;
        if (pixel) begin
            hblank_line <= {hblank_line[7:0], hblank_early};
            vblank_was <= vblank;
            if (vblank) begin
                x <= 9'd0; y <= 9'd0; line_seen <= 1'b0;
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
                    pix_rgb <= {level_r(r[3:1]), level_g(g[3:1]), level_b(b[1:0])};
                end
                if (x != 9'd511) x <= x + 9'd1;
            end
        end
    end
endmodule
