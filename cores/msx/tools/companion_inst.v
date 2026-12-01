// ---- the Companion: SPI, input, system control, SD card, overlay
companion_msx #(.CONFIG_FILE("../gen/config.hex")) companion (
    .clk(clk_27m), .reset(comp_reset),
    .spi_csn(spi_csn), .spi_sck(spi_sck), .spi_mosi(spi_mosi),
    .spi_miso(spi_miso), .spi_irqn(spi_irqn),
    .sd_clk(sd_sclk), .sd_cmd(sd_cmd), .sd_dat(sd_dat),
    .sd_rstart({7'b0, ff_sd_rstart | ld_sd_rd}), .sd_wstart({7'b0, ff_sd_wstart}),
    .sd_rsector(ld_busy ? { 19'd0, ld_sector } : ff_sd_sector),
    .sd_rbusy(sd_rbusy_w), .sd_rdone(sd_done_w), .sd_pending(sd_pending_w),
    .sd_outen(sd_outen_w), .sd_outaddr(sd_outaddr_w), .sd_outbyte(sd_outbyte_w),
    .sd_inbyte(sd_inbyte_w),
    .sd_image_mounted(sd_image_mounted_w), .sd_image_size(sd_image_size_w),
    .osd_strobe(osd_strobe), .mcu_start(osd_start), .mcu_data(osd_data),
    .keyboard(keyboard), .joystick0(joystick0), .joystick1(joystick1),
    .cfg_reset(cfg_reset), .cfg_volume(cfg_volume), .cfg_scan(cfg_scan),
    .cfg_mapper(cfg_mapper), .cfg_mega(cfg_mega), .cfg_cart(cfg_cart),
    .config_read(comp_config_read), .leds(comp_leds)
);

// power-on reset of the Companion's own logic (not the machine's)
reg [7:0] comp_rst_cnt = 8'd0;
always @(posedge clk_27m) begin
    if (!clock_locked) begin comp_rst_cnt <= 8'd0; comp_reset <= 1'b1; end
    else if (comp_rst_cnt != 8'hff) comp_rst_cnt <= comp_rst_cnt + 8'd1;
    else comp_reset <= 1'b0;
end

// the machine is held in reset by R, and for a moment when a slot setting changes
// (the slot decoders are latched at reset), when the cartridge mapper is changed, and when
// a file is mounted (the cartridge loader runs after a reset)
reg [1:0] cfg_mapper_q, cfg_mega_q;
reg [2:0] cfg_cart_q;
wire      file_inserted = sd_image_mounted_w[0] && sd_image_size_w[40:0] != 41'd0;
reg [17:0] cfg_rst_cnt = 18'd0;
always @(posedge clk_27m) begin
    cfg_mapper_q <= cfg_mapper; cfg_mega_q <= cfg_mega; cfg_cart_q <= cfg_cart;
    if (comp_reset) begin
        cfg_machine_reset <= 1'b1;
        cfg_rst_cnt <= 18'd0;
    end else if (cfg_reset) begin
        cfg_machine_reset <= 1'b1;
        cfg_rst_cnt <= 18'h3ffff;
    end else if (cfg_mapper_q != cfg_mapper || cfg_mega_q != cfg_mega || cfg_cart_q != cfg_cart || file_inserted) begin
        cfg_machine_reset <= 1'b1;
        cfg_rst_cnt <= 18'h3ffff;
    end else if (cfg_rst_cnt != 18'd0) begin
        cfg_rst_cnt <= cfg_rst_cnt - 18'd1;       // about 10 ms
    end else begin
        cfg_machine_reset <= 1'b0;
    end
end

// volume, applied to the sum of PSG, SCC and OPLL
assign audio_vol = (cfg_volume == 2'd3) ? audio_sample :
                   (cfg_volume == 2'd2) ? ($signed(audio_sample) >>> 1) :
                   (cfg_volume == 2'd1) ? ($signed(audio_sample) >>> 2) : 16'd0;
