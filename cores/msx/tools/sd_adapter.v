    // ---- the disk: the image the Companion has mounted in slot 0 (was: sd_reader on the card)
    // sd_card answers the same request interface (start, sector, busy/done, a 512 byte buffer at
    // outaddr). Card data the Nextor driver reads are made up from the image size, as an
    // SD card of standard capacity (CSD version 1 style: (c_size+1) * 2^(mult+2) * 2^bl_len bytes,
    // here 2048 bytes per count). Not verified against the driver on the board.
    wire        sd_rbusy_w;
    // sd_card announces a mount (or an eject: size 0) by a strobe of ONE clock with the size
    // beside it, so both are kept here. Not cleared with the machine: the image usually arrives
    // while the machine is held in reset. Less than 2 KB counts as no disk.
    reg         sd_mounted_w = 1'b0;
    reg  [23:0] sd_blocks_w = 24'd0;                                // 512 byte blocks
    reg  [21:0] sd_bytes_w = 22'd0;                                 // for the cartridge loader
    reg         sd_too_big_w = 1'b0;                                // longer than 2 MB
    always @(posedge clk_27m) begin
        if (comp_reset) sd_mounted_w <= 1'b0;
        else if (sd_image_mounted_w[0]) begin
            sd_mounted_w <= sd_image_size_w[40:11] != 30'd0;
            sd_blocks_w <= sd_image_size_w[32:9];
            sd_bytes_w <= sd_image_size_w[21:0];
            sd_too_big_w <= sd_image_size_w[40:22] != 19'd0 || (sd_image_size_w[21] && sd_image_size_w[20:0] != 21'd0);
        end
    end
    assign sd_card_stat_w       = sd_mounted_w ? 4'd6 : 4'd0;
    assign sd_card_type_w       = sd_mounted_w ? 2'd2 : 2'd0;
    assign sd_c_size_w          = sd_blocks_w[23:2] - 22'd1;
    assign sd_c_size_mult_w     = 3'd0;
    assign sd_read_bl_len_w     = 4'd9;
    assign sd_mid_w             = 8'h4d;
    assign sd_oid_w             = 16'h5358;
    assign sd_pnm_w             = 40'h4d53584449;                   // "MSXDI"
    assign sd_psn_w             = 32'h00000001;
    assign sd_crc_error_w       = 1'b0;
    assign sd_timeout_error_w   = 1'b0;
    // busy from the moment the start is written, until the sector is done
    assign sd_busy_w            = sd_rbusy_w | sd_pending_w | ff_sd_rstart | ff_sd_wstart;
