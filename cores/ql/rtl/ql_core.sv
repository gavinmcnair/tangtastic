// The Sinclair QL for this system: everything but the PLLs and the HDMI
// serialiser, so that it can also be simulated.
// SPDX-License-Identifier: GPL-3.0-only
//
// Derived from nanoql_top.sv of NanoQL v0.3.9 (pR-0000, GPL-3.0), changed
// 2026-11-29: this system's SPI link, settings and drive slots; the QL ROM
// from a file on the card; a stand-in for the second processor; pads; a 1024x600 picture; the PC
// link, screenshot, QSound, board buttons, RGB LED and diagnostics removed.
//
// Drive slots (and the source numbers of the SD module): 0 Microdrive 1,
// 1 QL-SD image, 2 QL ROM, 3 IPC ROM. The file in slot 0 may begin with the
// QL ROM (ql_rom_source.sv).
module ql_core #(
    parameter       CONFIG_FILE = "../gen/config.hex",
    parameter [2:0] SD_CLK_DIV  = 3'd0,
    parameter       SD_SIMULATE = 0
) (
    input  wire        clk,              // 48 MHz
    input  wire        clk_hdmi,         // 74.25 MHz
    input  wire        reset,            // until both clocks are stable

    input  wire        spi_sck,
    input  wire        spi_csn,
    input  wire        spi_mosi,
    output wire        spi_miso,
    output wire        spi_irqn,

    output wire        sd_clk,
`ifdef SD_SPLIT_PINS
    output wire        sd_cmd,
    input  wire        sd_cmd_in,
    output wire [3:0]  sd_dat,
    input  wire [3:0]  sd_dat_in,
`else
    inout  wire        sd_cmd,
    inout  wire [3:0]  sd_dat,
`endif

    output wire        O_sdram_clk,
    output wire        O_sdram_cke,
    output wire        O_sdram_cs_n,
    output wire        O_sdram_cas_n,
    output wire        O_sdram_ras_n,
    output wire        O_sdram_wen_n,
    inout  wire [31:0] IO_sdram_dq,
    output wire [10:0] O_sdram_addr,
    output wire [1:0]  O_sdram_ba,
    output wire [3:0]  O_sdram_dqm,

    output wire [23:0] hdmi_rgb,         // clk_hdmi, as are the next two
    output wire        hdmi_60hz,
    output wire        hdmi_reset,
    output wire        audio,
    output wire [5:0]  leds
);
    // ---------------- video ----------------
    wire [23:0] rgb;
    wire [10:0] x;
    wire [9:0] y;
    wire mode8_active, blank_active, video_flash_phase, fetch_underflow;
    wire [21:0] video_mem_addr;
    wire video_mem_rd, video_mem_ready, video_mem_data_valid;
    wire [15:0] video_mem_data;
    wire video_snapshot_valid, video_snapshot_buffer_select;
    wire [21:0] video_snapshot_base;
    wire video_scanout_buffer_select, video_membase_active;
    wire video_snapshot_req, video_snapshot_we;
    wire [21:0] video_snapshot_addr;
    wire [1:0] video_snapshot_ds;
    wire [15:0] video_snapshot_wdata;
    wire video_snapshot_ready, video_snapshot_data_valid;
    wire [15:0] video_snapshot_data;
    wire video_snapshot_write_done;
    wire zx8301_mc_stat_wr;
    wire [7:0] zx8301_mc_stat_data;
    wire ql_native_ce, ql_native_hs, ql_native_vs;
    wire ql_native_hblank, ql_native_vblank, ql_native_frame;
    wire [9:0] ql_native_h, ql_native_v;

    // ---------------- ZX8302 and bus ----------------
    wire zx8302_wr, zx8302_rd;
    wire [1:0] zx8302_addr, zx8302_ds;
    wire [15:0] zx8302_wdata, zx8302_rdata;
    wire zx8302_write_done;
    wire [2:0] cpu_ipl_n;
    wire zx8302_ipc_ready;
    wire bus_mem_req, bus_mem_we;
    wire [21:0] bus_mem_addr;
    wire [1:0] bus_mem_ds;
    wire [15:0] bus_mem_wdata;
    wire bus_mem_ready, bus_mem_data_valid;
    wire [15:0] bus_mem_data;
    wire bus_mem_write_done;
    wire rom_is_diagnostic, rom_is_dynamic;
    wire mapped_rom_req;
    wire [14:0] mapped_rom_addr;
    wire mapped_rom_ready, mapped_rom_data_valid;
    wire [15:0] mapped_rom_data;
    wire mapped_sdram_req, mapped_sdram_we;
    wire [21:0] mapped_sdram_addr;
    wire [1:0] mapped_sdram_ds;
    wire [15:0] mapped_sdram_wdata;
    wire mapped_sdram_ready, mapped_sdram_data_valid;
    wire [15:0] mapped_sdram_data;
    wire mapped_sdram_write_done;
    wire sdram_system_req, sdram_system_we;
    wire [21:0] sdram_system_addr;
    wire [1:0] sdram_system_ds;
    wire [15:0] sdram_system_wdata;
    wire sdram_system_ready, sdram_system_data_valid;
    wire [15:0] sdram_system_data;
    wire sdram_system_write_done;
    wire [23:0] cpu_addr;
    wire [15:0] cpu_data_out, cpu_data_in;
    wire cpu_as_n, cpu_rw, cpu_uds_n, cpu_lds_n, cpu_dtack_n;
    wire [2:0] cpu_fc;
    wire cpu_ce_bus_p, cpu_ce_bus_n;
    reg ipc_ce_11m;
    reg [15:0] ipc_ce_accumulator;
    wire ram_delay_dtack;
    wire sdram_init_done, sdram_init_fail;
    wire ql_system_reset, cpu_run_enable;

    // ---------------- the link to the system ----------------
    wire mcu_sys_strobe, mcu_hid_strobe, mcu_osd_strobe, mcu_sdc_strobe;
    wire mcu_start;
    wire [7:0] mcu_data;
    wire [7:0] sys_data, hid_data, sdc_data;
    wire [63:0] keyboard_matrix;
    wire sd_irq;
    wire [7:0] int_ack;
    wire config_read;
    wire cfg_reset, cfg_small, cfg_turbo, cfg_azerty, cfg_french;
    wire cfg_joy_swap, cfg_pause;
    wire [2:0] cfg_video;
    wire [1:0] cfg_ram, cfg_speed;
    reg status_seen = 1'b0;

    // ---------------- drives ----------------
    wire [63:0] sd_image_size;
    wire [7:0] sd_image_mounted;
    reg [7:0] mounted_delay = 8'd0;
    reg [7:0] mounted_stable = 8'd0;
    reg [63:0] mdv_image_size = 64'd0;
    reg [63:0] qlsd_image_size = 64'd0;
    reg [63:0] rom_card_size = 64'd0;
    reg [63:0] ipc_image_size = 64'd0;
    wire sd_busy, sd_done, sd_byte_valid;
    wire [8:0] sd_byte_addr;
    wire [7:0] sd_byte;
    wire [7:0] arb_read_start, arb_write_start;
    wire [31:0] arb_sector;
    wire [2:0] sd_source;

    wire rom_sd_read_start;
    wire [31:0] rom_sd_sector;
    wire rom_from_cart, rom_on_cart, rom_loader_mounted;
    wire mdv_mounted;
    wire [63:0] mdv_size;
    wire [31:0] mdv_offset;
    wire [63:0] rom_loader_size;
    wire rom_loader_req, rom_loader_we;
    wire [21:0] rom_loader_addr;
    wire [1:0] rom_loader_ds;
    wire [15:0] rom_loader_wdata;
    wire rom_loader_ready, rom_loader_data_valid;
    wire [15:0] rom_loader_data;
    wire rom_loader_write_done;
    wire rom_loading, rom_load_done, rom_load_fail;
    wire [7:0] rom_sector_progress;

    wire ipc_sd_read_start;
    wire [31:0] ipc_sd_sector;
    wire ipc_rom_write_enable;
    wire [10:0] ipc_rom_write_address;
    wire [7:0] ipc_rom_write_data;
    wire ipc_loading, ipc_loaded, ipc_load_fail;
    wire [7:0] ipc_sector_progress;

    wire qlsd_access;
    wire [15:0] qlsd_address;
    wire [7:0] qlsd_data;
    wire qlsd_dtack;
    wire qlsd_spi_clk, qlsd_spi_mosi, qlsd_spi_miso, qlsd_cs1_n, qlsd_cs2_n;
    reg qlsd_ce;
    wire [31:0] qlsd_lba;
    wire qlsd_sd_read, qlsd_sd_write;
    reg qlsd_sd_ack;
    reg [2:0] qlsd_ack_count;
    wire [7:0] qlsd_buffer_data;
    reg qlsd_read_previous, qlsd_write_previous;
    reg qlsd_bridge_read_pending, qlsd_bridge_write_pending;
    reg [31:0] qlsd_bridge_lba;

    wire mdv_selected;
    // QDOS polls the ZX8302 using CPU-timed loops. Turbo therefore raises
    // CPU and tape together, preserving their validated timing ratio.
    wire [1:0] active_cpu_speed =
        cfg_turbo && mdv_selected && (cfg_speed < 2'd2) ? 2'd2 : cfg_speed;
    wire mdv_gap, mdv_rx_ready;
    wire [7:0] mdv_data;
    wire mdv_image_ready;
    wire mdv_sd_read_start, mdv_sd_write_start;
    wire [31:0] mdv_sd_sector;
    wire [7:0] mdv_sd_write_byte;
    wire mdv_tx_full, mdv_write_enable, mdv_erase_enable, mdv_tx_write;
    wire [7:0] mdv_tx_data;

    // The end of the SDRAM holds two 32 KiB picture snapshots and then the
    // 64 KiB QL ROM.
    localparam [21:0] DYNAMIC_ROM_SDRAM_BASE = 22'h3f8000;
    wire [21:0] rom_loader_sdram_addr = DYNAMIC_ROM_SDRAM_BASE +
                                        rom_loader_addr;
    wire [21:0] mapped_rom_sdram_addr = DYNAMIC_ROM_SDRAM_BASE +
                                        {7'd0, mapped_rom_addr};
    wire rom_loader_owns_sdram = rom_is_dynamic && !rom_load_done;

    ql_sdram_router sdram_router (
        .clk(clk), .reset(reset),
        .host_req(1'b0), .host_we(1'b0), .host_addr(22'd0), .host_ds(2'b11),
        .host_wdata(16'd0), .host_ready(), .host_data_valid(), .host_data(),
        .host_write_done(),
        .loader_req(rom_loader_owns_sdram && rom_loader_req),
        .loader_we(rom_loader_we),
        .loader_addr(rom_loader_sdram_addr),
        .loader_ds(rom_loader_ds),
        .loader_wdata(rom_loader_wdata),
        .loader_ready(rom_loader_ready),
        .loader_data_valid(rom_loader_data_valid),
        .loader_data(rom_loader_data),
        .loader_write_done(rom_loader_write_done),
        .rom_req(!rom_loader_owns_sdram && mapped_rom_req),
        .rom_addr(mapped_rom_sdram_addr),
        .rom_ready(mapped_rom_ready),
        .rom_data_valid(mapped_rom_data_valid),
        .rom_data(mapped_rom_data),
        .ram_req(mapped_sdram_req),
        .ram_we(mapped_sdram_we),
        .ram_addr(mapped_sdram_addr),
        .ram_ds(mapped_sdram_ds),
        .ram_wdata(mapped_sdram_wdata),
        .ram_ready(mapped_sdram_ready),
        .ram_data_valid(mapped_sdram_data_valid),
        .ram_data(mapped_sdram_data),
        .ram_write_done(mapped_sdram_write_done),
        .snapshot_req(video_snapshot_req),
        .snapshot_we(video_snapshot_we),
        .snapshot_addr(video_snapshot_addr),
        .snapshot_ds(video_snapshot_ds),
        .snapshot_wdata(video_snapshot_wdata),
        .snapshot_ready(video_snapshot_ready),
        .snapshot_data_valid(video_snapshot_data_valid),
        .snapshot_data(video_snapshot_data),
        .snapshot_write_done(video_snapshot_write_done),
        .system_req(sdram_system_req),
        .system_we(sdram_system_we),
        .system_addr(sdram_system_addr),
        .system_ds(sdram_system_ds),
        .system_wdata(sdram_system_wdata),
        .system_ready(sdram_system_ready),
        .system_data_valid(sdram_system_data_valid),
        .system_data(sdram_system_data),
        .system_write_done(sdram_system_write_done)
    );

    // Two snapshots in SDRAM decouple the QL's 50.08 Hz raster from HDMI.
    ql_video_snapshot video_snapshot (
        .clk(clk), .reset(reset),
        .enable(sdram_init_done && !sdram_init_fail),
        .native_frame(ql_native_frame),
        .membase(video_membase_active),
        .scanout_buffer_select(video_scanout_buffer_select),
        .video_flags({video_flash_phase, blank_active, mode8_active}),
        .screenshot_request(1'b0),
        .screenshot_ready(),
        .screenshot_flags(),
        .snapshot_valid(video_snapshot_valid),
        .snapshot_buffer_select(video_snapshot_buffer_select),
        .snapshot_base(video_snapshot_base),
        .req(video_snapshot_req),
        .we(video_snapshot_we),
        .addr(video_snapshot_addr),
        .ds(video_snapshot_ds),
        .wdata(video_snapshot_wdata),
        .ready(video_snapshot_ready),
        .data_valid(video_snapshot_data_valid),
        .rdata(video_snapshot_data),
        .write_done(video_snapshot_write_done)
    );

    mcu_spi mcu (
        .clk(clk), .reset(reset),
        .spi_io_ss(spi_csn), .spi_io_clk(spi_sck),
        .spi_io_din(spi_mosi), .spi_io_dout(spi_miso),
        .mcu_sys_strobe(mcu_sys_strobe), .mcu_hid_strobe(mcu_hid_strobe),
        .mcu_osd_strobe(mcu_osd_strobe), .mcu_sdc_strobe(mcu_sdc_strobe),
        .mcu_start(mcu_start), .mcu_dout(mcu_data),
        .mcu_sys_din(sys_data), .mcu_hid_din(hid_data),
        .mcu_osd_din(8'h00), .mcu_sdc_din(sdc_data)
    );

    ql_sysctrl #(.CONFIG_FILE(CONFIG_FILE)) sysctrl (
        .clk(clk), .reset(reset),
        .data_in_strobe(mcu_sys_strobe), .data_in_start(mcu_start),
        .data_in(mcu_data), .data_out(sys_data),
        .int_out_n(spi_irqn),
        .int_in({4'd0, sd_irq, 3'd0}), .int_ack(int_ack),
        .config_read(config_read),
        .cfg_reset(cfg_reset), .cfg_video(cfg_video), .cfg_small(cfg_small),
        .cfg_ram(cfg_ram), .cfg_speed(cfg_speed), .cfg_turbo(cfg_turbo),
        .cfg_azerty(cfg_azerty), .cfg_french(cfg_french),
        .cfg_joy_swap(cfg_joy_swap), .cfg_pause(cfg_pause)
    );

    always @(posedge clk) begin
        if (reset)
            status_seen <= 1'b0;
        else if (config_read)
            status_seen <= 1'b1;
    end

    ql_companion_hid hid (
        .clk(clk), .reset(reset),
        .data_strobe(mcu_hid_strobe), .data_start(mcu_start),
        .data_in(mcu_data),
        .host_keyboard_azerty(cfg_azerty),
        .rom_keyboard_french(cfg_french),
        .joystick_swap(cfg_joy_swap),
        .data_out(hid_data),
        .matrix(keyboard_matrix)
    );

    ql_sd_request_arbiter sd_arbiter (
        .clk(clk), .reset(reset),
        .rom_read_start(rom_sd_read_start),
        .rom_sector(rom_sd_sector),
        .rom_from_cart(rom_from_cart),
        .rom_on_cart(rom_on_cart),
        .ipc_read_start(ipc_sd_read_start),
        .ipc_sector(ipc_sd_sector),
        .qlsd_read_start(qlsd_bridge_read_pending),
        .qlsd_write_start(qlsd_bridge_write_pending),
        .qlsd_sector(qlsd_bridge_lba),
        .mdv_read_start(mdv_sd_read_start),
        .mdv_write_start(mdv_sd_write_start),
        .mdv_sector(mdv_sd_sector + mdv_offset),
        .sd_busy(sd_busy), .sd_done(sd_done),
        .sd_read_start(arb_read_start),
        .sd_write_start(arb_write_start),
        .sd_sector(arb_sector)
    );

    sd_card #(.CLK_DIV(SD_CLK_DIV), .SIMULATE(SD_SIMULATE)) card (
        .rstn(!reset), .clk(clk),
        .sdclk(sd_clk), .sdcmd(sd_cmd), .sddat(sd_dat),
`ifdef SD_SPLIT_PINS
        .sdcmd_in(sd_cmd_in), .sddat_in(sd_dat_in),
`endif
        .data_strobe(mcu_sdc_strobe), .data_start(mcu_start),
        .data_in(mcu_data), .data_out(sdc_data),
        .irq(sd_irq), .iack(int_ack[3]),
        .image_size(sd_image_size), .image_mounted(sd_image_mounted),
        .rstart(arb_read_start), .wstart(arb_write_start),
        .rsector(arb_sector),
        .rsrc(sd_source), .rbusy(sd_busy), .rdone(sd_done),
        .inbyte(sd_source == 3'd0 ? mdv_sd_write_byte : qlsd_buffer_data),
        .outen(sd_byte_valid), .outaddr(sd_byte_addr), .outbyte(sd_byte)
    );

    // The module shares one size register between the drives, complete on the
    // edge that raises the mount pulse: sample it a cycle later, per drive,
    // and give the users a pulse a cycle after that.
    always @(posedge clk) begin
        mounted_delay <= sd_image_mounted;
        mounted_stable <= mounted_delay;
        if (mounted_delay[0]) mdv_image_size <= sd_image_size;
        if (mounted_delay[1]) qlsd_image_size <= sd_image_size;
        if (mounted_delay[2]) rom_card_size <= sd_image_size;
        if (mounted_delay[3]) ipc_image_size <= sd_image_size;
    end

    // QL-SD's sector requests, from the card it emulates to the real one
    always @(posedge clk) begin
        if (reset) begin
            qlsd_ce <= 1'b0;
            qlsd_sd_ack <= 1'b0;
            qlsd_ack_count <= 3'd0;
            qlsd_read_previous <= 1'b0;
            qlsd_write_previous <= 1'b0;
            qlsd_bridge_read_pending <= 1'b0;
            qlsd_bridge_write_pending <= 1'b0;
            qlsd_bridge_lba <= 32'd0;
        end else begin
            // QL-SD runs on every other cycle: four samples per SPI period
            qlsd_ce <= !qlsd_ce;
            qlsd_read_previous <= qlsd_sd_read;
            qlsd_write_previous <= qlsd_sd_write;
            if (sd_busy && sd_source == 3'd1) begin
                qlsd_bridge_read_pending <= 1'b0;
                qlsd_bridge_write_pending <= 1'b0;
            end
            if (qlsd_sd_read && !qlsd_read_previous) begin
                qlsd_bridge_read_pending <= 1'b1;
                qlsd_bridge_lba <= qlsd_lba;
            end
            if (qlsd_sd_write && !qlsd_write_previous) begin
                qlsd_bridge_write_pending <= 1'b1;
                qlsd_bridge_lba <= qlsd_lba;
            end
            if (sd_done && sd_source == 3'd1) begin
                qlsd_sd_ack <= 1'b1;
                qlsd_ack_count <= 3'd5;
            end else if (qlsd_ack_count != 3'd0) begin
                qlsd_ack_count <= qlsd_ack_count - 3'd1;
                if (qlsd_ack_count == 3'd1)
                    qlsd_sd_ack <= 1'b0;
            end
        end
    end

    ql_microdrive_stream microdrive (
        .clk(clk),
        .reset(reset),
        // rewinds the cartridge after a QL reset, once a pending write is out
        .core_reset(ql_system_reset),
        .cpu_speed(active_cpu_speed),
        .selected(mdv_selected),
        .receive_ack(zx8302_rd && (zx8302_addr == 2'b10) && !zx8302_ds[1]),
        .write_enable(mdv_write_enable),
        .erase_enable(mdv_erase_enable),
        .tx_write(mdv_tx_write),
        .tx_data(mdv_tx_data),
        .image_mounted(mdv_mounted),
        .image_size(mdv_size),
        .sd_read_start(mdv_sd_read_start),
        .sd_write_start(mdv_sd_write_start),
        .sd_sector(mdv_sd_sector),
        .sd_write_byte(mdv_sd_write_byte),
        .sd_busy(sd_busy),
        .sd_done(sd_done),
        // upstream's own number for the Microdrive is 2; a read of the ROM
        // from the same file is not the Microdrive's
        .sd_source(sd_source == 3'd0 && !rom_on_cart ? 3'd2 : 3'd7),
        .sd_byte_valid(sd_byte_valid),
        .sd_byte_addr(sd_byte_addr),
        .sd_byte(sd_byte),
        .image_ready(mdv_image_ready),
        .gap(mdv_gap),
        .tx_full(mdv_tx_full),
        .rx_ready(mdv_rx_ready),
        .data(mdv_data),
        .debug_flags(), .debug_byte_position(), .debug_current_sector(),
        .debug_buffer_valid(), .debug_buffer_sector_0(),
        .debug_buffer_sector_1(), .debug_bit_counter(),
        .debug_header_phase(), .debug_data_phase(), .debug_rx_count(),
        .debug_rx_missed_count(), .debug_rx_xor(), .debug_rx_last()
    );

    ql_sd_qlromext qlromext (
        .clk(clk),
        .reset(ql_system_reset),
        .ce_sd(qlsd_ce),
        .romoel(!qlsd_access),
        .address(qlsd_address),
        .data_out(qlsd_data),
        .dtack(qlsd_dtack),
        .sd_clk(qlsd_spi_clk),
        .sd_cs1_n(qlsd_cs1_n),
        .sd_cs2_n(qlsd_cs2_n),
        .sd_mosi(qlsd_spi_mosi),
        .sd_miso(qlsd_spi_miso)
    );

    ql_sd_card qlsd_card (
        .clk_sys(clk),
        .reset(reset),
        .sdhc(1'b1),
        .img_mounted(mounted_stable[1]),
        .img_size(qlsd_image_size),
        .sd_lba(qlsd_lba),
        .sd_rd(qlsd_sd_read),
        .sd_wr(qlsd_sd_write),
        .sd_ack(qlsd_sd_ack),
        .sd_buff_addr(sd_byte_addr),
        .sd_buff_dout(sd_byte),
        .sd_buff_din(qlsd_buffer_data),
        .sd_buff_wr(sd_byte_valid && sd_source == 3'd1),
        .clk_spi(clk),
        .ss(qlsd_cs1_n),
        .sck(qlsd_spi_clk),
        .mosi(qlsd_spi_mosi),
        .miso(qlsd_spi_miso)
    );

    // The QL ROM: a file chosen for slot 2, or the one at the start of the
    // file in the Microdrive's slot
    ql_rom_source rom_source (
        .clk(clk), .reset(reset),
        .run(!cfg_reset),
        .cart_mounted(mounted_stable[0]),
        .cart_size(mdv_image_size),
        .card_mounted(mounted_stable[2]),
        .card_size(rom_card_size),
        .mdv_mounted(mdv_mounted),
        .mdv_size(mdv_size),
        .mdv_offset(mdv_offset),
        .loader_loading(rom_loading),
        .loader_mounted(rom_loader_mounted),
        .loader_size(rom_loader_size),
        .from_cart(rom_from_cart)
    );

    wire rom_card_active = rom_from_cart ?
        sd_source == 3'd0 && rom_on_cart : sd_source == 3'd2;

    ql_sd_rom_loader rom_loader (
        .clk(clk), .reset(reset),
        .enable(rom_is_dynamic && sdram_init_done && !sdram_init_fail),
        .image_mounted(rom_loader_mounted),
        .image_size(rom_loader_size),
        .sd_read_start(rom_sd_read_start),
        .sd_sector(rom_sd_sector),
        .sd_busy(sd_busy && rom_card_active),
        .sd_done(sd_done && rom_card_active),
        .sd_byte_valid(sd_byte_valid && rom_card_active),
        .sd_byte_addr(sd_byte_addr),
        .sd_byte(sd_byte),
        .mem_req(rom_loader_req),
        .mem_we(rom_loader_we),
        .mem_addr(rom_loader_addr),
        .mem_ds(rom_loader_ds),
        .mem_wdata(rom_loader_wdata),
        .mem_ready(rom_loader_ready),
        .mem_data_valid(rom_loader_data_valid),
        .mem_data(rom_loader_data),
        .mem_write_done(rom_loader_write_done),
        .loading(rom_loading),
        .loaded(rom_load_done),
        .failed(rom_load_fail),
        .sector_progress(rom_sector_progress)
    );

    ql_ipc_rom_loader ipc_loader (
        .clk(clk), .reset(reset),
        .enable(1'b1),
        .image_mounted(mounted_stable[3]),
        .image_size(ipc_image_size),
        .sd_read_start(ipc_sd_read_start),
        .sd_sector(ipc_sd_sector),
        .sd_busy(sd_busy && sd_source == 3'd3),
        .sd_done(sd_done && sd_source == 3'd3),
        .sd_byte_valid(sd_byte_valid && sd_source == 3'd3),
        .sd_byte_addr(sd_byte_addr),
        .sd_byte(sd_byte),
        .rom_write_enable(ipc_rom_write_enable),
        .rom_write_address(ipc_rom_write_address),
        .rom_write_data(ipc_rom_write_data),
        .loading(ipc_loading),
        .loaded(ipc_loaded),
        .failed(ipc_load_fail),
        .sector_progress(ipc_sector_progress)
    );

    ql_sdram_memory sdram_memory (
        .clk(clk), .reset(reset),
        .fast_cpu(active_cpu_speed != 2'd0),
        .client_addr(video_mem_addr),
        .client_rd(video_mem_rd),
        .client_ready(video_mem_ready),
        .client_data_valid(video_mem_data_valid),
        .client_data(video_mem_data),
        .system_req(sdram_system_req),
        .system_we(sdram_system_we),
        .system_addr(sdram_system_addr),
        .system_ds(sdram_system_ds),
        .system_wdata(sdram_system_wdata),
        .system_ready(sdram_system_ready),
        .system_data_valid(sdram_system_data_valid),
        .system_data(sdram_system_data),
        .system_write_done(sdram_system_write_done),
        .sdram_clk(O_sdram_clk),
        .sdram_cke(O_sdram_cke),
        .sdram_cs_n(O_sdram_cs_n),
        .sdram_cas_n(O_sdram_cas_n),
        .sdram_ras_n(O_sdram_ras_n),
        .sdram_wen_n(O_sdram_wen_n),
        .sdram_dq(IO_sdram_dq),
        .sdram_addr(O_sdram_addr),
        .sdram_ba(O_sdram_ba),
        .sdram_dqm(O_sdram_dqm),
        .init_done(sdram_init_done),
        .init_fail(sdram_init_fail)
    );

    // Into the pixel clock: the reset, and the picture settings, so that the
    // picture's counters and the encoder's change on the same cycle.
    reg [2:0] reset_pixel_sync = 3'b111;
    reg [3:0] mode_meta = 4'd3, mode_pixel = 4'd3;      // {small, mode}
    always @(posedge clk_hdmi) begin
        reset_pixel_sync <= {reset_pixel_sync[1:0], reset};
        mode_meta <= {cfg_small, cfg_video};
        mode_pixel <= mode_meta;
    end
    assign hdmi_reset = reset_pixel_sync[2];

    ql_video_test video (
        .clk_bus(clk),
        .clk_pixel(clk_hdmi),
        .reset(reset),
        .reset_pixel(hdmi_reset),
        .core_reset(ql_system_reset),
        .video_mode(mode_pixel[2:0]),
        .small_screen(mode_pixel[3]),
        .snapshot_valid(video_snapshot_valid),
        .snapshot_base(video_snapshot_base),
        .snapshot_buffer_select(video_snapshot_buffer_select),
        .scanout_buffer_select(video_scanout_buffer_select),
        .membase_active(video_membase_active),
        .mem_addr(video_mem_addr),
        .mem_rd(video_mem_rd),
        .mem_ready(video_mem_ready),
        .mem_data_valid(video_mem_data_valid),
        .mem_data(video_mem_data),
        .mc_stat_wr(zx8301_mc_stat_wr),
        .mc_stat_data(zx8301_mc_stat_data),
        .rgb(rgb),
        .mode8_active(mode8_active),
        .blank_active(blank_active),
        .flash_phase_active(video_flash_phase),
        .ql_ce(ql_native_ce),
        .ql_h(ql_native_h),
        .ql_v(ql_native_v),
        .ql_hs(ql_native_hs),
        .ql_vs(ql_native_vs),
        .ql_hblank(ql_native_hblank),
        .ql_vblank(ql_native_vblank),
        .ql_frame(ql_native_frame),
        .fetch_underflow(fetch_underflow),
        .x(x),
        .y(y)
    );

    // The QL runs once memory and ROM are ready and the system has let go.
    wire ql_core_ready = sdram_init_done && !sdram_init_fail &&
                         !ipc_loading && rom_load_done && !cfg_reset;

    reg [14:0] ql_reset_count = 15'h7fff;
    always @(posedge clk) begin
        if (reset || !ql_core_ready)
            ql_reset_count <= 15'h7fff;
        else if (ql_reset_count != 15'd0)
            ql_reset_count <= ql_reset_count - 15'd1;
    end

    assign ql_system_reset = reset || (ql_reset_count != 15'd0);
    assign cpu_run_enable = ql_core_ready && !ql_system_reset && !cfg_pause;

    // The second processor: the user's IPC ROM if one was loaded, else the
    // stand-in. Chosen while the QL is in reset.
    reg use_builtin_ipc = 1'b1;
    always @(posedge clk)
        if (ql_system_reset)
            use_builtin_ipc <= !ipc_loaded;

    // 48 MHz * 15019 / 65536 = 11.0002 MHz, the 8049's clock
    wire [16:0] ipc_ce_sum = {1'b0, ipc_ce_accumulator} + 17'd15019;
    always @(posedge clk) begin
        if (ql_system_reset) begin
            ipc_ce_accumulator <= 16'd0;
            ipc_ce_11m <= 1'b0;
        end else begin
            ipc_ce_accumulator <= ipc_ce_sum[15:0];
            ipc_ce_11m <= ipc_ce_sum[16];
        end
    end

    wire cpu_base_ram = (cpu_addr >= 24'h020000) &&
                        (cpu_addr <= 24'h03ffff);

    ql_timing bus_timing (
        .clk_sys(clk),
        .reset(ql_system_reset),
        .enable(cpu_run_enable && (active_cpu_speed == 2'd0)),
        .ce_bus_p(cpu_ce_bus_p),
        .vblank(ql_native_vblank),
        .cpu_uds(!cpu_uds_n),
        .cpu_lds(!cpu_lds_n),
        .cpu_rw(cpu_rw),
        .cpu_uncontended(!cpu_base_ram),
        .ram_delay_dtack(ram_delay_dtack)
    );

    ql_cpu_bus_bridge bus_bridge (
        .clk(clk),
        .reset(ql_system_reset),
        .cpu_addr(cpu_addr),
        .cpu_data_out(cpu_data_out),
        .cpu_data_in(cpu_data_in),
        .cpu_as_n(cpu_as_n),
        .cpu_rw(cpu_rw),
        .cpu_uds_n(cpu_uds_n),
        .cpu_lds_n(cpu_lds_n),
        .cpu_iack(cpu_fc == 3'b111),
        .cpu_dtack_n(cpu_dtack_n),
        .timing_delay(ram_delay_dtack),
        .ce_bus_p(cpu_ce_bus_p),
        .system_req(bus_mem_req),
        .system_we(bus_mem_we),
        .system_addr(bus_mem_addr),
        .system_ds(bus_mem_ds),
        .system_wdata(bus_mem_wdata),
        .system_ready(bus_mem_ready),
        .system_data_valid(bus_mem_data_valid),
        .system_data(bus_mem_data),
        .system_write_done(bus_mem_write_done)
    );

    ql_memory_map memory_map (
        .clk(clk),
        .reset(ql_system_reset),
        .ram_config(cfg_ram),
        .bus_req(bus_mem_req),
        .bus_we(bus_mem_we),
        .bus_addr(bus_mem_addr),
        .bus_ds(bus_mem_ds),
        .bus_wdata(bus_mem_wdata),
        .bus_ready(bus_mem_ready),
        .bus_data_valid(bus_mem_data_valid),
        .bus_data(bus_mem_data),
        .bus_write_done(bus_mem_write_done),
        .rom_is_diagnostic(rom_is_diagnostic),
        .rom_is_dynamic(rom_is_dynamic),
        .boot_vectors_active(1'b0),
        .boot_ssp(32'd0),
        .boot_pc(32'd0),
        .dynamic_rom_req(mapped_rom_req),
        .dynamic_rom_addr(mapped_rom_addr),
        .dynamic_rom_ready(mapped_rom_ready),
        .dynamic_rom_data_valid(mapped_rom_data_valid),
        .dynamic_rom_data(mapped_rom_data),
        .qlsd_access(qlsd_access),
        .qlsd_address(qlsd_address),
        .qlsd_dtack(qlsd_dtack),
        .qlsd_data(qlsd_data),
        .qsound_present(1'b0),
        .qsound_access(),
        .qsound_ready(1'b0),
        .qsound_data_valid(1'b0),
        .qsound_data(16'd0),
        .qsound_write_done(1'b0),
        .mc_stat_wr(zx8301_mc_stat_wr),
        .mc_stat_data(zx8301_mc_stat_data),
        .zx8302_wr(zx8302_wr),
        .zx8302_rd(zx8302_rd),
        .zx8302_addr(zx8302_addr),
        .zx8302_ds(zx8302_ds),
        .zx8302_wdata(zx8302_wdata),
        .zx8302_rdata(zx8302_rdata),
        .zx8302_write_done(zx8302_write_done),
        .ram_req(mapped_sdram_req),
        .ram_we(mapped_sdram_we),
        .ram_addr(mapped_sdram_addr),
        .ram_ds(mapped_sdram_ds),
        .ram_wdata(mapped_sdram_wdata),
        .ram_ready(mapped_sdram_ready),
        .ram_data_valid(mapped_sdram_data_valid),
        .ram_data(mapped_sdram_data),
        .ram_write_done(mapped_sdram_write_done)
    );

    wire ql_audio;
    ql_zx8302 zx8302 (
        .clk(clk),
        .reset(ql_system_reset),
        .ce_11m(ipc_ce_11m),
        .ce_bus_n(cpu_ce_bus_n),
        .vs(ql_native_vs),
        .keyboard_matrix(keyboard_matrix),
        .use_builtin_ipc(use_builtin_ipc),
        .ipc_rom_write_enable(ipc_rom_write_enable),
        .ipc_rom_write_address(ipc_rom_write_address),
        .ipc_rom_write_data(ipc_rom_write_data),
        .microdrive_gap(mdv_gap),
        .microdrive_rx_ready(mdv_rx_ready),
        .microdrive_tx_full(mdv_tx_full),
        .microdrive_data(mdv_data),
        .microdrive_selected(mdv_selected),
        .microdrive_write_enable(mdv_write_enable),
        .microdrive_erase_enable(mdv_erase_enable),
        .microdrive_tx_write(mdv_tx_write),
        .microdrive_tx_data(mdv_tx_data),
        .cpu_read(zx8302_rd),
        .cpu_write(zx8302_wr),
        .cpu_addr(zx8302_addr),
        .cpu_ds_n(zx8302_ds),
        .cpu_din(zx8302_wdata),
        .cpu_write_done(zx8302_write_done),
        .cpu_dout(zx8302_rdata),
        .ipl_n(cpu_ipl_n),
        .ipc_ready(zx8302_ipc_ready),
        .audio(ql_audio)
    );
    assign audio = ql_audio;

    ql_cpu_fx68k cpu (
        .clk(clk),
        .reset(ql_system_reset),
        .enable(cpu_run_enable),
        .ram_config(cfg_ram),
        .cpu_speed(active_cpu_speed),
        .cpu_addr(cpu_addr),
        .cpu_data_out(cpu_data_out),
        .cpu_data_in(cpu_data_in),
        .cpu_as_n(cpu_as_n),
        .cpu_rw(cpu_rw),
        .cpu_uds_n(cpu_uds_n),
        .cpu_lds_n(cpu_lds_n),
        .cpu_dtack_n(cpu_dtack_n),
        .cpu_ipl_n(cpu_ipl_n),
        .cpu_fc(cpu_fc),
        .ce_bus_p(cpu_ce_bus_p),
        .ce_bus_n(cpu_ce_bus_n),
        .debug_reg_select(5'd0),
        .debug_bit_select(5'd0),
        .debug_reg_bit(),
        .debug_pc(),
        .debug_sr(),
        .debug_ir()
    );

    // ---------------- status screen, overlay ----------------
    wire memory_failure = sdram_init_fail || rom_load_fail;
    // Until the QL has a ROM and is released, the picture says why not.
    wire status_wanted = !rom_load_done || cfg_reset;

    reg [26:0] wait_timer = 27'd0;
    always @(posedge clk) begin
        if (reset || !status_wanted || rom_loading)
            wait_timer <= 27'd0;
        else if (!wait_timer[26])
            wait_timer <= wait_timer + 27'd1;
    end

    localparam [3:0] BOOT_MEMORY      = 4'd0;
    localparam [3:0] BOOT_WAIT        = 4'd1;
    localparam [3:0] BOOT_NO_SYSTEM   = 4'd2;
    localparam [3:0] BOOT_ROM_MISSING = 4'd3;
    localparam [3:0] BOOT_LOADING     = 4'd4;
    localparam [3:0] BOOT_ROM_FAILED  = 4'd5;
    localparam [3:0] BOOT_RESET_HELD  = 4'd6;
    localparam [3:0] BOOT_SDRAM_FAIL  = 4'd7;
    localparam [3:0] BOOT_IPC_LOADING = 4'd11;
    reg [3:0] boot_status;
    always @(*) begin
        if (sdram_init_fail)
            boot_status = BOOT_SDRAM_FAIL;
        else if (!sdram_init_done)
            boot_status = BOOT_MEMORY;
        else if (ipc_loading)
            boot_status = BOOT_IPC_LOADING;
        else if (rom_load_fail)
            boot_status = BOOT_ROM_FAILED;
        else if (rom_loading)
            boot_status = BOOT_LOADING;
        else if (rom_load_done && cfg_reset)
            boot_status = BOOT_RESET_HELD;
        else if (!wait_timer[26])
            boot_status = BOOT_WAIT;
        else if (!status_seen)
            boot_status = BOOT_NO_SYSTEM;
        else
            boot_status = BOOT_ROM_MISSING;
    end

    wire [23:0] status_rgb;
    ql_boot_status boot_status_display (
        .clk(clk_hdmi),
        .reset(hdmi_reset),
        .x(x),
        .y(y),
        .status(boot_status),
        .progress(ipc_loading ? ipc_sector_progress : rom_sector_progress),
        .rgb(status_rgb)
    );

    // a red corner marks a memory or ROM failure
    wire [23:0] picture_rgb = status_wanted ? status_rgb :
        (memory_failure && x < 11'd16 && y < 10'd16) ? 24'hff2020 : rgb;

    ql_companion_osd osd (
        .clk_bus(clk),
        .clk_pixel(clk_hdmi),
        .reset(reset),
        .data_strobe(mcu_osd_strobe),
        .data_start(mcu_start),
        .data_in(mcu_data),
        .x(x),
        .y(y),
        .small_screen(mode_pixel[3]),
        .rgb_in(picture_rgb),
        .rgb_out(hdmi_rgb)
    );
    assign hdmi_60hz = mode_pixel[2:0] >= 3'd3;

    reg [24:0] heartbeat = 25'd0;
    always @(posedge clk)
        heartbeat <= heartbeat + 25'd1;

    assign leds[0] = heartbeat[24];
    assign leds[1] = rom_load_done && !ql_system_reset;
    assign leds[2] = fetch_underflow || memory_failure;
    assign leds[3] = mdv_selected;
    assign leds[4] = config_read;
    assign leds[5] = use_builtin_ipc;

endmodule
