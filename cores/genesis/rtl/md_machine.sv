// Everything of the Mega Drive core except the board's clocks, pins and HDMI
// encoder. SPDX-License-Identifier: GPL-3.0-or-later
//
// Derived from Gen Thang's md20k_core.sv (GPL-3.0). The menu processor, its
// flash, UART and card interface, the DB9 pads and the save states are gone;
// the companion (SPI) gives input, settings, the on screen menu and the SD card,
// and md_media moves cartridge and save file between card and SDRAM.
//
//   clk_sys  54 MHz   console, SDRAM controller
//   clk_z80  27 MHz   clk_sys / 2 from the same PLL: Z80 and companion side
//   clk_pixel         screen
//
// Paths from clk_z80 to clk_sys are relaxed in md.sdc: everything crossing that
// way goes straight into a register of clk_sys.
module md_machine #(
    parameter FREQ        = 54_000_000,
    parameter CONFIG_FILE = "config.hex",
    parameter SD_SIMULATE = 0,
    parameter SETTLE      = 1 << 19,
    parameter IDLE_FLUSH  = 27_000_000,
    parameter MAX_AGE     = 216_000_000,
    parameter DRAIN       = 1 << 24,
    parameter WRAM_WORDS  = 16384,
    parameter SRAM_WORDS  = 16384
) (
    input  wire        clk_sys,
    input  wire        clk_z80,
    input  wire        clk_pixel,
    input  wire        locked,           // clocks are good

    input  wire        spi_csn,
    input  wire        spi_sck,
    input  wire        spi_mosi,
    output wire        spi_miso,
    output wire        spi_irqn,

    output wire        sd_clk,
    inout  wire        sd_cmd,
    inout  wire [3:0]  sd_dat,

    // SDRAM (data bus split; tristate in the top level)
    output wire [3:0]  sdram_cmd,
    output wire [10:0] sdram_a,
    output wire [1:0]  sdram_ba,
    output wire [3:0]  sdram_dqm,
    output wire [31:0] sdram_dq_out,
    output wire        sdram_dq_oe,
    input  wire [31:0] sdram_dq_in,

    // video, in clk_pixel
    input  wire [10:0] cx,
    input  wire [9:0]  cy,
    output wire [23:0] rgb,

    // audio, in clk_sys
    output reg  [15:0] audio_left,
    output reg  [15:0] audio_right,

    output wire [5:0]  leds             // lit = 1
);
    // ---- resets ---------------------------------------------------------------
    reg        reset = 1'b1;
    reg [15:0] reset_cnt = 16'hFFFF;
    always @(posedge clk_sys) begin
        if (!locked) begin
            reset_cnt <= 16'hFFFF;
            reset <= 1'b1;
        end else if (reset_cnt != 0)
            reset_cnt <= reset_cnt - 16'd1;
        else
            reset <= 1'b0;
    end
    reg [1:0] reset_z = 2'b11;
    always @(posedge clk_z80) reset_z <= {reset_z[0], reset};
    wire rst_z = reset_z[1];

    // ---- companion (clk_z80) ----------------------------------------------------
    wire [7:0]  sd_rstart, sd_wstart, sd_image_mounted, sd_outbyte, sd_inbyte;
    wire [31:0] sd_rsector;
    wire [8:0]  sd_outaddr;
    wire [63:0] sd_image_size;
    wire        sd_rbusy, sd_rdone, sd_pending, sd_outen;
    wire        osd_strobe, mcu_start, osd_open;
    wire [7:0]  mcu_data;
    wire [11:0] pad1_z, pad2_z, pad3_z, pad4_z;
    wire        cfg_reset, cfg_button, cfg_blend, cfg_six;
    wire        cfg_autosave, cfg_save_now, cfg_fm, cfg_psg, cfg_objhigh;
    wire [1:0]  cfg_screen, cfg_scanlines, cfg_volume, cfg_region, mcu_leds;
    wire [1:0]  cfg_players;
    wire        config_read;

    reg         osd_open_r, save_now_r;
    reg         flush_now;
    always @(posedge clk_z80) begin
        osd_open_r <= osd_open;
        save_now_r <= cfg_save_now;
        flush_now <= (cfg_save_now && !save_now_r) ||
                     (cfg_autosave && osd_open && !osd_open_r);
    end

    md_companion #(.CONFIG_FILE(CONFIG_FILE), .SD_SIMULATE(SD_SIMULATE)) companion (
        .clk(clk_z80), .reset(rst_z),
        .spi_csn(spi_csn), .spi_sck(spi_sck), .spi_mosi(spi_mosi),
        .spi_miso(spi_miso), .spi_irqn(spi_irqn),
        .sd_clk(sd_clk), .sd_cmd(sd_cmd), .sd_dat(sd_dat),
        .sd_rstart(sd_rstart), .sd_wstart(sd_wstart), .sd_rsector(sd_rsector),
        .sd_rbusy(sd_rbusy), .sd_rdone(sd_rdone), .sd_pending(sd_pending),
        .sd_outen(sd_outen), .sd_outaddr(sd_outaddr), .sd_outbyte(sd_outbyte),
        .sd_inbyte(sd_inbyte), .sd_image_mounted(sd_image_mounted),
        .sd_image_size(sd_image_size),
        .osd_strobe(osd_strobe), .mcu_start(mcu_start), .mcu_data(mcu_data),
        .release_pads(osd_open), .pad1(pad1_z), .pad2(pad2_z),
        .pad3(pad3_z), .pad4(pad4_z),
        .cfg_reset(cfg_reset), .cfg_button(cfg_button), .cfg_screen(cfg_screen),
        .cfg_scanlines(cfg_scanlines), .cfg_blend(cfg_blend),
        .cfg_volume(cfg_volume), .cfg_players(cfg_players), .cfg_six(cfg_six),
        .cfg_region(cfg_region), .cfg_autosave(cfg_autosave),
        .cfg_save_now(cfg_save_now), .cfg_fm(cfg_fm), .cfg_psg(cfg_psg), .cfg_objhigh(cfg_objhigh),
        .config_read(config_read), .leds(mcu_leds)
    );

    // ---- cartridge and save file (clk_z80) --------------------------------------
    wire        sdram_ready, vram_clear_done;
    reg  [1:0]  ready_z;
    always @(posedge clk_z80) ready_z <= {ready_z[0], sdram_ready};

    wire        m_valid, m_wr;
    wire [22:2] m_addr;
    wire [31:0] m_wdata;
    reg         m_ready;
    wire [31:0] rv_dout;             // held until the next read of this port

    wire        run_ok, cart_present, loading, load_error, save_attached;
    wire        save_dirty, flushing, sram_reg;
    wire [20:0] rom_words;
    wire [7:0]  quirks;
    wire [1:0]  hdr_region;

    reg  [1:0]  sw_cnt;              // clk_sys: a write to save RAM
    reg  [2:0]  sw_region;

    md_media #(.SETTLE(SETTLE), .IDLE_FLUSH(IDLE_FLUSH), .MAX_AGE(MAX_AGE),
               .DRAIN(DRAIN), .WRAM_WORDS(WRAM_WORDS), .SRAM_WORDS(SRAM_WORDS)) media (
        .clk(clk_z80), .reset(rst_z), .ram_ready(ready_z[1]),
        .image_mounted(sd_image_mounted), .image_size(sd_image_size),
        .rstart(sd_rstart), .wstart(sd_wstart), .rsector(sd_rsector),
        .rbusy(sd_rbusy), .rdone(sd_rdone), .pending(sd_pending),
        .outen(sd_outen), .outaddr(sd_outaddr), .outbyte(sd_outbyte),
        .inbyte(sd_inbyte),
        .m_valid(m_valid), .m_wr(m_wr), .m_addr(m_addr), .m_wdata(m_wdata),
        .m_ready(m_ready), .m_rdata(rv_dout),
        .save_written(sw_cnt != 2'd0), .save_written_region(sw_region),
        .autosave(cfg_autosave), .flush_now(flush_now),
        .run_ok(run_ok), .cart_present(cart_present), .loading(loading),
        .load_error(load_error), .save_attached(save_attached),
        .save_dirty(save_dirty), .flushing(flushing),
        .rom_words(rom_words), .sram_reg(sram_reg), .quirks(quirks),
        .hdr_region(hdr_region)
    );

    // ---- memory bridge, clk_z80 to clk_sys --------------------------------------
    // The request is registered one clk_z80 cycle before the toggle, which then
    // goes through a two flop synchroniser.
    wire       rv_ack;
    reg  [1:0] rvb_st = 2'd0;
    reg        rv_req_z = 1'b0;
    reg  [22:2] rvb_addr;
    reg  [31:0] rvb_din;
    reg         rvb_we;
    always @(posedge clk_z80) begin
        m_ready <= 1'b0;
        case (rvb_st)
            2'd0: if (m_valid && !m_ready) begin
                rvb_addr <= m_addr;
                rvb_din <= m_wdata;
                rvb_we <= m_wr;
                rvb_st <= 2'd1;
            end
            2'd1: begin
                rv_req_z <= ~rv_req_z;
                rvb_st <= 2'd2;
            end
            2'd2: if (rv_ack == rv_req_z) begin
                m_ready <= 1'b1;
                rvb_st <= 2'd0;
            end
            default: rvb_st <= 2'd0;
        endcase
        if (rst_z) rvb_st <= 2'd0;
    end

    reg [1:0] rv_req_s = 2'b00;
    always @(posedge clk_sys) rv_req_s <= {rv_req_s[0], rv_req_z};

    // ---- into clk_sys -----------------------------------------------------------
    reg        run1, run2, soft1, soft2;
    reg        load1, load2, err1, err2;
    reg [11:0] joy1_s, joy1, joy2_s, joy2;
    reg [11:0] joy3_s, joy3, joy4_s, joy4;
    reg        jc_pads;
    reg [20:0] words_s;
    reg [7:0]  quirk_s;
    reg        sram_s, six_s, export_s, ntsc_pal_s, fm_s, psg_s, objh_s;
    reg [1:0]  vol_s;
    wire [1:0] region = cfg_region == 2'd0 ? hdr_region : cfg_region - 2'd1;
    reg        md_on = 1'b0;
    always @(posedge clk_sys) begin
        run1 <= run_ok && !cfg_reset;      run2 <= run1;
        soft1 <= cfg_button;               soft2 <= soft1;
        load1 <= loading;                  load2 <= load1;
        err1 <= load_error;                err2 <= err1;
        joy1_s <= pad1_z;                  joy1 <= joy1_s;
        joy2_s <= pad2_z;                  joy2 <= joy2_s;
        joy3_s <= pad3_z;                  joy3 <= joy3_s;
        joy4_s <= pad4_z;                  joy4 <= joy4_s;
        jc_pads <= cfg_players == 2'd2;
        words_s <= rom_words;
        quirk_s <= quirks;
        sram_s <= sram_reg;
        six_s <= cfg_six;
        fm_s <= cfg_fm;  psg_s <= cfg_psg;  objh_s <= cfg_objhigh;
        export_s <= region != 2'd2;
        ntsc_pal_s <= region == 2'd1;
        vol_s <= cfg_volume;
        md_on <= run2 && vram_clear_done && !reset;
    end

    // ---- the console ------------------------------------------------------------
    wire        pause_core;
    wire [3:0]  red, green, blue;
    wire        hsync, hblank, vblank, ce_pix, interlace, transp;
    wire [1:0]  resolution;
    wire [15:0] core_left, core_right;

    wire [24:1] mem_addr;
    wire [15:0] mem_data, mem_wdata;
    wire [1:0]  mem_be;
    wire        mem_req, mem_ack, mem_we;
    wire        vram_req, vram_ack, vram_we, vram_u_n, vram_l_n;
    wire [15:1] vram_a;
    wire [15:0] vram_d, vram_q;
    wire        vram32_req, vram32_ack;
    wire [15:1] vram32_a;
    wire [31:0] vram32_q;

    // a pad with only three buttons (J3BUT) is what most cartridges expect
    system #(.P2_SIX_BUTTON(1), .P2_CONNECTED(1), .AUTO_PAD_TYPE(0)) megadrive (
        .MCLK(clk_sys), .CLK_Z80(clk_z80), .RESET_N(md_on), .SOFT_RESET(soft2),
        .LPF_MODE(2'b11), .ENABLE_FM(fm_s), .ENABLE_PSG(psg_s),
        .DAC_LDATA(core_left), .DAC_RDATA(core_right),
        .LOADING(load2), .PAL(1'b0), .EXPORT(export_s), .IO_PAL(ntsc_pal_s),
        .FAST_FIFO(quirk_s[6]), .SRAM_QUIRK(quirk_s[2]), .SRAM00_QUIRK(quirk_s[3]),
        .EEPROM_QUIRK(quirk_s[4]), .NORAM_QUIRK(quirk_s[1]), .PIER_QUIRK(1'b0), .SVP_QUIRK(1'b0),
        .FMBUSY_QUIRK(quirk_s[0]), .SCHAN_QUIRK(quirk_s[5]), .SRAM_REG(sram_s), .TURBO(2'b00),
        .I2C_CART(quirk_s[7]), .JCART_PADS(jc_pads),
        .GG_RESET(1'b0), .GG_EN(1'b0), .GG_CODE(129'd0), .GG_AVAILABLE(),
        .BRAM_A(15'd0), .BRAM_DI(16'd0), .BRAM_DO(), .BRAM_WE(1'b0), .BRAM_CHANGE(),
        .RED(red), .GREEN(green), .BLUE(blue), .VS(), .HS(hsync), .HBL(hblank), .VBL(vblank),
        .CE_PIX(ce_pix), .BORDER(1'b0), .CRAM_DOTS(1'b0), .INTERLACE(interlace), .FIELD(),
        .RESOLUTION(resolution),
        .J3BUT(!six_s), .PAD_SIX_BUTTON(2'b11), .PAD_PRESENT(2'b11),
        .JOY_1(joy1), .JOY_2(joy2), .JOY_3(joy3), .JOY_4(joy4), .JOY_5(12'd0), .MULTITAP(3'd0),
        .MOUSE(25'd0), .MOUSE_OPT(3'd0), .GUN_OPT(1'b0), .GUN_TYPE(1'b0), .GUN_SENSOR(1'b0),
        .GUN_A(1'b0), .GUN_B(1'b0), .GUN_C(1'b0), .GUN_START(1'b0),
        .SERJOYSTICK_IN(8'd0), .SERJOYSTICK_OUT(), .SER_OPT(2'd0),
        .ROMSZ({2'b00, words_s, 1'b0}),
        .MEM_ADDR(mem_addr), .MEM_DATA(mem_data), .MEM_WDATA(mem_wdata), .MEM_WE(mem_we),
        .MEM_BE(mem_be), .MEM_REQ(mem_req), .MEM_ACK(mem_ack),
        .VRAM_REQ(vram_req), .VRAM_ACK(vram_ack), .VRAM_WE(vram_we), .VRAM_U_N(vram_u_n),
        .VRAM_L_N(vram_l_n), .VRAM_A(vram_a), .VRAM_D(vram_d), .VRAM_Q(vram_q),
        .VRAM32_REQ(vram32_req), .VRAM32_ACK(vram32_ack), .VRAM32_A(vram32_a), .VRAM32_Q(vram32_q),
        .EN_HIFI_PCM(1'b0), .LADDER(1'b1), .OBJ_LIMIT_HIGH(objh_s), .TRANSP_DETECT(transp),
        .PAUSE_EN(pause_core & ~soft2), .BGA_EN(1'b1), .BGB_EN(1'b1), .SPR_EN(1'b1),
        .DBG_M68K_A(), .DBG_VBUS_A()
    );

    // writes to the save RAM window, held two clocks so that clk_z80 sees them
    reg mem_req_r;
    always @(posedge clk_sys) begin
        mem_req_r <= mem_req;
        if (sw_cnt != 2'd0) sw_cnt <= sw_cnt - 2'd1;
        if (mem_req != mem_req_r && mem_we && mem_addr[24:17] == 8'b0_1000_001 &&
            !mem_addr[16] && md_on) begin
            sw_cnt <= 2'd2;
            sw_region <= mem_addr[15:13];
        end
        if (reset) sw_cnt <= 2'd0;
    end

    // volume. The game runs on while the menu is open: stopping it stops the
    // video chip too, and the screen holds only 32 lines of picture.
    function [15:0] volume(input [15:0] s, input [1:0] v);
        case (v)
            2'd0: volume = s;
            2'd1: volume = {s[15], s[15:1]};
            2'd2: volume = {{2{s[15]}}, s[15:2]};
            default: volume = 16'd0;
        endcase
    endfunction
    wire silent = !md_on;
    always @(posedge clk_sys) begin
        audio_left <= silent ? 16'd0 : volume(core_left, vol_s);
        audio_right <= silent ? 16'd0 : volume(core_right, vol_s);
    end

    // ---- SDRAM ------------------------------------------------------------------
    sdram_md20k #(.FREQ(FREQ), .PIPELINE_READS(1)) sdram (
        .clk(clk_sys), .resetn(~reset), .ready(sdram_ready), .rd_lat(3'd3),
        .cmd(sdram_cmd), .sa(sdram_a), .ba(sdram_ba), .dqm(sdram_dqm),
        .dq_out(sdram_dq_out), .dq_oe(sdram_dq_oe), .dq_in(sdram_dq_in),

        .mem_req(mem_req), .mem_ack(mem_ack), .mem_we(mem_we), .mem_addr(mem_addr),
        .mem_din(mem_wdata), .mem_be(mem_be), .mem_dout(mem_data),

        .v16_req(vram_req), .v16_ack(vram_ack), .v16_we(vram_we), .v16_addr(vram_a),
        .v16_din(vram_d), .v16_be(~{vram_u_n, vram_l_n}), .v16_dout(vram_q),

        .v32_req(vram32_req), .v32_ack(vram32_ack), .v32_addr(vram32_a[15:2]), .v32_dout(vram32_q),

        .rv_req(rv_req_s[1]), .rv_ack(rv_ack), .rv_we(rvb_we), .rv_addr(rvb_addr), .rv_din(rvb_din),
        .rv_be(4'b1111), .rv_dout(rv_dout),

        .vram_clear(sdram_ready), .vram_clear_done(vram_clear_done)
    );

    // ---- picture ----------------------------------------------------------------
    // position within the console's picture; there are 15 dummy pixels after
    // VBLANK before the first HBLANK (as upstream). Unlike upstream, vertical
    // blanking is taken line by line: the video chip raises it before the last
    // line's final pixels are out, which would then be lost.
    reg ce_pix_r, hblank_r, hsync_seen, vb_line;
    reg [8:0] x;
    reg [7:0] y;
    always @(posedge clk_sys) begin
        ce_pix_r <= ce_pix;
        hblank_r <= hblank;
        if (hblank)
            vb_line <= vblank;
        if (vb_line) begin
            y <= 0;
            hsync_seen <= 0;
        end
        if (hsync)
            hsync_seen <= 1;
        if (hsync_seen) begin
            if (ce_pix & ~ce_pix_r & ~hblank & ~vb_line)
                x <= x + 1'd1;
            if (hblank) begin
                x <= 0;
                if (!hblank_r)
                    y <= y + 1'd1;
            end
        end
    end

    md_video video (
        .clk(clk_sys), .resetn(md_on), .clk_pixel(clk_pixel),
        .ce_pix(ce_pix & hsync_seen), .r(red), .g(green), .b(blue), .interlace(interlace),
        .x(x), .y(y), .resolution(resolution), .pause_core(pause_core),
        .screen(cfg_screen), .scanlines(cfg_scanlines), .blend(cfg_blend),
        .show_game(md_on && !soft2), .status(err2 ? 2'd2 : load2 ? 2'd1 : 2'd0),
        .clk_osd(clk_z80), .reset_osd(rst_z), .osd_strobe(osd_strobe),
        .osd_start(mcu_start), .osd_data(mcu_data), .osd_enabled(osd_open),
        .cx(cx), .cy(cy), .rgb(rgb)
    );

    assign leds = {mcu_leds[0], load_error, sd_rbusy || flushing, cart_present,
                   config_read, md_on};
endmodule
