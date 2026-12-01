// Data East arcade core (Karnov, Chelnov, Wonder Planet) for this project's Tang
// Nano 20K with its external controller. Derived from upstream NanoDeco's
// src/nanodeco.v (Dan MacDonald, GPL-3.0), which wraps Jotego's jtkarnov.
//
// Against upstream: the games arrive as files mounted on the SD card (not from
// the configuration flash), input comes from the system over SPI (not SNES pads
// on the board's pins), there is no menu of its own and no I2S speaker output
// (its pins are the SPI link on this system). The game, the SDRAM controller
// and the video timing are upstream's.
// SPDX-License-Identifier: GPL-3.0-only

module nd_tn20k_top #(
    parameter CONFIG_FILE = "config.hex",
    parameter SD_SIMULATE = 0,
    parameter integer SETTLE_BITS = 16
)(
    input         sys_clk,      // 27 MHz

    // HDMI
    output  [2:0] tmds_d_p, tmds_d_n,
    output        tmds_clk_p, tmds_clk_n,

    // system controller, SPI
    input         spi_csn,
    input         spi_sck,
    input         spi_mosi,
    output        spi_miso,
    output        spi_irqn,

    // SD card
    output        sd_clk,
    inout         sd_cmd,
    inout   [3:0] sd_dat,

    output  [5:0] led,          // active low, see the end of this file

    // Embedded SDRAM
    output        O_sdram_clk,
    output        O_sdram_cke,
    output        O_sdram_cs_n,
    output        O_sdram_cas_n,
    output        O_sdram_ras_n,
    output        O_sdram_wen_n,
    inout  [31:0] IO_sdram_dq,
    output [10:0] O_sdram_addr,
    output  [1:0] O_sdram_ba,
    output  [3:0] O_sdram_dqm
`ifdef VERILATOR
   ,output [15:0] sim_sdram_din     // simulation only, see tang_sdram.v
`endif
);

// ---------------------------------------------------------------------------
// Clocks and resets
wire clk, clk_sdram, clk_tmds, clk_pixel, locked;

nd_pll u_pll(
    .clk27      ( sys_clk   ),
    .clk48      ( clk       ),
    .clk48_sdram( clk_sdram ),
    .clk_tmds   ( clk_tmds  ),
    .clk_pixel  ( clk_pixel ),
    .locked     ( locked    )
);

assign O_sdram_clk = clk_sdram;

// The reset only waits for the first PLL lock.
reg [7:0] por_cnt = 0;
reg       rst_sys = 1;
reg       locked_once = 0;
always @(posedge clk) begin
    if( locked ) locked_once <= 1;
    if( !locked && !locked_once ) begin
        por_cnt <= 0;
        rst_sys <= 1;
    end else begin
        if( !(&por_cnt) ) por_cnt <= por_cnt + 8'd1;
        rst_sys <= ~&por_cnt;
    end
end

reg [2:0] hrst_s = 3'b111;
always @(posedge clk_pixel) hrst_s <= { hrst_s[1:0], ~locked_once };

// Pixel clock enable for the game. The arcade runs at 6 MHz (48 MHz / 8),
// 384x272 pixels a frame: 57.44 Hz. To match the 60 Hz HDMI output exactly,
// the pixel clock is 48 MHz * 408/3125 = 6.2669 MHz instead, so one arcade
// frame takes 104448 * 3125/408 = 800000 clocks of 48 MHz = 16.667 ms, the
// same as the HDMI frame (800x525 at 25.2 MHz, which comes from the same
// 27 MHz crystal). Only the video timing (and so the game's speed, which
// follows the frames) is 4.4% faster; the CPUs and sound chips keep their
// own clocks. pxl2_cen is not used by jtkarnov.
reg  [11:0] pxl_acc = 0;
reg         pxl_cen = 0;
wire [12:0] pxl_nx  = { 1'b0, pxl_acc } + 13'd408;
always @(posedge clk) begin
    pxl_cen <= pxl_nx >= 13'd3125;
    pxl_acc <= pxl_nx >= 13'd3125 ? pxl_nx[11:0] - 12'd3125 : pxl_nx[11:0];
end
wire pxl2_cen = pxl_cen;

// ---------------------------------------------------------------------------
// The system: SPI, menu, input, SD card
wire        sd_rstart, sd_rbusy, sd_rdone, sd_outen;
wire [31:0] sd_rsector;
wire  [8:0] sd_outaddr;
wire  [7:0] sd_outbyte, sd_image_mounted;
wire [63:0] sd_image_size;
wire        osd_strobe, mcu_start, config_read;
wire  [7:0] mcu_data;
wire  [6:0] joy1, joy2;
wire  [1:0] start_btn, coin_btn;
wire        cfg_reset;
wire  [2:0] cfg_lives, cfg_difficulty;
wire  [1:0] cfg_volume;
wire  [1:0] sys_leds;

companion_nd #(
    .CONFIG_FILE( CONFIG_FILE ),
    .SD_SIMULATE( SD_SIMULATE )
) u_system(
    .clk            ( clk              ),
    .reset          ( rst_sys          ),
    .spi_csn        ( spi_csn          ),
    .spi_sck        ( spi_sck          ),
    .spi_mosi       ( spi_mosi         ),
    .spi_miso       ( spi_miso         ),
    .spi_irqn       ( spi_irqn         ),
    .sd_clk         ( sd_clk           ),
    .sd_cmd         ( sd_cmd           ),
    .sd_dat         ( sd_dat           ),
    .sd_rstart      ( sd_rstart        ),
    .sd_rsector     ( sd_rsector       ),
    .sd_rbusy       ( sd_rbusy         ),
    .sd_rdone       ( sd_rdone         ),
    .sd_outen       ( sd_outen         ),
    .sd_outaddr     ( sd_outaddr       ),
    .sd_outbyte     ( sd_outbyte       ),
    .sd_image_mounted( sd_image_mounted ),
    .sd_image_size  ( sd_image_size    ),
    .osd_strobe     ( osd_strobe       ),
    .mcu_start      ( mcu_start        ),
    .mcu_data       ( mcu_data         ),
    .joy1           ( joy1             ),
    .joy2           ( joy2             ),
    .start_btn      ( start_btn        ),
    .coin_btn       ( coin_btn         ),
    .cfg_reset      ( cfg_reset        ),
    .cfg_lives      ( cfg_lives        ),
    .cfg_difficulty ( cfg_difficulty   ),
    .cfg_volume     ( cfg_volume       ),
    .config_read    ( config_read      ),
    .leds           ( sys_leds         )
);

// ---------------------------------------------------------------------------
// The game file
wire [20:0] file_addr;
wire  [7:0] ioctl_dout;
wire        ioctl_wr, ioctl_rom, dwnld_busy, sdram_init;
wire        loading, game_ready, game_bad;
wire [15:0] file_dips;
wire  [7:0] file_vol;
wire  [1:0] file_flags;
wire  [5:0] progress;
wire [25:0] ioctl_addr = { 5'd0, file_addr };

nd_loader #(.SETTLE_BITS(SETTLE_BITS)) u_loader(
    .clk        ( clk                 ),
    .reset      ( rst_sys             ),
    .mem_ready  ( ~sdram_init         ),
    .mounted    ( sd_image_mounted[0] ),
    .image_size ( sd_image_size       ),
    .sd_rstart  ( sd_rstart           ),
    .sd_rsector ( sd_rsector          ),
    .sd_rbusy   ( sd_rbusy            ),
    .sd_rdone   ( sd_rdone            ),
    .sd_outen   ( sd_outen            ),
    .sd_outaddr ( sd_outaddr          ),
    .sd_outbyte ( sd_outbyte          ),
    .ioctl_addr ( file_addr           ),
    .ioctl_dout ( ioctl_dout          ),
    .ioctl_wr   ( ioctl_wr            ),
    .ioctl_rom  ( ioctl_rom           ),
    .dwnld_busy ( dwnld_busy          ),
    .loading    ( loading             ),
    .ready      ( game_ready          ),
    .bad        ( game_bad            ),
    .dipsw      ( file_dips           ),
    .snd_vol    ( file_vol            ),
    .flags      ( file_flags          ),
    .progress   ( progress            )
);

// The board's DIP switches: the file's defaults with the menu's choices laid
// over them. Lives are bits 9:8 in all three games (3: 11, 5: 10, 1: 01,
// infinite: 00), difficulty (easy 10, normal 11, hard 01, hardest 00) is bits
// 13:12 in Karnov and 11:10 in the other two. Registered: the game reads them
// as a port.
function [1:0] lives_bits(input [2:0] v);
    lives_bits = v == 3'd1 ? 2'b01 : v == 3'd2 ? 2'b11 : v == 3'd3 ? 2'b10 : 2'b00;
endfunction
function [1:0] diff_bits(input [2:0] v);
    diff_bits = v == 3'd1 ? 2'b10 : v == 3'd2 ? 2'b11 : v == 3'd3 ? 2'b01 : 2'b00;
endfunction

wire       lives_set = cfg_lives != 3'd0, diff_set = cfg_difficulty != 3'd0;
wire       diff_low  = file_flags[1];
reg [15:0] dipsw = 16'hffff;
reg  [7:0] snd_vol = 0;
always @(posedge clk) begin
    dipsw[7:0]   <= file_dips[7:0];
    dipsw[9:8]   <= lives_set ? lives_bits(cfg_lives) : file_dips[9:8];
    dipsw[11:10] <= (diff_set && diff_low)  ? diff_bits(cfg_difficulty) : file_dips[11:10];
    dipsw[13:12] <= (diff_set && !diff_low) ? diff_bits(cfg_difficulty) : file_dips[13:12];
    dipsw[15:14] <= file_dips[15:14];
    case( cfg_volume )
        2'd0:    snd_vol <= 8'd0;
        2'd1:    snd_vol <= { 2'd0, file_vol[7:2] };
        2'd2:    snd_vol <= { 1'd0, file_vol[7:1] };
        default: snd_vol <= file_vol;
    endcase
end

// The game runs when there is one and the system has let go of reset.
reg game_rst = 1;
always @(posedge clk) game_rst <= rst_sys | cfg_reset | ~game_ready | loading;

// The "24 MHz" part of the game (MCU, sound CPU, FM chips) runs on the 48 MHz
// clock too, with its clock enables halved in jtkarnov_game_sdram.v (upstream).
reg [2:0] rst24_s = 3'b111;
always @(posedge clk) rst24_s <= { rst24_s[1:0], game_rst };
wire rst24 = rst24_s[2];

// JTFRAME joystick format with JTFRAME_JOY_RLDU, active low:
//   [6:4] buttons 3..1, [3:0] = R L D U
wire [7:0] joystick1 = { 1'b1, ~joy1 }, joystick2 = { 1'b1, ~joy2 };
wire [3:0] cab_1p    = { 2'b11, ~start_btn };
// Chelnov's coin A slot can only be set to 2 or more credits a coin, so both
// coin buttons go to its second slot (as upstream does).
wire [3:0] coin      = file_flags[0] ? { 2'b11, ~|coin_btn, 1'b1 }
                                     : { 2'b11, ~coin_btn };

// ---------------------------------------------------------------------------
// Game + JTFRAME memory glue
wire [21:0] ba0_addr, ba1_addr, ba2_addr, ba3_addr, prog_addr;
wire  [3:0] ba_rd, ba_wr, ba_dst, ba_dok, ba_rdy, ba_ack;
wire [15:0] ba0_din, ba1_din, ba2_din, ba3_din, prog_data, sdram_dout;
wire  [1:0] ba0_dsn, ba1_dsn, ba2_dsn, ba3_dsn, prog_ba, prog_mask;
wire        prog_we, prog_rd, prog_rdy, prog_ack, prog_dst, prog_dok;
wire  [3:0] red, green, blue;
wire        LHBL, LVBL, HS, VS, dip_flip, sample, snd_peak;
wire signed [15:0] snd;
wire  [5:0] snd_vu;
wire  [7:0] debug_view;

// RAM_OFFSET moved from 0x100000 to 0x40000 words so that every bank fits in
// the 1 MB (2^19 words) available per bank on the 16-bit half of the SDRAM.
jtkarnov_game_sdram #(.RAM_OFFSET(32'h40000)) u_game(
    .rst        ( game_rst      ),
    .clk        ( clk           ),
    .rst24      ( rst24         ),
    .clk24      ( clk           ),
    .rst96      ( game_rst      ),
    .clk96      ( clk           ),
    .pxl2_cen   ( pxl2_cen      ),
    .pxl_cen    ( pxl_cen       ),
    .red        ( red           ),
    .green      ( green         ),
    .blue       ( blue          ),
    .LHBL       ( LHBL          ),
    .LVBL       ( LVBL          ),
    .HS         ( HS            ),
    .VS         ( VS            ),
    .cab_1p     ( cab_1p        ),
    .coin       ( coin          ),
    .joystick1  ( joystick1     ),
    .joystick2  ( joystick2     ),
    .joystick3  ( 8'hff         ),
    .joystick4  ( 8'hff         ),
    .dial_x     ( 2'd0          ),
    .dial_y     ( 2'd0          ),
    .joyana_l1  ( 16'd0         ), .joyana_l2( 16'd0 ), .joyana_l3( 16'd0 ), .joyana_l4( 16'd0 ),
    .joyana_r1  ( 16'd0         ), .joyana_r2( 16'd0 ), .joyana_r3( 16'd0 ), .joyana_r4( 16'd0 ),
    .snd_en     ( 6'h3f         ),
    .snd_vol    ( snd_vol       ),
    .status     ( 32'd0         ),
    .dipsw      ( { 16'hffff, dipsw } ),
    .dip_pause  ( 1'b1          ),
    .dip_test   ( 1'b1          ),
    .service    ( 1'b1          ),
    .tilt       ( 1'b1          ),
    .dip_flip   ( dip_flip      ),
    .dip_fxlevel( 2'd0          ),
    .gfx_en     ( 4'hf          ),
    .debug_bus  ( 8'd0          ),
    .debug_view ( debug_view    ),

    .ioctl_addr ( ioctl_addr    ),
    .ioctl_dout ( ioctl_dout    ),
    .ioctl_wr   ( ioctl_wr      ),
    .ioctl_rom  ( ioctl_rom     ),
    .ioctl_ram  ( 1'b0          ),
    .dwnld_busy ( dwnld_busy    ),
    .data_read  ( sdram_dout    ),
    .ioctl_cart ( 1'b0          ),

    .ba0_addr   ( ba0_addr      ),
    .ba1_addr   ( ba1_addr      ),
    .ba2_addr   ( ba2_addr      ),
    .ba3_addr   ( ba3_addr      ),
    .ba_rd      ( ba_rd         ),
    .ba_wr      ( ba_wr         ),
    .ba_dst     ( ba_dst        ),
    .ba_dok     ( ba_dok        ),
    .ba_rdy     ( ba_rdy        ),
    .ba_ack     ( ba_ack        ),
    .ba0_din    ( ba0_din       ),
    .ba1_din    ( ba1_din       ),
    .ba2_din    ( ba2_din       ),
    .ba3_din    ( ba3_din       ),
    .ba0_dsn    ( ba0_dsn       ),
    .ba1_dsn    ( ba1_dsn       ),
    .ba2_dsn    ( ba2_dsn       ),
    .ba3_dsn    ( ba3_dsn       ),
    .prog_data  ( prog_data     ),
    .prog_rdy   ( prog_rdy      ),
    .prog_ack   ( prog_ack      ),
    .prog_dst   ( prog_dst      ),
    .prog_dok   ( prog_dok      ),
    .prog_ba    ( prog_ba       ),
    .prog_we    ( prog_we       ),
    .prog_rd    ( prog_rd       ),
    .prog_mask  ( prog_mask     ),
    .prog_addr  ( prog_addr     ),
    .snd        ( snd           ),
    .snd_vu     ( snd_vu        ),
    .snd_peak   ( snd_peak      ),
    .sample     ( sample        )
);

// The SDRAM controller's reset is the power on reset (upstream registers it
// once more in its calibration stub).
reg sdram_rst = 1;
always @(posedge clk) sdram_rst <= rst_sys;

tang_sdram u_sdram(
    .rst        ( sdram_rst     ),
    .clk        ( clk           ),
    .init       ( sdram_init    ),
    .prog_en    ( ioctl_rom | dwnld_busy ),
    .dq_neg     ( 1'b1          ),   // read data on the falling edge
    .ba0_addr   ( ba0_addr      ),
    .ba1_addr   ( ba1_addr      ),
    .ba2_addr   ( ba2_addr      ),
    .ba3_addr   ( ba3_addr      ),
    .ba_rd      ( ba_rd         ),
    .ba_wr      ( ba_wr         ),
    .ba0_din    ( ba0_din       ),
    .ba1_din    ( ba1_din       ),
    .ba2_din    ( ba2_din       ),
    .ba3_din    ( ba3_din       ),
    .ba0_dsn    ( ba0_dsn       ),
    .ba1_dsn    ( ba1_dsn       ),
    .ba2_dsn    ( ba2_dsn       ),
    .ba3_dsn    ( ba3_dsn       ),
    .ba_ack     ( ba_ack        ),
    .ba_rdy     ( ba_rdy        ),
    .ba_dst     ( ba_dst        ),
    .ba_dok     ( ba_dok        ),
    .dout       ( sdram_dout    ),
    .prog_addr  ( prog_addr     ),
    .prog_data  ( prog_data     ),
    .prog_dsn   ( prog_mask     ),
    .prog_ba    ( prog_ba       ),
    .prog_we    ( prog_we       ),
    .prog_rd    ( prog_rd       ),
    .prog_dok   ( prog_dok      ),
    .prog_rdy   ( prog_rdy      ),
    .prog_dst   ( prog_dst      ),
    .prog_ack   ( prog_ack      ),
    .IO_sdram_dq( IO_sdram_dq   ),
    .O_sdram_addr(O_sdram_addr  ),
    .O_sdram_ba ( O_sdram_ba    ),
    .O_sdram_dqm( O_sdram_dqm   ),
    .O_sdram_wen_n(O_sdram_wen_n),
    .O_sdram_cas_n(O_sdram_cas_n),
    .O_sdram_ras_n(O_sdram_ras_n),
    .O_sdram_cs_n( O_sdram_cs_n ),
    .O_sdram_cke( O_sdram_cke   )
`ifdef VERILATOR
   ,.sim_sdram_din( sim_sdram_din )
`endif
);

// ---------------------------------------------------------------------------
// Video and audio out
wire [1:0] status = loading ? 2'd1 : game_bad ? 2'd2 : !game_rst ? 2'd3 : 2'd0;
reg signed [15:0] snd_out = 0;
always @(posedge clk) snd_out <= game_rst ? 16'sd0 : snd;

nd_video u_video(
    .clk        ( clk           ),
    .pxl_cen    ( pxl_cen       ),
    .red        ( red           ),
    .green      ( green         ),
    .blue       ( blue          ),
    .LHBL       ( LHBL          ),
    .LVBL       ( LVBL          ),
    .snd        ( snd_out       ),
    .status     ( status        ),
    .progress   ( progress      ),
    .osd_strobe ( osd_strobe    ),
    .osd_start  ( mcu_start     ),
    .osd_data   ( mcu_data      ),
    .clk_pixel  ( clk_pixel     ),
    .clk_tmds   ( clk_tmds      ),
    .hdmi_rst   ( hrst_s[2]     ),
    .tmds_d_p   ( tmds_d_p      ),
    .tmds_d_n   ( tmds_d_n      ),
    .tmds_clk_p ( tmds_clk_p    ),
    .tmds_clk_n ( tmds_clk_n    )
);

// LEDs (active low), for the board:
//   0 = loading, 1 = game running,
//   2 = blinks with the game's frames (every 32 frames),
//   3 = the 68000 read its program from the SDRAM in the last frame,
//   4 = the last game frame had a pixel that wasn't black,
//   5 = the system has read the core's menu
reg  [4:0] dbg_frames = 0;
reg        dbg_main = 0, dbg_main_frame = 0;
reg        dbg_lit = 0, dbg_lit_frame = 0, dbg_lvbl_l = 0;
always @(posedge clk) begin
    dbg_lvbl_l <= LVBL;
    if( LVBL & ~dbg_lvbl_l ) begin
        dbg_frames    <= dbg_frames + 5'd1;
        dbg_lit_frame <= dbg_lit;
        dbg_lit       <= 0;
        dbg_main_frame <= dbg_main;
        dbg_main       <= 0;
    end
    if( pxl_cen && LHBL && LVBL && (red != 0 || green != 0 || blue != 0) ) dbg_lit <= 1;
    if( ba_rd[0] && ba_ack[0] ) dbg_main <= 1;
end
assign led = ~{ config_read, dbg_lit_frame && !game_rst,
                dbg_main_frame && !game_rst, dbg_frames[4] && !game_rst,
                !game_rst, loading };

endmodule
