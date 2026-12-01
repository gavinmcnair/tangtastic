// Everything in the core except the chip-specific clocks and serialisers,
// so that the whole of it runs in simulation.
module soc #(
    parameter FLASH_WRITE = 0,       // see flash.v
    parameter CONFIG_FILE = "gen/config.hex",
    parameter FONT = "gen/font.hex",
    parameter FW0 = "gen/fw0.hex",
    parameter FW1 = "gen/fw1.hex",
    parameter FW2 = "gen/fw2.hex",
    parameter FW3 = "gen/fw3.hex",
    // the music's sizes (music_player.v); smaller in simulation
    parameter integer MUSIC_RING_LOG2 = 13,
    parameter integer MUSIC_PREFILL   = 64,
    parameter integer MUSIC_LOW       = 512,
    parameter integer MUSIC_BURST     = 32,
    parameter integer MUSIC_LONG_GAP  = 14850000,
    parameter integer SDRAM_INIT_CLOCKS = 7425,
    // 1: a test build. The memory goes to sdram_test.v instead of the music,
    // which then stays silent; the result is on "memory_test".
    parameter integer MEMORY_TEST = 0
) (
    input  wire        clk,          // 74.25 MHz
    input  wire        reset,

    input  wire        spi_csn,
    input  wire        spi_sck,
    input  wire        spi_mosi,
    output wire        spi_miso,
    output wire        spi_irqn,

    output wire        sd_clk,
    inout  wire        sd_cmd,
    inout  wire [3:0]  sd_dat,

    // the board's configuration flash
    output wire        flash_cs_n,
    output wire        flash_sck,
    output wire        flash_io0,
    inout  wire        flash_io1,
    output wire        flash_hold_n,
    output wire        flash_wp_n,

    // the HDMI socket's I2C lines, open drain
    inout  wire        ddc_scl,
    inout  wire        ddc_sda,

    output wire [23:0] rgb,
    output wire        de,
    output wire        hsync,
    output wire        vsync,

    output wire        config_read,
    output wire [1:0]  mcu_leds,
    output wire [2:0]  cpu_leds,
    output wire        cpu_trap,

    output wire        clk_audio,
    output wire [15:0] audio_left,
    output wire [15:0] audio_right,
    output wire        hdmi_on,

    // the SDRAM in the package: the menu's music
    output wire        sdram_clk,
    output wire        sdram_cke,
    output wire        sdram_cs_n,
    output wire        sdram_ras_n,
    output wire        sdram_cas_n,
    output wire        sdram_wen_n,
    output wire [10:0] sdram_addr,
    output wire [1:0]  sdram_ba,
    output wire [3:0]  sdram_dqm,
    inout  wire [31:0] sdram_dq,

    // test builds: {a word was wrong, changes each pass, a pass was right,
    // testing}
    output wire [3:0]  memory_test
);
    wire [8:0] buttons;
    wire       osd_strobe, mcu_start;
    wire [7:0] mcu_data;

    wire [7:0]  sd_rstart, sd_wstart, sd_outbyte, sd_inbyte, sd_image_mounted;
    wire [31:0] sd_rsector;
    wire [63:0] sd_image_size;
    wire        sd_rbusy, sd_rdone, sd_outen;
    wire [8:0]  sd_outaddr;
    // the menu's music: declared before their first use
    wire        aud_strobe, a_start, a_taken, a_done, a_error, a_outen;
    wire [7:0]  aud_data;
    wire [31:0] a_sector;
    wire [6:0]  music_keys;
    wire        music_we;
    wire [2:0]  music_addr;
    wire [31:0] music_wdata, music_rdata;
    wire        mem_req, mem_we, mem_ack, mem_rvalid, mem_ready;
    wire [20:0] mem_addr;
    wire [31:0] mem_wdata, mem_rdata;
    companion #(.CONFIG_FILE(CONFIG_FILE)) companion_i (
        .clk(clk), .reset(reset),
        .spi_csn(spi_csn), .spi_sck(spi_sck), .spi_mosi(spi_mosi),
        .spi_miso(spi_miso), .spi_irqn(spi_irqn),
        .sd_clk(sd_clk), .sd_cmd(sd_cmd), .sd_dat(sd_dat),
        .buttons(buttons),
        .sd_rstart(sd_rstart), .sd_wstart(sd_wstart), .sd_rsector(sd_rsector),
        .sd_rbusy(sd_rbusy), .sd_rdone(sd_rdone), .sd_outen(sd_outen),
        .sd_outaddr(sd_outaddr), .sd_outbyte(sd_outbyte), .sd_inbyte(sd_inbyte),
        .sd_image_mounted(sd_image_mounted), .sd_image_size(sd_image_size),
        .osd_strobe(osd_strobe), .mcu_start(mcu_start), .mcu_data(mcu_data),
        .config_read(config_read), .leds(mcu_leds),
        .aud_strobe(aud_strobe), .aud_data(aud_data),
        .a_start(a_start), .a_sector(a_sector), .a_taken(a_taken),
        .a_done(a_done), .a_error(a_error), .a_outen(a_outen),
        .music_keys(music_keys)
    );

    // ---- the menu's music ----
    music_player #(
        .RING_LOG2(MUSIC_RING_LOG2), .PREFILL(MUSIC_PREFILL), .LOW(MUSIC_LOW),
        .BURST(MUSIC_BURST), .LONG_GAP(MUSIC_LONG_GAP)
    ) music (
        .clk(clk), .reset(reset),
        .data_in_strobe(aud_strobe), .data_in_start(mcu_start),
        .data_in(mcu_data), .data_out(aud_data),
        .reg_we(music_we), .reg_addr(music_addr), .reg_wdata(music_wdata),
        .reg_rdata(music_rdata),
        .a_start(a_start), .a_sector(a_sector), .a_taken(a_taken),
        .a_done(a_done), .a_error(a_error), .a_outen(a_outen),
        .a_outaddr(sd_outaddr), .a_outbyte(sd_outbyte),
        .mem_req(mem_req), .mem_we(mem_we), .mem_addr(mem_addr),
        .mem_wdata(mem_wdata), .mem_ack(mem_ack && !MEMORY_TEST),
        .mem_rdata(mem_rdata), .mem_rvalid(mem_rvalid && !MEMORY_TEST),
        .mem_ready(mem_ready && !MEMORY_TEST),
        .clk_audio(clk_audio), .left(audio_left), .right(audio_right),
        .hdmi_on(hdmi_on)
    );
    wire        ram_req, ram_we;
    wire [20:0] ram_addr;
    wire [31:0] ram_wdata;
    generate if (MEMORY_TEST != 0) begin : testing
        sdram_test test (
            .clk(clk), .reset(reset), .req(ram_req), .we(ram_we),
            .addr(ram_addr), .wdata(ram_wdata), .ack(mem_ack),
            .rdata(mem_rdata), .rvalid(mem_rvalid), .ready(mem_ready),
            .running(memory_test[0]), .passed(memory_test[1]),
            .beat(memory_test[2]), .failed(memory_test[3]));
    end else begin : playing
        assign {ram_req, ram_we, ram_addr, ram_wdata} =
               {mem_req, mem_we, mem_addr, mem_wdata};
        assign memory_test = 4'd0;
    end endgenerate
    sdram_slow #(.INIT_CLOCKS(SDRAM_INIT_CLOCKS)) sdram (
        .clk(clk), .reset(reset),
        .sd_clk(sdram_clk), .sd_cke(sdram_cke), .sd_cs_n(sdram_cs_n),
        .sd_ras_n(sdram_ras_n), .sd_cas_n(sdram_cas_n), .sd_wen_n(sdram_wen_n),
        .sd_addr(sdram_addr), .sd_ba(sdram_ba), .sd_dqm(sdram_dqm),
        .sd_dq(sdram_dq),
        .req(ram_req), .we(ram_we), .addr(ram_addr), .wdata(ram_wdata),
        .ack(mem_ack), .rdata(mem_rdata), .rvalid(mem_rvalid),
        .ready(mem_ready)
    );

    wire        sd_start_read, sd_start_write, sd_abort, sd_busy, sd_mounted;
    wire [31:0] sd_sector;
    wire [7:0]  sd_mounts, buf_din, buf_dout;
    wire        buf_ce, buf_we;
    wire [8:0]  buf_addr;
    sd_client disk (
        .clk(clk), .reset(reset),
        .start_read(sd_start_read), .start_write(sd_start_write),
        .abort(sd_abort), .sector(sd_sector), .busy(sd_busy),
        .mounted(sd_mounted), .mounts(sd_mounts),
        .buf_ce(buf_ce), .buf_we(buf_we), .buf_addr(buf_addr),
        .buf_din(buf_din), .buf_dout(buf_dout),
        .rstart(sd_rstart), .wstart(sd_wstart), .rsector(sd_rsector),
        .rbusy(sd_rbusy), .rdone(sd_rdone), .outen(sd_outen),
        .outaddr(sd_outaddr), .outbyte(sd_outbyte), .inbyte(sd_inbyte),
        .image_mounted(sd_image_mounted), .image_size(sd_image_size)
    );

    wire        frame_tick;
    wire [5:0]  band_row;
    wire        band_glide;
    wire [5:0]  status_row;
    wire [23:0] background;
    wire [31:0] banner, topline, visual;
    wire        ball_put, ball_pending;
    wire [7:0]  ball_at;
    wire [31:0] ball_word;
    wire [31:0] levels;
    wire [3:0]  text_we;
    wire [9:0]  text_addr;
    wire [31:0] text_wdata;
    wire        flash_address_we, flash_go, flash_data_we;
    wire        flash_busy, flash_refused, flash_failed;
    wire [31:0] flash_wdata;
    wire [7:0]  flash_data;
    wire [1:0]  ddc_pull;
    assign ddc_scl = ddc_pull[0] ? 1'b0 : 1'bz;     // never driven high
    assign ddc_sda = ddc_pull[1] ? 1'b0 : 1'bz;
    cpu_system #(.FW0(FW0), .FW1(FW1), .FW2(FW2), .FW3(FW3)) system (
        .clk(clk), .reset(reset),
        .buttons(buttons), .frame_tick(frame_tick), .config_read(config_read),
        .band_row(band_row), .band_glide(band_glide), .status_row(status_row),
        .background(background), .banner(banner), .topline(topline),
        .visual(visual),
        .ball_put(ball_put), .ball_at(ball_at), .ball_word(ball_word),
        .ball_pending(ball_pending),
        .text_we(text_we), .text_addr(text_addr), .text_wdata(text_wdata),
        .sd_start_read(sd_start_read), .sd_start_write(sd_start_write),
        .sd_abort(sd_abort), .sd_sector(sd_sector), .sd_busy(sd_busy),
        .sd_mounted(sd_mounted), .sd_mounts(sd_mounts),
        .buf_ce(buf_ce), .buf_we(buf_we), .buf_addr(buf_addr),
        .buf_din(buf_din), .buf_dout(buf_dout),
        .flash_address_we(flash_address_we), .flash_go(flash_go),
        .flash_data_we(flash_data_we), .flash_wdata(flash_wdata),
        .flash_busy(flash_busy), .flash_refused(flash_refused),
        .flash_failed(flash_failed), .flash_data(flash_data),
        .ddc_pull(ddc_pull), .pico_select(spi_csn), .ddc_level({ddc_sda, ddc_scl}),
        .music_keys(music_keys), .music_we(music_we), .music_addr(music_addr),
        .music_wdata(music_wdata), .music_rdata(music_rdata),
        .leds(cpu_leds), .trap(cpu_trap)
    );

    flash #(.ENABLE_WRITE(FLASH_WRITE)) flash_i (
        .clk(clk), .reset(reset),
        .address_we(flash_address_we), .data_we(flash_data_we), .go(flash_go),
        .wdata(flash_wdata), .busy(flash_busy), .refused(flash_refused),
        .failed(flash_failed), .data(flash_data),
        .cs_n(flash_cs_n), .sck(flash_sck), .io0(flash_io0), .io1(flash_io1),
        .hold_n(flash_hold_n), .wp_n(flash_wp_n)
    );

    // the music's loudness by pitch, for the visualisations
    spectrum meter (.clk(clk), .clk_audio(clk_audio), .left(audio_left),
        .right(audio_right), .frame(frame_tick), .levels(levels));

    video #(.FONT(FONT)) video_i (
        .clk(clk), .reset(reset),
        .text_we(text_we), .text_addr(text_addr), .text_wdata(text_wdata),
        .band_row(band_row), .band_glide(band_glide), .status_row(status_row),
        .background(background), .banner(banner), .topline(topline),
        .visual(visual), .levels(levels),
        .clk_audio(clk_audio), .audio_left(audio_left), .audio_right(audio_right),
        .osd_strobe(osd_strobe), .osd_start(mcu_start), .osd_data(mcu_data),
        .frame_tick(frame_tick),
        .ball_put(ball_put), .ball_at(ball_at), .ball_word(ball_word),
        .ball_pending(ball_pending),
        .rgb(rgb), .de(de), .hsync(hsync), .vsync(vsync)
    );
endmodule
