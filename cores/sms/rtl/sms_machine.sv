// The whole core except what only the board has (PLLs, HDMI serialisers):
// companion link, cartridge loading and save RAM, SDRAM, console, picture and
// sound. Simulated as it stands. Written for this project.
module sms_machine #(
    parameter CONFIG_FILE = "config.hex",
    parameter [2:0]   SD_CLK_DIV = 3'd1,
    parameter         SD_SIMULATE = 0,
    parameter [17:0]  CE_N = 18'd186675,
    parameter [17:0]  CE_D = 18'd225292,
    parameter         GENLOCK = 1,
    parameter integer SETTLE = 1 << 20,
    parameter integer IDLE_FLUSH = 64_800_000,
    parameter integer MAX_AGE = 518_400_000,
    parameter integer RETRY = 130_000_000,
    parameter integer SDRAM_INIT = 12960          // 200 us at 64.8 MHz
) (
    input  wire        clk,             // 64.8 MHz
    input  wire        reset,

    input  wire        clk_pixel,       // 74.25 MHz
    input  wire        pixel_reset,
    input  wire [10:0] cx,
    input  wire [9:0]  cy,
    output wire [23:0] rgb,             // one pixel clock behind cx / cy
    output wire [15:0] audio_left,      // pixel clock domain
    output wire [15:0] audio_right,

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

    output wire [5:0]  leds
);
    wire        osd_opened;      // from the video side: the overlay was shown

    // ---- the Companion ----
    wire [7:0]  sd_rstart, sd_wstart, sd_outbyte, sd_inbyte, mounted, mcu_data;
    wire [31:0] sd_rsector;
    wire [63:0] image_size;
    wire [8:0]  sd_outaddr;
    wire        sd_rbusy, sd_rdone, sd_pending, sd_outen, osd_strobe, mcu_start, config_read;
    wire [6:0]  pad1, pad2;
    wire        cfg_reset, cfg_japan, cfg_fm, cfg_swap, cfg_save_now;
    wire [1:0]  cfg_mode, cfg_volume, cfg_zoom, mcu_leds;

    companion_sms #(
        .CONFIG_FILE(CONFIG_FILE), .SD_CLK_DIV(SD_CLK_DIV),
        .SD_SIMULATE(SD_SIMULATE)
    ) companion (
        .clk(clk), .reset(reset),
        .spi_csn(spi_csn), .spi_sck(spi_sck), .spi_mosi(spi_mosi),
        .spi_miso(spi_miso), .spi_irqn(spi_irqn),
        .sd_clk(sd_clk), .sd_cmd(sd_cmd), .sd_dat(sd_dat),
        .sd_rstart(sd_rstart), .sd_wstart(sd_wstart), .sd_rsector(sd_rsector),
        .sd_rbusy(sd_rbusy), .sd_rdone(sd_rdone), .sd_pending(sd_pending),
        .sd_outen(sd_outen),
        .sd_outaddr(sd_outaddr), .sd_outbyte(sd_outbyte), .sd_inbyte(sd_inbyte),
        .sd_image_mounted(mounted), .sd_image_size(image_size),
        .osd_strobe(osd_strobe), .mcu_start(mcu_start), .mcu_data(mcu_data),
        .release_pads(osd_opened), .pad1(pad1), .pad2(pad2),
        .cfg_reset(cfg_reset), .cfg_mode(cfg_mode), .cfg_japan(cfg_japan),
        .cfg_fm(cfg_fm), .cfg_volume(cfg_volume), .cfg_swap(cfg_swap), .cfg_zoom(cfg_zoom),
        .cfg_save_now(cfg_save_now),
        .config_read(config_read), .leds(mcu_leds)
    );

    // ---- cartridge and save RAM ----
    wire        ld_valid, ld_wr, ld_ack, save_written;
    wire [22:0] ld_addr;
    wire [7:0]  ld_wdata, ld_rdata;
    wire [5:0]  save_written_sector;
    wire        run_ok, cart_present, gg, loading, load_error;
    wire        save_attached, save_dirty, flushing;
    wire [21:0] rom_mask;
    wire        ram_ready;

    reg save_now_d;
    always @(posedge clk) save_now_d <= cfg_save_now;
    wire flush_now = (cfg_save_now && !save_now_d) || osd_opened;

    cart_ctrl #(
        .SETTLE(SETTLE), .IDLE_FLUSH(IDLE_FLUSH), .MAX_AGE(MAX_AGE),
        .RETRY(RETRY)
    ) cart (
        .clk(clk), .reset(reset), .ram_ready(ram_ready),
        .image_mounted(mounted), .image_size(image_size),
        .rstart(sd_rstart), .wstart(sd_wstart), .rsector(sd_rsector),
        .rbusy(sd_rbusy), .rdone(sd_rdone), .pending(sd_pending),
        .outen(sd_outen),
        .outaddr(sd_outaddr), .outbyte(sd_outbyte), .inbyte(sd_inbyte),
        .ld_valid(ld_valid), .ld_wr(ld_wr), .ld_addr(ld_addr),
        .ld_wdata(ld_wdata), .ld_ack(ld_ack), .ld_rdata(ld_rdata),
        .save_written(save_written), .save_written_sector(save_written_sector),
        .cfg_mode(cfg_mode), .flush_now(flush_now),
        .run_ok(run_ok), .cart_present(cart_present), .gg(gg),
        .rom_mask(rom_mask), .loading(loading), .load_error(load_error),
        .save_attached(save_attached), .save_dirty(save_dirty),
        .flushing(flushing)
    );

    // ---- starting and stopping the console ----
    // It starts at a fixed point of the HDMI frame, see sms_video.sv.
    wire frame_sms, frame_gg;
    wire want = run_ok && !cfg_reset && ram_ready;
    reg  run, run_gg;
    wire start = want && !run && (!GENLOCK || (gg ? frame_gg : frame_sms));

    always @(posedge clk) begin
        if (reset) begin
            run <= 1'b0;
            run_gg <= 1'b0;
        end else if (!want || (run && gg != run_gg))
            run <= 1'b0;
        else if (start) begin
            run <= 1'b1;
            run_gg <= gg;
        end
    end

    // ---- the console ----
    wire        ce_cpu, ce_vdp, ce_pix, ce_sp;
    sms_ce #(.N(CE_N), .D(CE_D)) enables (
        .clk(clk), .restart(start), .ce_cpu(ce_cpu), .ce_vdp(ce_vdp),
        .ce_pix(ce_pix), .ce_sp(ce_sp)
    );

    wire        rom_rd, save_rd, save_we, cpu_wait_n;
    wire [21:0] rom_addr;
    wire [14:0] save_addr;
    wire [7:0]  rom_data, save_din, save_dout, gg_top;
    wire [8:0]  x, y, height;
    wire [11:0] color;
    wire [15:0] core_l, core_r;

    sms_core core (
        .clk(clk), .run(run), .ce_cpu(ce_cpu), .ce_vdp(ce_vdp),
        .ce_pix(ce_pix), .ce_sp(ce_sp),
        .gg(run_gg), .japan(cfg_japan), .fm(cfg_fm),
        .pad1(cfg_swap ? pad2 : pad1), .pad2(cfg_swap ? pad1 : pad2),
        .rom_rd(rom_rd), .rom_addr(rom_addr), .rom_data(rom_data),
        .save_rd(save_rd), .save_we(save_we), .save_addr(save_addr),
        .save_din(save_din), .save_dout(save_dout), .cpu_wait_n(cpu_wait_n),
        .x(x), .y(y), .height(height), .gg_top(gg_top), .color(color),
        .audio_l(core_l), .audio_r(core_r)
    );

    // ---- memory ----
    wire        ram_req, ram_wr, ram_ack;
    wire [22:0] ram_addr;
    wire [7:0]  ram_din, ram_dout;

    sms_memory memory (
        .clk(clk), .reset(reset), .running(run),
        .rom_mask(rom_mask), .rom_rd(rom_rd), .rom_addr(rom_addr),
        .rom_data(rom_data), .save_rd(save_rd), .save_we(save_we),
        .save_addr(save_addr), .save_din(save_din), .save_dout(save_dout),
        .cpu_wait_n(cpu_wait_n), .save_written(save_written),
        .save_written_sector(save_written_sector),
        .ld_valid(ld_valid), .ld_wr(ld_wr), .ld_addr(ld_addr),
        .ld_wdata(ld_wdata), .ld_ack(ld_ack), .ld_rdata(ld_rdata),
        .ram_ready(ram_ready), .req(ram_req), .wr(ram_wr), .addr(ram_addr),
        .din(ram_din), .ack(ram_ack), .dout(ram_dout)
    );

    // the fork's controller for the SDRAM in the FPGA package; its other two
    // ports are unused
    sms_nano_sdram #(.FREQ(64_800_000), .INIT_CYCLES(SDRAM_INIT)) sdram (
        .clk(clk), .resetn(!reset),
        .req(ram_req), .wr(ram_wr), .addr(ram_addr), .din(ram_din),
        .ack(ram_ack), .dout(ram_dout), .ready(ram_ready),
        .rv_valid(1'b0), .rv_addr(23'd0), .rv_wdata(32'd0), .rv_wstrb(4'd0),
        .rv_ready(), .rv_rdata(),
        .bg_enable(1'b0), .bg_req(1'b0), .bg_addr(20'd0), .bg_ack(),
        .bg_valid(), .bg_data(), .bg_word(),
        .sdram_dq(sdram_dq), .sdram_a(sdram_a), .sdram_ba(sdram_ba),
        .sdram_dqm(sdram_dqm), .sdram_cs_n(sdram_cs_n),
        .sdram_ras_n(sdram_ras_n), .sdram_cas_n(sdram_cas_n),
        .sdram_we_n(sdram_we_n), .sdram_cke(sdram_cke)
    );

    // ---- picture ----
    sms_video video (
        .clk(clk), .run(run), .gg(run_gg), .ce_pix(ce_pix), .x(x), .y(y),
        .height(height), .gg_top(gg_top), .color(color), .zoom(cfg_zoom),
        .loading(loading), .load_error(load_error),
        .frame_sms(frame_sms), .frame_gg(frame_gg),
        .osd_strobe(osd_strobe), .osd_start(mcu_start), .osd_data(mcu_data),
        .osd_opened(osd_opened),
        .clk_pixel(clk_pixel), .pixel_reset(pixel_reset), .cx(cx), .cy(cy),
        .rgb(rgb)
    );

    // ---- sound ----
    // volume: 0 mute, 1 quarter, 2 half, 3 full
    function automatic [15:0] scale(input [15:0] s, input [1:0] v);
        case (v)
            2'd0: scale = 16'd0;
            2'd1: scale = {{2{s[15]}}, s[15:2]};
            2'd2: scale = {s[15], s[15:1]};
            default: scale = s;
        endcase
    endfunction
    reg [31:0] sample;
    always @(posedge clk)
        sample <= run ? {scale(core_r, cfg_volume), scale(core_l, cfg_volume)}
                      : 32'd0;

    cdc_mailbox #(.WIDTH(32)) audio_cdc (
        .src_clk(clk), .src_resetn(!reset), .src_data(sample),
        .dst_clk(clk_pixel), .dst_resetn(!pixel_reset),
        .dst_data({audio_right, audio_left})
    );

    // ---- lights: heartbeat, configuration read, cartridge in, card busy,
    // bad file, the Pico's own ----
    reg [25:0] beat = 26'd0;
    always @(posedge clk) beat <= beat + 26'd1;
    assign leds = {mcu_leds[0], load_error, loading || flushing, cart_present,
                   config_read, beat[25]};
endmodule
