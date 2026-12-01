// Everything of the Vectrex core but the clocks, HDMI encoder and pins, as
// simulated: the Companion's side, the cartridge loader, the system ROM
// reader (from the board's flash), the machine, the SDRAM picture and
// cartridge memory, the video side and the sound's way out. Structure after
// arcade/rtl/arcade_machine.sv.
// SPDX-License-Identifier: GPL-3.0-only
module vec_machine #(
    parameter CONFIG_FILE = "config.hex",
    parameter SD_SIMULATE = 0,
    parameter integer LOADER_SETTLE_BITS = 16,
    parameter integer SDRAM_INIT_CYCLES = 10000,
    parameter integer SWEEP_CYCLES = 810000,
    parameter [23:0] FLASH_ADDR = 24'h680000
) (
    input  wire        clk,            // 24.3 MHz: machine and Companion
    input  wire        reset,          // power on only
    input  wire        clk_mem,        // 48.6 MHz: SDRAM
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

    // the board's configuration flash (read only)
    output wire        flash_cs_n,
    output wire        flash_sck,
    output wire        flash_mosi,
    inout  wire        flash_miso,
    output wire        flash_hold_n,
    output wire        flash_wp_n,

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
    // ---- the Companion ----
    wire        sd_rstart, sd_rbusy, sd_rdone, sd_outen;
    wire [31:0] sd_rsector;
    wire [8:0]  sd_outaddr;
    wire [7:0]  sd_outbyte, mounted;
    wire [63:0] image_size;
    wire        osd_strobe, mcu_start;
    wire [7:0]  mcu_data, pad_ctl;
    wire [3:0]  pad_extra;
    wire signed [7:0] pot_x, pot_y;
    wire        cfg_reset, cfg_lcd, cfg_thick, cfg_green, config_read;
    wire [1:0]  cfg_orient, cfg_gain, cfg_persist, cfg_volume, pico_leds;

    companion_vectrex #(.CONFIG_FILE(CONFIG_FILE), .SD_SIMULATE(SD_SIMULATE)) companion (
        .clk(clk), .reset(reset),
        .spi_csn(spi_csn), .spi_sck(spi_sck), .spi_mosi(spi_mosi),
        .spi_miso(spi_miso), .spi_irqn(spi_irqn),
        .sd_clk(sd_clk), .sd_cmd(sd_cmd), .sd_dat(sd_dat),
        .sd_rstart(sd_rstart), .sd_rsector(sd_rsector), .sd_rbusy(sd_rbusy),
        .sd_rdone(sd_rdone), .sd_outen(sd_outen), .sd_outaddr(sd_outaddr),
        .sd_outbyte(sd_outbyte), .sd_image_mounted(mounted),
        .sd_image_size(image_size),
        .osd_strobe(osd_strobe), .mcu_start(mcu_start), .mcu_data(mcu_data),
        .ctl(pad_ctl), .ctl_pad(pad_extra), .pot_x(pot_x), .pot_y(pot_y),
        .cfg_reset(cfg_reset), .cfg_lcd(cfg_lcd), .cfg_orient(cfg_orient),
        .cfg_gain(cfg_gain), .cfg_thick(cfg_thick), .cfg_persist(cfg_persist),
        .cfg_green(cfg_green), .cfg_volume(cfg_volume),
        .config_read(config_read), .leds(pico_leds)
    );

    // ---- the cartridge file (slot 0) ----
    wire        loading, loaded, load_start, rejected, byte_valid;
    // no byte is taken while the last word is on its way to the memory
    wire        cw_done;
    reg  [2:0]  cw_done_s = 3'd0;
    reg         cw_toggle = 1'b0;
    always @(posedge clk) cw_done_s <= {cw_done_s[1:0], cw_done};
    wire        byte_ready = cw_done_s[2] == cw_toggle;
    wire [31:0] file_size;
    wire [7:0]  byte_data;

    companion_rom_loader #(.MAX_BYTES(32'd262144), .SETTLE_BITS(LOADER_SETTLE_BITS)) loader (
        .clk(clk), .reset(reset),
        .mounted(mounted[0]), .image_size(image_size),
        .sd_rstart(sd_rstart), .sd_rsector(sd_rsector), .sd_rbusy(sd_rbusy),
        .sd_rdone(sd_rdone), .sd_outen(sd_outen), .sd_outaddr(sd_outaddr),
        .sd_outbyte(sd_outbyte), .sd_active(),
        .loading(loading), .loaded(loaded), .start(load_start), .size(file_size),
        .rejected(rejected), .data(byte_data), .valid(byte_valid), .ready(byte_ready)
    );

    // bytes into 32 bit words, a word to the SDRAM when its fourth byte is in
    // (and at the end for a last, partial one)
    reg [18:0] pos = 19'd0;       // 0 to 262144, the largest file
    reg [31:0] word = 32'd0;
    reg [15:0] cw_addr = 16'd0;
    reg [31:0] cw_data = 32'd0;
    reg        loading_d = 1'b0;
    reg        cart_present = 1'b0, cart_four48 = 1'b0;
    reg [15:0] cart_mask = 16'd0;
    wire [31:0] sz = file_size;
    wire [15:0] smear0 = sz[15:0] - 16'd1;
    wire [15:0] smear1 = smear0 | (smear0 >> 1);
    wire [15:0] smear2 = smear1 | (smear1 >> 2);
    wire [15:0] smear3 = smear2 | (smear2 >> 4);
    wire [15:0] smear4 = smear3 | (smear3 >> 8);
    wire bad_cart = rejected || (loaded && !loading && file_size == 32'd0);
    always @(posedge clk) begin
        loading_d <= loading;
        if (load_start) begin
            pos <= 19'd0;
            word <= 32'd0;
            cart_present <= 1'b0;
            cart_four48 <= file_size > 32'h30000;
            cart_mask <= file_size > 32'h8000 ? 16'hffff : smear4;
        end else if (byte_valid && byte_ready && loading && !pos[18]) begin
            pos <= pos + 19'd1;
            word[8 * pos[1:0] +: 8] <= byte_data;
            if (pos[1:0] == 2'd3) begin
                cw_toggle <= !cw_toggle;
                cw_addr <= pos[17:2];
                cw_data <= {byte_data, word[23:0]};
                word <= 32'd0;
            end
        end else if (loading_d && !loading) begin
            // last, partial word
            if (pos[1:0] != 2'd0) begin
                cw_toggle <= !cw_toggle;
                cw_addr <= pos[17:2];
                cw_data <= word;
            end
            cart_present <= !bad_cart && file_size != 32'd0;
        end
        if (reset) begin pos <= 19'd0; cart_present <= 1'b0; cw_toggle <= 1'b0; end
    end

    // ---- the system ROM, from the flash ----
    reg  flash_start = 1'b0, flash_started = 1'b0;
    wire flash_busy, flash_done, flash_ok, bios_stb, bios_we_n;
    wire [18:0] bios_a;
    wire [7:0]  bios_d;
    always @(posedge clk) begin
        flash_start <= 1'b0;
        if (!reset && !flash_started) begin flash_start <= 1'b1; flash_started <= 1'b1; end
        if (reset) flash_started <= 1'b0;
    end
    vec_flash_loader #(.FLASH_ADDR(FLASH_ADDR), .LENGTH(19'h2000), .CHECK_AT(19'h1ffe)) flash (
        .clk(clk), .reset(reset), .start(flash_start),
        .busy(flash_busy), .done(flash_done), .ok(flash_ok),
        .cs_n(flash_cs_n), .sck(flash_sck), .mosi(flash_mosi), .miso(flash_miso),
        .hold_n(flash_hold_n), .wp_n(flash_wp_n),
        .mem_addr(bios_a), .mem_data(bios_d), .mem_stb(bios_stb), .mem_we_n(bios_we_n)
    );

    // ---- the machine is held until the ROM is in, the memory ready and no
    // cartridge is being loaded ----
    reg [2:0] mem_ready_s = 3'd0;
    wire mem_ready, mem_overflow;
    always @(posedge clk) mem_ready_s <= {mem_ready_s[1:0], mem_ready};
    reg machine_reset = 1'b1;
    always @(posedge clk)
        machine_reset <= reset || cfg_reset || !(flash_done && flash_ok) || loading ||
                         !mem_ready_s[2] || bad_cart;
    wire [1:0] status = !flash_done ? 2'd0 :
                        !flash_ok || bad_cart ? 2'd2 :
                        loading ? 2'd1 : 2'd3;

    // ---- the cartridge word the CPU wants, through a one word cache ----
    wire [17:0] cart_addr;
    wire        cart_req;
    wire [7:0]  cart_data;
    wire        cart_ack;
    reg         cr_toggle = 1'b0, pending = 1'b0, cache_valid = 1'b0;
    reg [15:0]  cr_addr = 16'd0, cache_tag = 16'd0;
    reg [31:0]  cache_data = 32'd0;
    wire        ca_toggle;
    wire [31:0] cr_data;
    reg [2:0]   s_ca = 3'd0;
    always @(posedge clk) s_ca <= {s_ca[1:0], ca_toggle};
    wire        ca_ev = s_ca[2] ^ s_ca[1];
    wire [15:0] want = cart_addr[17:2];
    assign cart_ack = cache_valid && cache_tag == want;
    assign cart_data = cache_data[8 * cart_addr[1:0] +: 8];
    always @(posedge clk) begin
        if (ca_ev && pending) begin
            cache_tag <= cr_addr; cache_data <= cr_data; cache_valid <= 1'b1; pending <= 1'b0;
        end else if (cart_req && !cart_ack && !pending) begin
            cr_addr <= want; cr_toggle <= !cr_toggle; pending <= 1'b1;
        end
        if (machine_reset || loading) begin cache_valid <= 1'b0; end
        if (reset) begin pending <= 1'b0; cr_toggle <= 1'b0; end
    end

    // ---- controls ----
    wire [3:0] buttons = pad_ctl[7:4];

    // ---- the machine ----
    wire        px_valid, px_thick;
    wire [9:0]  px_row, px_col;
    wire [7:0]  px_val;
    wire [15:0] audio_raw;
    vec_system core (
        .clk(clk), .reset(machine_reset),
        // switched on, or a cartridge changed: RAM as after power-on
        .ram_fill(loading || !flash_done),
        .bios_we(bios_stb), .bios_addr(bios_a[12:0]), .bios_data(bios_d),
        .cart_present(cart_present), .cart_four48(cart_four48), .cart_mask(cart_mask),
        .cart_addr(cart_addr), .cart_req(cart_req), .cart_data(cart_data), .cart_ack(cart_ack),
        .buttons(buttons), .pot_x(pot_x), .pot_y(pot_y),
        .lcd(cfg_lcd), .orient(cfg_orient), .gain(cfg_gain), .thick(cfg_thick),
        .px_valid(px_valid), .px_row(px_row), .px_col(px_col), .px_val(px_val),
        .px_thick(px_thick), .audio(audio_raw), .dbg_addr(), .dbg_e_fall()
    );

    // ---- the SDRAM and the screen ----
    wire        rd_toggle, rd_bank, lb_we;
    wire [9:0]  rd_line;
    wire [7:0]  rd_words;
    wire [8:0]  lb_addr;
    wire [31:0] lb_data;
    wire        turned = cfg_orient == 2'd2;
    wire [9:0]  sweep_rows = turned ? (cfg_lcd ? 10'd450 : 10'd540) : (cfg_lcd ? 10'd600 : 10'd720);
    vfb_mem #(.INIT_CYCLES(SDRAM_INIT_CYCLES), .SWEEP_CYCLES(SWEEP_CYCLES)) memory (
        .clk(clk_mem), .reset(mem_reset),
        .clk_wr(clk), .px_valid(px_valid), .px_row(px_row), .px_col(px_col),
        .px_val(px_val), .px_thick(px_thick),
        .cw_toggle(cw_toggle), .cw_addr(cw_addr), .cw_data(cw_data), .cw_done(cw_done),
        .cr_toggle(cr_toggle), .cr_addr(cr_addr), .ca_toggle(ca_toggle), .cr_data(cr_data),
        .persist({1'b0, cfg_persist} + 3'd1), .rows(sweep_rows),
        .rd_toggle(rd_toggle), .rd_line(rd_line), .rd_bank(rd_bank), .rd_words(rd_words),
        .lb_we(lb_we), .lb_addr(lb_addr), .lb_data(lb_data),
        .ready(mem_ready), .overflow(mem_overflow),
        .sdram_cke(sdram_cke), .sdram_cs_n(sdram_cs_n),
        .sdram_ras_n(sdram_ras_n), .sdram_cas_n(sdram_cas_n),
        .sdram_we_n(sdram_we_n), .sdram_a(sdram_a), .sdram_ba(sdram_ba),
        .sdram_dqm(sdram_dqm), .sdram_dq(sdram_dq)
    );

    vfb_video video (
        .clk_mem(clk_mem), .lb_we(lb_we), .lb_addr(lb_addr), .lb_data(lb_data),
        .clk(clk), .lcd(cfg_lcd), .turned(turned), .green(cfg_green), .status(status),
        .osd_strobe(osd_strobe), .osd_start(mcu_start), .osd_data(mcu_data),
        .clk_pixel(clk_pixel), .pixel_reset(pixel_reset), .cx(cx), .cy(cy),
        .rgb(rgb),
        .rd_toggle(rd_toggle), .rd_line(rd_line), .rd_bank(rd_bank), .rd_words(rd_words)
    );

    // ---- sound: 48 kHz, the constant part removed, volume ----
    reg [8:0]  tick = 9'd0;
    reg [25:0] level = 26'd0;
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
    assign leds = {pico_leds[0] || mem_overflow, bad_cart || (flash_done && !flash_ok),
                   loading, cart_present, config_read, beat[23]};
endmodule
