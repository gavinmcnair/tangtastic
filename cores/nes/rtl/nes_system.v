// Everything in the NES core except the clock generators and the HDMI output:
// the companion link, the cartridge and save handling, the console and its
// memory. top.v wraps this on the board; sim/tb_system.v runs it as it is.
//
// Derived from NESTang's nestang_top.sv (nand2mario, GPL-3.0): the console,
// loader and memory wiring and the gamepad shift registers are its; the menu
// processor and the controller ports are replaced by the MiSTle companion.
module nes_system #(
    parameter CONFIG_FILE = "config.hex",
    parameter SD_SIMULATE = 0,
    parameter [31:0] DEBOUNCE = 32'd2_160_000,
    parameter [31:0] STUCK = 32'd32_400_000,
    parameter [16:0] CLEAR_BYTES = 17'd65536,
    parameter SDRAM_DATA_WIDTH = 32,
    parameter SDRAM_ROW_WIDTH = 11
) (
    input  wire clk,            // 21.6 MHz: console and companion
    input  wire fclk,           // 64.8 MHz, three times clk: SDRAM
    input  wire resetn,         // power-on reset, clk domain

    // companion (Pico)
    input  wire spi_csn,
    input  wire spi_sck,
    input  wire spi_mosi,
    output wire spi_miso,
    output wire spi_irqn,

    // SD card
    output wire       sd_clk,
    inout  wire       sd_cmd,
    inout  wire [3:0] sd_dat,

    // SDRAM (the clock is driven by the PLL)
    inout  wire [SDRAM_DATA_WIDTH-1:0]   sdram_dq,
    output wire [SDRAM_ROW_WIDTH-1:0]    sdram_a,
    output wire [SDRAM_DATA_WIDTH/8-1:0] sdram_dqm,
    output wire [1:0]                    sdram_ba,
    output wire sdram_cs_n,
    output wire sdram_we_n,
    output wire sdram_ras_n,
    output wire sdram_cas_n,
    output wire sdram_cke,

    input  wire [1:0] buttons,  // [1] S1: overlay, [0] S2: companion reset

    // picture and sound
    output wire [5:0]  color,
    output wire [8:0]  cycle,
    output wire [8:0]  scanline,
    output reg  [15:0] audio,
    output reg  [2:0]  status,  // 0 no cart, 1 loading, 2 running, 3 error, 4 saving
    output wire [1:0]  screen,  // picture size setting (pixel clock domain: quasi static)

    // overlay, in the pixel clock domain
    input  wire        pclk,
    input  wire [7:0]  overlay_x,
    input  wire [7:0]  overlay_y,
    output wire        overlay,
    output wire [14:0] overlay_color,

    output wire [5:0]  leds     // 1 = lit
);
    // ---- companion -------------------------------------------------------
    wire [1:0]  sd_rstart, sd_wstart;
    wire [31:0] sd_rsector;
    wire        sd_rbusy, sd_rdone, sd_outen;
    wire [8:0]  sd_outaddr;
    wire [7:0]  sd_outbyte, sd_inbyte;
    wire [7:0]  image_mounted;
    wire [63:0] image_size;
    wire [7:0]  pad1, pad2;
    wire [1:0]  turbo1, turbo2;
    wire        set_reset, set_pal, set_turbo, set_autosave, set_save_now;
    wire [1:0]  set_volume;
    wire [1:0]  set_screen;
    assign screen = set_screen;
    wire        osd_open, config_read;

    companion_nes #(
        .CONFIG_FILE(CONFIG_FILE), .SD_SIMULATE(SD_SIMULATE)
    ) companion (
        .clk(clk), .reset(!resetn),
        .spi_csn(spi_csn), .spi_sck(spi_sck), .spi_mosi(spi_mosi),
        .spi_miso(spi_miso), .spi_irqn(spi_irqn),
        .sd_clk(sd_clk), .sd_cmd(sd_cmd), .sd_dat(sd_dat),
        .buttons(buttons),
        .sd_rstart(sd_rstart), .sd_wstart(sd_wstart), .sd_rsector(sd_rsector),
        .sd_rbusy(sd_rbusy), .sd_rdone(sd_rdone), .sd_outen(sd_outen),
        .sd_outaddr(sd_outaddr), .sd_outbyte(sd_outbyte), .sd_inbyte(sd_inbyte),
        .sd_image_mounted(image_mounted), .sd_image_size(image_size),
        .pad1(pad1), .pad2(pad2), .turbo1(turbo1), .turbo2(turbo2),
        .set_reset(set_reset), .set_pal(set_pal), .set_turbo(set_turbo),
        .set_autosave(set_autosave), .set_volume(set_volume),
        .set_save_now(set_save_now), .set_screen(set_screen),
        .osd_open(osd_open), .osd_clk(pclk), .osd_x(overlay_x), .osd_y(overlay_y),
        .osd_enable(overlay), .osd_color(overlay_color),
        .config_read(config_read)
    );

    // ---- cartridge and save RAM ------------------------------------------
    wire        ld_reset, loading, ld_strobe, ld_done, ld_error;
    wire [7:0]  ld_data;
    wire [63:0] ld_flags;
    wire        dma_req, dma_we, dma_ack;
    wire [21:0] dma_addr;
    wire [7:0]  dma_din, dma_dout;
    wire        cart_ready, busy_loading, busy_saving, load_error;
    wire        save_attached, save_dirty;
    wire [63:0] mapper_flags;
    wire        cart_ram_write;

    wire sdram_busy;
    reg  ram_ready_s, ram_ready;
    always @(posedge clk) begin
        ram_ready_s <= !sdram_busy;
        ram_ready <= ram_ready_s;
    end

    media #(
        .DEBOUNCE(DEBOUNCE), .STUCK(STUCK), .CLEAR_BYTES(CLEAR_BYTES)
    ) media (
        .clk(clk), .reset(!resetn), .ram_ready(ram_ready),
        .image_mounted(image_mounted[1:0]), .image_size(image_size[31:0]),
        .sd_rstart(sd_rstart), .sd_wstart(sd_wstart), .sd_rsector(sd_rsector),
        .sd_rbusy(sd_rbusy), .sd_rdone(sd_rdone), .sd_outen(sd_outen),
        .sd_outaddr(sd_outaddr), .sd_outbyte(sd_outbyte), .sd_inbyte(sd_inbyte),
        .ld_reset(ld_reset), .loading(loading), .ld_data(ld_data),
        .ld_strobe(ld_strobe), .ld_done(ld_done), .ld_error(ld_error),
        .ld_flags(ld_flags),
        .dma_req(dma_req), .dma_we(dma_we), .dma_addr(dma_addr),
        .dma_din(dma_din), .dma_ack(dma_ack), .dma_dout(dma_dout),
        .cart_ram_write(cart_ram_write), .cart_ready(cart_ready),
        .mapper_flags(mapper_flags),
        .osd_open(osd_open), .autosave(set_autosave), .save_now(set_save_now),
        .busy_loading(busy_loading), .busy_saving(busy_saving),
        .load_error(load_error), .save_attached(save_attached),
        .save_dirty(save_dirty)
    );

    wire [21:0] loader_addr;
    wire [7:0]  loader_write_data;
    wire        loader_write;

    GameLoader loader (
        .clk(clk), .reset(!resetn | ld_reset), .downloading(loading),
        .filetype(8'b0000_0010), .is_bios(1'b0), .invert_mirroring(1'b0),
        .indata(ld_data), .indata_clk(ld_strobe),
        .mem_addr(loader_addr), .mem_data(loader_write_data),
        .mem_write(loader_write), .bios_download(), .mapper_flags(ld_flags),
        .busy(), .done(ld_done), .error(ld_error), .rom_loaded()
    );

    // a loader write is held for two clocks, so that the memory takes it
    reg        loader_write_mem, loader_write_r;
    reg [7:0]  loader_write_data_mem;
    reg [21:0] loader_addr_mem;
    always @(posedge clk) begin
        loader_write_r <= loader_write;
        loader_write_mem <= loader_write || loader_write_r;
        if (loader_write) begin
            loader_addr_mem <= loader_addr;
            loader_write_data_mem <= loader_write_data;
        end
    end

    // ---- the console -----------------------------------------------------
    wire hold = !cart_ready || set_reset;
    reg  reset_nes;
    reg  clkref;
    reg [5:0] release_count;
    // The console stays in reset for 64 clocks after it may run. In the first
    // half no mapper is selected, which returns every mapper to its power-on
    // state; in the second the cartridge's own mapper number is back, which
    // the discrete mappers (0, 2, 3, 7 ...) need to set themselves up.
    //
    // As upstream, requests to the memory are aligned to clkref, restarted as
    // the console leaves reset.
    always @(posedge clk) begin
        clkref <= !clkref;
        if (!resetn) begin
            reset_nes <= 1'b1;
            release_count <= 6'd0;
            clkref <= 1'b0;
        end else if (hold) begin
            reset_nes <= 1'b1;
            release_count <= 6'd0;
        end else if (reset_nes) begin
            release_count <= release_count + 6'd1;
            if (release_count == 6'd63) begin
                reset_nes <= 1'b0;
                clkref <= 1'b1;
            end
        end
    end

    // the other header bits stay: mirroring is taken from them
    wire flush_mappers = reset_nes && !release_count[5];
    wire [63:0] core_flags = flush_mappers ?
        {mapper_flags[63:19], 2'b00, mapper_flags[16:8], 8'd0} : mapper_flags;

    wire [15:0] sample;
    wire [2:0]  joypad_out;
    wire [1:0]  joypad_clock;
    wire [4:0]  joypad1_data, joypad2_data;
    wire [21:0] memory_addr_cpu, memory_addr_ppu;
    wire        memory_read_cpu, memory_read_ppu;
    wire        memory_write_cpu, memory_write_ppu;
    wire [7:0]  memory_din_cpu, memory_din_ppu;
    wire [7:0]  memory_dout_cpu, memory_dout_ppu;
    wire        int_audio = 1'b1;
    wire        ext_audio = (mapper_flags[7:0] == 8'd19) |
                            (mapper_flags[7:0] == 8'd24) |
                            (mapper_flags[7:0] == 8'd26);

    NES nes (
        .clk(clk), .reset_nes(reset_nes), .cold_reset(1'b0),
        .sys_type({1'b0, set_pal}), .nes_div(),
        .mapper_flags(core_flags),
        .sample(sample), .color(color),
        .joypad_out(joypad_out), .joypad_clock(joypad_clock),
        .joypad1_data(joypad1_data), .joypad2_data(joypad2_data),
        .fds_busy(1'b0), .fds_eject(1'b0), .diskside_req(), .diskside(2'b00),
        .audio_channels(5'b11111),
        .cpumem_addr(memory_addr_cpu), .cpumem_read(memory_read_cpu),
        .cpumem_din(memory_din_cpu), .cpumem_write(memory_write_cpu),
        .cpumem_dout(memory_dout_cpu),
        .ppumem_addr(memory_addr_ppu), .ppumem_read(memory_read_ppu),
        .ppumem_write(memory_write_ppu), .ppumem_din(memory_din_ppu),
        .ppumem_dout(memory_dout_ppu),
        .bram_addr(), .bram_din(8'h00), .bram_dout(), .bram_write(),
        .bram_override(),
        .cycle(cycle), .scanline(scanline),
        .int_audio(int_audio), .ext_audio(ext_audio),
        .apu_ce(), .gg(1'b0), .gg_code(129'd0), .gg_avail(), .gg_reset(1'b0),
        .emphasis(), .save_written()
    );

    // cartridge RAM lives at 3C0000-3CFFFF
    assign cart_ram_write = memory_write_cpu && !reset_nes &&
                            memory_addr_cpu[21:16] == 6'b111100;

    sdram_nes sdram (
        .clk(fclk), .clkref(clkref), .resetn(resetn), .busy(sdram_busy),
        .SDRAM_DQ(sdram_dq), .SDRAM_A(sdram_a), .SDRAM_BA(sdram_ba),
        .SDRAM_nCS(sdram_cs_n), .SDRAM_nWE(sdram_we_n),
        .SDRAM_nRAS(sdram_ras_n), .SDRAM_nCAS(sdram_cas_n),
        .SDRAM_CKE(sdram_cke), .SDRAM_DQM(sdram_dqm),
        // picture chip
        .addrA(memory_addr_ppu), .weA(memory_write_ppu),
        .dinA(memory_dout_ppu), .oeA(memory_read_ppu), .doutA(memory_din_ppu),
        // processor, or the loader while a cartridge is being read
        .addrB(loading ? loader_addr_mem : memory_addr_cpu),
        .weB(loading ? loader_write_mem : memory_write_cpu),
        .dinB(loading ? loader_write_data_mem : memory_dout_cpu),
        .oeB(!loading & memory_read_cpu), .doutB(memory_din_cpu),
        // cartridge RAM clearing, loading and saving
        .dma_addr(dma_addr), .dma_din(dma_din), .dma_we(dma_we),
        .dma_req(dma_req), .dma_ack(dma_ack), .dma_dout(dma_dout)
    );

    // ---- gamepads --------------------------------------------------------
    wire auto_a, auto_b, auto_a2, auto_b2;
    Autofire #(.FREQ(21_600_000)) af_a  (.clk(clk), .resetn(resetn), .btn(turbo1[0] & set_turbo), .out(auto_a));
    Autofire #(.FREQ(21_600_000)) af_b  (.clk(clk), .resetn(resetn), .btn(turbo1[1] & set_turbo), .out(auto_b));
    Autofire #(.FREQ(21_600_000)) af_a2 (.clk(clk), .resetn(resetn), .btn(turbo2[0] & set_turbo), .out(auto_a2));
    Autofire #(.FREQ(21_600_000)) af_b2 (.clk(clk), .resetn(resetn), .btn(turbo2[1] & set_turbo), .out(auto_b2));

    reg [7:0] joypad_bits, joypad_bits2;
    reg [1:0] last_joypad_clock;
    wire      joypad_strobe = joypad_out[0];
    always @(posedge clk) begin
        if (joypad_strobe) begin
            joypad_bits  <= {pad1[7:2], pad1[1] | auto_b, pad1[0] | auto_a};
            joypad_bits2 <= {pad2[7:2], pad2[1] | auto_b2, pad2[0] | auto_a2};
        end
        if (!joypad_clock[0] && last_joypad_clock[0])
            joypad_bits <= {1'b1, joypad_bits[7:1]};
        if (!joypad_clock[1] && last_joypad_clock[1])
            joypad_bits2 <= {1'b1, joypad_bits2[7:1]};
        last_joypad_clock <= joypad_clock;
    end
    assign joypad1_data = {4'b0000, joypad_bits[0]};
    assign joypad2_data = {4'b0000, joypad_bits2[0]};

    // ---- sound, state and lamps ------------------------------------------
    always @(posedge clk) begin
        // upstream sends sample >> 1; the volume setting shifts further
        if (reset_nes) audio <= 16'd0;
        else case (set_volume)
            2'd3: audio <= {1'b0, sample[15:1]};
            2'd2: audio <= {2'b0, sample[15:2]};
            2'd1: audio <= {3'b0, sample[15:3]};
            default: audio <= 16'd0;
        endcase

        status <= load_error ? 3'd3 :
                  busy_loading ? 3'd1 :
                  busy_saving ? 3'd4 :
                  cart_ready ? 3'd2 : 3'd0;
    end

    // 0 companion has read the config, 1 cartridge running, 2 card busy,
    // 3 load failed, 4 save file attached, 5 saves not yet written
    assign leds = {save_dirty, save_attached, load_error,
                   busy_loading | busy_saving, cart_ready, config_read};
endmodule
