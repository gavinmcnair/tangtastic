// The Pac-Man machine on one clock with enables: the Z80, the memory map,
// the interrupt and sound logic of harbaum's Pacman-TangNano9k top.sv, his
// video logic (gen/video.v: vendor/pacman/video.v with patches/video.v.patch)
// and the cabinet's wiring (controls and DIP switches). The ROMs are written
// from the game file, not part of the bitstream. The ports are those of the
// Arcade core's arcade_core.sv.
// SPDX-License-Identifier: GPL-3.0-only
//
// clk is 24.3 MHz on the board (the original has 18.432 MHz / 6 = 3.072 MHz
// for the Z80 and 6.144 MHz for the pixel: here the Z80 runs at clk/8 =
// 3.0375 MHz, 98.9 % of the original).
//
// The picture. harbaum's video draws an upright picture 448 x 576 for an HDMI
// screen (every game pixel twice, every line twice), from x and y counters it is
// given. Here the counters run at half the clock (one step every second clock,
// so a game pixel takes four clocks, as a beam pixel does in the Arcade core)
// over only the even game lines: 616 steps a line, 288 lines, then 41 lines of
// blanking in which the vertical blank interrupt fires. The upright picture
// is cut to 224 x 288 and given to the frame buffer in the Arcade core's way, as
// "beam" coordinates of a monitor standing on its side: pix_x = line,
// pix_y = 223 - column.
module pacman_core #(
    parameter CAP_PHASE = 1'b1          // which half of a doubled pixel is taken
) (
    input  wire        clk,
    input  wire        reset,          // holds the machine; ROM loading works

    input  wire        dl_wr,
    input  wire [15:0] dl_addr,
    input  wire [7:0]  dl_data,

    // controls, 1 = pressed: 0 right, 1 left, 2 up, 3 down, 4 (unused),
    // 5 coin, 6 start 1, 7 start 2
    input  wire [7:0]  ctl,
    // DIP switches, as the menu gives them
    input  wire [1:0]  dip_coinage,    // 1c/1cr, 2c/1cr, 1c/2cr, free
    input  wire [1:0]  dip_lives,      // 1, 2, 3, 5
    input  wire [1:0]  dip_bonus,      // 10000, 15000, 20000, none
    input  wire        dip_hard,       // difficulty: 0 normal, 1 hard
    input  wire        dip_names,      // ghost names: 0 normal, 1 alternate
    input  wire        dip_cocktail,   // 0 upright, 1 cocktail table

    // visible picture as the beam of a monitor on its side would draw it:
    // 288 pixels x 224 lines
    output reg         pix_valid,      // one clock per visible pixel
    output reg  [8:0]  pix_x,          // 0..287
    output reg  [8:0]  pix_y,          // 0..223
    output reg  [14:0] pix_rgb,        // {red, green, blue}, 5 bits each
    output reg         frame_done,     // pulse when the picture is complete

    output wire [15:0] audio,          // unsigned, before the volume control

    // what this core takes as a game file: the bytes after the header, and the
    // game numbers it accepts
    output wire [19:0] image_bytes,
    output wire [15:0] image_games
);
    // game file image (16 byte header "ARC1", game 3, then):
    //   0000-3FFF  pacman.6e 6f 6h 6j     0x4000 CPU program
    //   4000-4FFF  pacman.5e              tiles
    //   5000-5FFF  pacman.5f              sprites
    //   6000-601F  82s123.7f              colour table
    //   6020-611F  82s126.4a              colour map (low 4 bits)
    //   6120-621F  82s126.1m              sound waves (low 4 bits)
    //   6220-631F  82s126.3m              sound waves (low 4 bits)
    assign image_bytes = 20'h06320;
    assign image_games = {8'd3, 8'd3};

    // ---- enables ----
    reg [2:0] cdiv = 3'd0;
    reg       cen_p = 1'b0, cen_n = 1'b0, ce_x = 1'b0, tick = 1'b0;
    always @(posedge clk) begin
        cdiv <= cdiv + 3'd1;
        cen_p <= cdiv == 3'd7;          // the clock of the Z80, 1/8 of clk
        cen_n <= cdiv == 3'd3;
        ce_x <= ~cdiv[0];               // a video step, every second clock
        tick <= ce_x;                   // one clock after a video step
    end

    // ---- the game file into the ROMs ----
    wire dl_cpu    = dl_wr && dl_addr[15:14] == 2'b00;
    wire dl_tile   = dl_wr && dl_addr[15:12] == 4'h4;
    wire dl_sprite = dl_wr && dl_addr[15:12] == 4'h5;
    wire dl_prom   = dl_wr && dl_addr[15:12] == 4'h6;
    wire [15:0] po = dl_addr - 16'h6000;
    wire dl_pal    = dl_prom && po < 16'h0020;
    wire dl_cmap   = dl_prom && po >= 16'h0020 && po < 16'h0120;
    wire dl_wav1   = dl_prom && po >= 16'h0120 && po < 16'h0220;
    wire dl_wav2   = dl_prom && po >= 16'h0220 && po < 16'h0320;

    // ---- bus ----
    wire [15:0] cpu_a;
    wire [7:0]  cpu_do;
    reg  [7:0]  cpu_din;
    wire        m1_n, mreq_n, iorq_n, rd_n, wr_n;
    wire        wr_mem = !mreq_n && !wr_n;

    // ---- CPU program ROM: 16 KB ----
    wire [7:0] dout_rom;
    pm_rom #(.AW(14)) cpu_rom (
        .clk(clk), .we(dl_cpu), .wa(dl_addr[13:0]), .wd(dl_data),
        .ce(1'b1), .ad(cpu_a[13:0]), .dout(dout_rom)
    );

    // ---- graphics ROMs and PROMs, read by the video logic ----
    wire [11:0] sprite_addr, tile_addr;
    wire [7:0]  cmap_addr;
    wire [4:0]  pal_addr;
    wire [7:0]  sprite_data, tile_data, pal_data;
    wire [7:0]  cmap_data8;
    pm_rom #(.AW(12)) rom_5f (.clk(clk), .we(dl_sprite), .wa(dl_addr[11:0]), .wd(dl_data),
        .ce(ce_x), .ad(sprite_addr), .dout(sprite_data));
    pm_rom #(.AW(12)) rom_5e (.clk(clk), .we(dl_tile), .wa(dl_addr[11:0]), .wd(dl_data),
        .ce(ce_x), .ad(tile_addr), .dout(tile_data));
    pm_rom #(.AW(8), .DW(4)) rom_4a (.clk(clk), .we(dl_cmap), .wa(po[7:0] - 8'h20), .wd(dl_data),
        .ce(ce_x), .ad(cmap_addr), .dout(cmap_data8[3:0]));
    assign cmap_data8[7:4] = 4'd0;
    pm_rom #(.AW(5)) rom_7f (.clk(clk), .we(dl_pal), .wa(po[4:0]), .wd(dl_data),
        .ce(ce_x), .ad(pal_addr), .dout(pal_data));

    // ---- buttons and switches (active low) ----
    wire right = ctl[0], left = ctl[1], up = ctl[2], down = ctl[3];
    wire coin = ctl[5], start1 = ctl[6], start2 = ctl[7];
    // IN0: credit, coin 2, coin 1, rack test, down, right, left, up
    wire [7:0] in0 = {2'b11, !coin, 1'b1, !down, !right, !left, !up};
    // IN1: cabinet (1 upright), start 2, start 1, service, then player 2's
    // stick (the same stick: an upright cabinet has one, and a table's second
    // player is not given a second set)
    wire [7:0] in1 = {!dip_cocktail, !start2, !start1, 1'b1, !down, !right, !left, !up};
    // DSW1: ghost names, difficulty, bonus life, lives, coinage
    reg [1:0] coin_bits;
    always @* case (dip_coinage)
        2'd0: coin_bits = 2'b01;        // 1 coin, 1 credit
        2'd1: coin_bits = 2'b11;        // 2 coins, 1 credit
        2'd2: coin_bits = 2'b10;        // 1 coin, 2 credits
        default: coin_bits = 2'b00;     // free play
    endcase
    wire [7:0] dsw1 = {!dip_names, !dip_hard, dip_bonus, dip_lives, coin_bits};

    wire [7:0] dout_ports =
        cpu_a[11:8] != 4'h0 ? 8'hff :
        cpu_a[7:6] == 2'd0 ? in0 :
        cpu_a[7:6] == 2'd1 ? in1 :
        cpu_a[7:6] == 2'd2 ? dsw1 : 8'hff;     // DSW2 is not fitted

    wire [7:0] dout_ram;
    reg  [7:0] irq_vector;
    // The T80pa lets M1 and IORQ go high before it samples the data of an
    // interrupt acknowledge (at the middle of T3, when the refresh cycle's MREQ
    // falls): the vector stays on the bus from the acknowledge to then.
    reg        ack_hold = 1'b0;
    always @(posedge clk) begin
        if (reset || !mreq_n) ack_hold <= 1'b0;
        else if (!m1_n && !iorq_n) ack_hold <= 1'b1;
    end
    always @* begin
        if ((!m1_n && !iorq_n) || ack_hold) cpu_din = irq_vector;
        else case (cpu_a[14:12])
            3'd0, 3'd1, 3'd2, 3'd3: cpu_din = dout_rom;
            3'd4: cpu_din = dout_ram;
            3'd5: cpu_din = dout_ports;
            default: cpu_din = 8'hff;
        endcase
    end

    // ---- latches at 0x5000, interrupt ----
    wire vbi;
    reg  int_n, int_en, sound_en, flip;
    wire latch_wr = wr_mem && cpu_a[14:6] == 9'b101_0000_00;     // 0x5000..0x503F
    always @(posedge clk) begin
        if (reset) begin
            irq_vector <= 8'd0;
            int_n <= 1'b1;
            int_en <= 1'b0;
            sound_en <= 1'b0;
            flip <= 1'b0;
        end else begin
            if (!wr_n && !iorq_n && m1_n) irq_vector <= cpu_do;
            if (latch_wr) case (cpu_a[2:0])
                3'd0: int_en <= cpu_do[0];
                3'd1: sound_en <= cpu_do[0];
                3'd3: flip <= cpu_do[0];
                default: ;
            endcase
            if (!m1_n && !iorq_n) int_n <= 1'b1;
            if (vbi) int_n <= 1'b0;
        end
    end

    T80pa cpu (
        .RESET_n(!reset), .CLK(clk), .CEN_p(cen_p), .CEN_n(cen_n),
        .WAIT_n(1'b1), .INT_n(int_n || !int_en), .NMI_n(1'b1), .BUSRQ_n(1'b1),
        .M1_n(m1_n), .MREQ_n(mreq_n), .IORQ_n(iorq_n), .RD_n(rd_n), .WR_n(wr_n),
        .RFSH_n(), .BUSAK_n(), .A(cpu_a), .DI(cpu_din), .DO(cpu_do)
    );

    // ---- sound: three wave voices, harbaum's, on this clock ----
    // 32 x 4 bit registers at 0x5040
    reg [3:0] audio_regs [31:0];
    integer ri;
    always @(posedge clk) begin
        if (reset) begin
            for (ri = 0; ri < 32; ri = ri + 1) audio_regs[ri] <= 4'd0;
        end else if (wr_mem && cpu_a[14:5] == 10'b101_0000_010)
            audio_regs[cpu_a[4:0]] <= cpu_do[3:0];
    end

    reg [1:0] audio_ch = 2'd0;
    wire [4:0] ch_offset = audio_ch * 5'd5;
    wire [3:0] wave   = audio_regs[5'h05 + ch_offset];
    wire [3:0] volume = audio_regs[5'h15 + ch_offset];
    wire [19:0] freq  = {
        audio_regs[5'h14 + ch_offset],
        audio_regs[5'h13 + ch_offset],
        audio_regs[5'h12 + ch_offset],
        audio_regs[5'h11 + ch_offset],
        (audio_ch == 2'd0) ? audio_regs[5'h10] : 4'h0 };
    reg [19:0] audio_ch_cnt [2:0];
    wire [7:0] wave_addr = { wave[2:0], audio_ch_cnt[audio_ch][17:13] };
    wire [3:0] dout_wave_a, dout_wave_b;
    pm_rom #(.AW(8), .DW(4)) rom_1m (.clk(clk), .we(dl_wav1), .wa(po[7:0] - 8'h20), .wd(dl_data),
        .ce(1'b1), .ad(wave_addr), .dout(dout_wave_a));
    pm_rom #(.AW(8), .DW(4)) rom_3m (.clk(clk), .we(dl_wav2), .wa(po[7:0] - 8'h20), .wd(dl_data),
        .ce(1'b1), .ad(wave_addr), .dout(dout_wave_b));
    // the wave, made signed (offset 7) and scaled by the volume
    wire signed [7:0] dout_wave = $signed({1'b0, volume}) *
                                  $signed({1'b0, (wave[3] ? dout_wave_b : dout_wave_a)} - 5'sd7);

    // one step every 341 clocks: 71.3 kHz, 72 kHz less the same 1.1 % as the
    // rest of the machine; the three voices in turn
    reg [8:0] audio_cnt = 9'd0;
    reg signed [9:0] audio_sum = 10'sd0, audio_out_register = 10'sd0;
    always @(posedge clk) begin
        if (reset) begin
            audio_cnt <= 9'd0;
            audio_ch <= 2'd0;
            audio_sum <= 10'sd0;
            audio_out_register <= 10'sd0;
            audio_ch_cnt[0] <= 20'd0; audio_ch_cnt[1] <= 20'd0; audio_ch_cnt[2] <= 20'd0;
        end else begin
            if (audio_cnt != 9'd340) audio_cnt <= audio_cnt + 9'd1;
            else begin
                audio_cnt <= 9'd0;
                audio_ch_cnt[audio_ch] <= audio_ch_cnt[audio_ch] + freq;
                if (audio_ch < 2'd2) begin
                    audio_ch <= audio_ch + 2'd1;
                    audio_sum <= audio_sum + {{2{dout_wave[7]}}, dout_wave};
                end else begin
                    audio_ch <= 2'd0;
                    audio_out_register <= audio_sum;
                    audio_sum <= {{2{dout_wave[7]}}, dout_wave};
                end
            end
        end
    end
    // unsigned for the platform, 10 bits of signed sum into 16 (and the
    // sound enable latch of the board)
    wire [9:0] audio_u = {~audio_out_register[9], audio_out_register[8:0]};
    assign audio = (reset || !sound_en) ? 16'h8000 : {audio_u, 6'd0};

    // ---- the picture ----
    // 616 steps a line, 329 lines (288 drawn): 405,328 clocks a frame, the
    // original's 405,504
    reg [9:0] x = 10'd0;
    reg [8:0] row = 9'd0;
    always @(posedge clk) begin
        if (reset) begin
            x <= 10'd0;
            row <= 9'd0;
        end else if (ce_x) begin
            if (x == 10'd615) begin
                x <= 10'd0;
                row <= row == 9'd328 ? 9'd0 : row + 9'd1;
            end else
                x <= x + 10'd1;
        end
    end

    wire [7:0] r8, g8, b8;
    video #(.VIDEO_WIDE(0)) video_inst (
        .clk(clk), .resetn(!reset), .ce(ce_x),
        .rom_sprite_addr(sprite_addr), .rom_sprite_data(sprite_data),
        .rom_tile_addr(tile_addr), .rom_tile_data(tile_data),
        .rom_cmap_addr(cmap_addr), .rom_cmap_data(cmap_data8[3:0]),
        .rom_pal_addr(pal_addr), .rom_pal_data(pal_data),
        .mem_en(!mreq_n && cpu_a[14:12] == 3'h4),            // 4 KB RAM at 0x4000
        .mem_spr_en(!mreq_n && !wr_n && cpu_a[14:4] == 11'h506),   // sprite positions
        .mem_addr(cpu_a[11:0]), .mem_din(cpu_do), .mem_dout(dout_ram),
        .mem_wr_n(wr_n),
        .vbi(vbi),
        .r(r8), .g(g8), .b(b8),
        .x({1'b0, x}), .y({row, 1'b1})
    );

    // the video's output is one step behind its counters
    localparam [9:0] XSTART = 10'd160;           // the video's game area
    reg [9:0] xd = 10'd0;
    reg [8:0] rowd = 9'd0;
    always @(posedge clk) if (ce_x) begin
        xd <= x;
        rowd <= row;
    end
    wire [9:0] col2 = xd - XSTART;
    wire in_game = xd >= XSTART && xd < XSTART + 10'd448 && rowd < 9'd288 &&
                   col2[0] == CAP_PHASE;
    wire [7:0] ux = col2[8:1];                      // 0..223, left to right
    wire [8:0] uy = rowd;                           // 0..287, top to bottom
    wire [2:0] r3 = r8[7:5], g3 = g8[7:5];
    wire [1:0] b2 = b8[7:6];
    // the levels of the board's resistor network (1000, 470 and 220 ohm for
    // red and green, 470 and 220 for blue): 0x21, 0x47, 0x97 and 0x51, 0xae
    wire [7:0] rl = (r3[0] ? 8'h21 : 8'h00) + (r3[1] ? 8'h47 : 8'h00) + (r3[2] ? 8'h97 : 8'h00);
    wire [7:0] gl = (g3[0] ? 8'h21 : 8'h00) + (g3[1] ? 8'h47 : 8'h00) + (g3[2] ? 8'h97 : 8'h00);
    wire [7:0] bl = (b2[0] ? 8'h51 : 8'h00) + (b2[1] ? 8'hae : 8'h00);
    reg vblank_was = 1'b0;
    always @(posedge clk) begin
        pix_valid <= 1'b0;
        frame_done <= 1'b0;
        if (tick) begin
            if (in_game) begin
                pix_valid <= 1'b1;
                // the screen turned half a turn when the game flips it
                pix_x <= flip ? 9'd287 - uy : uy;
                pix_y <= flip ? {1'b0, ux} : 9'd223 - {1'b0, ux};
                pix_rgb <= {rl[7:3], gl[7:3], bl[7:3]};
            end
            if (rowd == 9'd288 && xd == 10'd0) frame_done <= 1'b1;
        end
    end
endmodule
