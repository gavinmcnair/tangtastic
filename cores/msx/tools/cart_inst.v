// ---- the cartridge loader: copies a cartridge file from the mounted image into the MegaRAM
cart_loader cart1 (
    .clk(clk_27m), .reset(comp_reset),
    .run(bus_reset_n && reset3_n),
    .changed(sd_image_mounted_w[0]), .inserted(file_inserted),
    .mounted(sd_mounted_w), .too_big(sd_too_big_w), .size(sd_bytes_w),
    .sel(cfg_cart),
    .sd_rd(ld_sd_rd), .sd_sector(ld_sector), .sd_busy(sd_rbusy_w | sd_pending_w),
    .sd_done(sd_done_w), .sd_strobe(sd_outen_w), .sd_addr(sd_outaddr_w), .sd_byte(sd_outbyte_w),
    .buf_addr(ld_baddr), .buf_q(sram_cd_w),
    .wr(ld_wr), .wr_addr(ld_addr), .wr_data(ld_data), .refresh(ld_rfsh),
    .busy(ld_busy), .cart(cart_present), .kind(cart_kind), .mask(cart_mask)
);

