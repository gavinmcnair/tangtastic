// Everything of the Pac-Man core but the clocks, HDMI encoder and pins, as
// simulated: the Companion's side, the game file loader, the machine, the
// turning picture's frame buffer, the video side and the sound's way out.
// SPDX-License-Identifier: GPL-3.0-only
module pacman_machine #(
    parameter CONFIG_FILE = "config.hex",
    parameter SD_SIMULATE = 0,
    parameter integer LOADER_SETTLE_BITS = 16,
    parameter integer SDRAM_INIT_CYCLES = 10000
) (
    input  wire        clk,            // 24.3 MHz: machine and Companion
    input  wire        reset,          // power on only
    input  wire        clk_mem,        // 48.6 MHz: frame buffer
    input  wire        mem_reset,
    input  wire        clk_pixel,      // 74.25 MHz
    input  wire        pixel_reset,
    input  wire [10:0] cx,
    input  wire [9:0]  cy,
    output wire [23:0] rgb,
    output reg  [15:0] audio_sample,   // signed, in clk_pixel

    input  wire        spi_csn,
    input  wire        spi_sck,
    input  wire        spi_mosi,
    output wire        spi_miso,
    output wire        spi_irqn,

    output wire        sd_clk,
    inout  wire        sd_cmd,
    inout  wire [3:0]  sd_dat,

    inout  wire [31:0] sdram_dq,
    output wire [10:0] sdram_a,
    output wire [1:0]  sdram_ba,
    output wire [3:0]  sdram_dqm,
    output wire        sdram_cs_n,
    output wire        sdram_ras_n,
    output wire        sdram_cas_n,
    output wire        sdram_we_n,
    output wire        sdram_cke,

    output wire [5:0]  leds            // lit = 1
);
    // what the machine below takes as a game file
    wire [19:0] image_bytes;
    wire [15:0] image_games;

    // ---- the Companion ----
    wire        sd_rstart, sd_rbusy, sd_rdone, sd_outen;
    wire [31:0] sd_rsector;
    wire [8:0]  sd_outaddr;
    wire [7:0]  sd_outbyte, mounted;
    wire [63:0] image_size;
    wire        osd_strobe, mcu_start;
    wire [7:0]  mcu_data, pad_ctl;
    wire        cfg_reset, cfg_small, cfg_full, cfg_hard, cfg_names, cfg_cocktail, config_read;
    wire [1:0]  cfg_monitor, cfg_volume, cfg_lives, cfg_bonus, cfg_coinage, pico_leds;

    companion_pacman #(.CONFIG_FILE(CONFIG_FILE), .SD_SIMULATE(SD_SIMULATE)) companion (
        .clk(clk), .reset(reset),
        .spi_csn(spi_csn), .spi_sck(spi_sck), .spi_mosi(spi_mosi),
        .spi_miso(spi_miso), .spi_irqn(spi_irqn),
        .sd_clk(sd_clk), .sd_cmd(sd_cmd), .sd_dat(sd_dat),
        .sd_rstart(sd_rstart), .sd_rsector(sd_rsector), .sd_rbusy(sd_rbusy),
        .sd_rdone(sd_rdone), .sd_outen(sd_outen), .sd_outaddr(sd_outaddr),
        .sd_outbyte(sd_outbyte), .sd_image_mounted(mounted),
        .sd_image_size(image_size),
        .osd_strobe(osd_strobe), .mcu_start(mcu_start), .mcu_data(mcu_data),
        .ctl(pad_ctl),
        .cfg_reset(cfg_reset), .cfg_small(cfg_small), .cfg_full(cfg_full),
        .cfg_monitor(cfg_monitor), .cfg_volume(cfg_volume),
        .cfg_lives(cfg_lives), .cfg_bonus(cfg_bonus), .cfg_coinage(cfg_coinage),
        .cfg_hard(cfg_hard), .cfg_names(cfg_names), .cfg_cocktail(cfg_cocktail),
        .config_read(config_read), .leds(pico_leds)
    );

    // ---- the game file ----
    wire        loading, loaded, load_start, rejected, byte_valid;
    wire [31:0] file_size;
    wire [7:0]  byte_data;

    companion_rom_loader #(.MAX_BYTES(32'd1048576), .SETTLE_BITS(LOADER_SETTLE_BITS)) loader (
        .clk(clk), .reset(reset),
        .mounted(mounted[0]), .image_size(image_size),
        .sd_rstart(sd_rstart), .sd_rsector(sd_rsector), .sd_rbusy(sd_rbusy),
        .sd_rdone(sd_rdone), .sd_outen(sd_outen), .sd_outaddr(sd_outaddr),
        .sd_outbyte(sd_outbyte), .sd_active(),
        .loading(loading), .loaded(loaded), .start(load_start), .size(file_size),
        .rejected(rejected), .data(byte_data), .valid(byte_valid), .ready(1'b1)
    );

    // 16 bytes of header: "ARC1", the game number; then the ROM image
    reg [19:0] pos = 20'd0;
    reg        bad = 1'b0;
    reg        dl_wr = 1'b0;
    reg [15:0] dl_addr = 16'd0;
    reg [7:0]  dl_data = 8'd0;
    wire [19:0] offset = pos - 20'd16;
    always @(posedge clk) begin
        dl_wr <= 1'b0;
        if (load_start) begin
            pos <= 20'd0;
            bad <= file_size != {12'd0, image_bytes} + 32'd16;
        end else if (byte_valid && loading) begin
            if (pos != 20'hfffff) pos <= pos + 20'd1;
            if (pos < 20'd16) begin
                case (pos[3:0])
                    4'd0: if (byte_data != "A") bad <= 1'b1;
                    4'd1: if (byte_data != "R") bad <= 1'b1;
                    4'd2: if (byte_data != "C") bad <= 1'b1;
                    4'd3: if (byte_data != "1") bad <= 1'b1;
                    4'd4: begin
                        if (byte_data != image_games[7:0] &&
                            byte_data != image_games[15:8]) bad <= 1'b1;
                    end
                    default: ;
                endcase
            end else if (!bad && offset < image_bytes) begin
                dl_wr <= 1'b1;
                dl_addr <= offset[15:0];
                dl_data <= byte_data;
            end
        end
        if (reset) begin pos <= 20'd0; bad <= 1'b0; end
    end

    wire running = loaded && !loading && !bad;
    wire [1:0] status = loading ? 2'd1 : running ? 2'd3 :
                        (loaded && bad) || rejected ? 2'd2 : 2'd0;

    reg machine_reset = 1'b1;
    always @(posedge clk) machine_reset <= reset || !running || cfg_reset;

    // ---- controls ----
    // Pac-Man has a four way stick: of a diagonal, the direction pressed last
    wire horizontal = pad_ctl[0] || pad_ctl[1];
    wire vertical = pad_ctl[2] || pad_ctl[3];
    reg  h_was = 1'b0, v_was = 1'b0, prefer_v = 1'b0;
    always @(posedge clk) begin
        h_was <= horizontal;
        v_was <= vertical;
        if (vertical && !v_was) prefer_v <= 1'b1;
        else if (horizontal && !h_was) prefer_v <= 1'b0;
    end
    wire both = horizontal && vertical;
    // a tap of coin or start lasts at least a tenth of a second
    reg [21:0] hold_coin = 22'd0, hold_1 = 22'd0, hold_2 = 22'd0;
    always @(posedge clk) begin
        hold_coin <= pad_ctl[5] ? 22'h27ffff : hold_coin != 0 ? hold_coin - 22'd1 : 22'd0;
        hold_1 <= pad_ctl[6] ? 22'h27ffff : hold_1 != 0 ? hold_1 - 22'd1 : 22'd0;
        hold_2 <= pad_ctl[7] ? 22'h27ffff : hold_2 != 0 ? hold_2 - 22'd1 : 22'd0;
    end
    reg [7:0] ctl = 8'd0;
    always @(posedge clk)
        ctl <= {hold_2 != 0, hold_1 != 0, hold_coin != 0, pad_ctl[4],
                pad_ctl[3:2] & {2{!(both && !prefer_v)}},
                pad_ctl[1:0] & {2{!(both && prefer_v)}}};

    // ---- the machine ----
    wire        pix_valid, frame_done;
    wire [8:0]  pix_x, pix_y;
    wire [14:0] pix_rgb;
    wire [15:0] audio_raw;
    pacman_core core (
        .clk(clk), .reset(machine_reset),
        .dl_wr(dl_wr), .dl_addr(dl_addr), .dl_data(dl_data),
        .ctl(ctl),
        .dip_coinage(cfg_coinage), .dip_lives(cfg_lives), .dip_bonus(cfg_bonus),
        .dip_hard(cfg_hard), .dip_names(cfg_names), .dip_cocktail(cfg_cocktail),
        .pix_valid(pix_valid), .pix_x(pix_x), .pix_y(pix_y), .pix_rgb(pix_rgb),
        .frame_done(frame_done), .audio(audio_raw),
        .image_bytes(image_bytes), .image_games(image_games)
    );

    // ---- turning the picture ----
    // The beam's picture is 288 x 224 with the monitor on its side. Upright,
    // its line y becomes screen column 223 - y and its pixel x screen line x.
    wire [8:0] turned_x = cfg_monitor == 2'd0 ? 9'd223 - pix_y :
                          cfg_monitor == 2'd1 ? pix_y : pix_x;
    wire [8:0] turned_y = cfg_monitor == 2'd0 ? pix_x :
                          cfg_monitor == 2'd1 ? 9'd287 - pix_x : pix_y;
    reg        wr_toggle = 1'b0, done_toggle = 1'b0;
    reg [17:0] wr_addr = 18'd0;
    reg [15:0] wr_data = 16'd0;
    always @(posedge clk) begin
        if (pix_valid) begin
            wr_toggle <= !wr_toggle;
            wr_addr <= {turned_y, turned_x};
            wr_data <= {1'b0, pix_rgb};
        end
        if (frame_done) done_toggle <= !done_toggle;
    end

    wire        rd_toggle, rd_bank, screen_toggle, lb_we, mem_ready, mem_overflow;
    wire [8:0]  rd_line;
    wire [7:0]  rd_words;
    wire [8:0]  lb_addr;
    wire [31:0] lb_data;

    fb_sdram #(.INIT_CYCLES(SDRAM_INIT_CYCLES)) frames (
        .clk(clk_mem), .reset(mem_reset),
        .wr_toggle(wr_toggle), .wr_addr(wr_addr), .wr_data(wr_data),
        .done_toggle(done_toggle),
        .rd_toggle(rd_toggle), .rd_line(rd_line), .rd_bank(rd_bank),
        .rd_words(rd_words), .screen_toggle(screen_toggle),
        .lb_we(lb_we), .lb_addr(lb_addr), .lb_data(lb_data),
        .ready(mem_ready), .overflow(mem_overflow),
        .sdram_cke(sdram_cke), .sdram_cs_n(sdram_cs_n),
        .sdram_ras_n(sdram_ras_n), .sdram_cas_n(sdram_cas_n),
        .sdram_we_n(sdram_we_n), .sdram_a(sdram_a), .sdram_ba(sdram_ba),
        .sdram_dqm(sdram_dqm), .sdram_dq(sdram_dq)
    );

    fb_video video (
        .clk_mem(clk_mem), .lb_we(lb_we), .lb_addr(lb_addr), .lb_data(lb_data),
        .clk(clk), .small_screen(cfg_small), .full_height(cfg_full),
        .sideways(cfg_monitor == 2'd2), .status(status),
        .osd_strobe(osd_strobe), .osd_start(mcu_start), .osd_data(mcu_data),
        .clk_pixel(clk_pixel), .pixel_reset(pixel_reset), .cx(cx), .cy(cy),
        .rgb(rgb),
        .rd_toggle(rd_toggle), .rd_line(rd_line), .rd_bank(rd_bank),
        .rd_words(rd_words), .screen_toggle(screen_toggle)
    );

    // ---- sound: 48 kHz, the constant part removed, volume ----
    reg [8:0]  tick = 9'd0;
    reg [25:0] level = 26'd0;           // the constant part, times 1024
    reg signed [15:0] sample = 16'sd0;
    reg        sample_toggle = 1'b0;
    wire signed [16:0] input_s = {2'b00, audio_raw[15:1]};
    wire signed [16:0] mean_s = {1'b0, level[25:10]};
    wire signed [16:0] diff = input_s - mean_s;
    wire signed [15:0] clipped = diff > 17'sd32767 ? 16'sd32767 :
                                 diff < -17'sd32768 ? -16'sd32768 : diff[15:0];
    always @(posedge clk) begin
        tick <= tick == 9'd505 ? 9'd0 : tick + 9'd1;
        if (tick == 9'd0) begin
            level <= level + {{9{diff[16]}}, diff};
            sample <= cfg_volume == 2'd0 ? 16'sd0 :
                      cfg_volume == 2'd1 ? clipped >>> 2 :
                      cfg_volume == 2'd2 ? clipped >>> 1 : clipped;
            sample_toggle <= !sample_toggle;
        end
        if (reset) level <= 26'd0;
    end
    reg [2:0] s_sample = 3'd0;
    always @(posedge clk_pixel) begin
        s_sample <= {s_sample[1:0], sample_toggle};
        if (s_sample[2] ^ s_sample[1]) audio_sample <= sample;
    end

    // ---- LEDs ----
    reg [23:0] beat = 24'd0;
    always @(posedge clk) beat <= beat + 24'd1;
    assign leds = {pico_leds[0] || mem_overflow, bad || rejected,
                   loading, loaded, config_read, beat[23]};
endmodule
