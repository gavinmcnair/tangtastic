module top
#(
    parameter SD_SLOT = 3 // 3
)(
    input wire ex_clk_27m,
    input wire s1,                  // board button: reset

    // the Companion (Pico), same pins as every core here
    input  wire spi_csn,
    input  wire spi_sck,
    input  wire spi_mosi,
    output wire spi_miso,
    output wire spi_irqn,

    //hdmi out
    output wire [2:0] data_p,
    output wire [2:0] data_n,
    output wire clk_p,
    output wire clk_n,

    // flash (read only: the Nextor disk ROM)
    output wire mspi_cs,
    output wire mspi_sclk,
    inout wire mspi_miso,
    inout wire mspi_mosi,

    // MicroSD
    output wire sd_sclk,
    inout wire sd_cmd,
    inout wire [3:0] sd_dat,

    output wire [5:0] led,          // active low

    // Magic ports for SDRAM to be inferred
    output wire O_sdram_clk,
    output wire O_sdram_cke,
    output wire O_sdram_cs_n, // chip select
    output wire O_sdram_cas_n, // columns address select
    output wire O_sdram_ras_n, // row address select
    output wire O_sdram_wen_n, // write enable
    inout wire [31:0] IO_sdram_dq, // 32 bit bidirectional data bus
    output wire [10:0] O_sdram_addr, // 11 bit multiplexed address bus
    output wire [1:0] O_sdram_ba, // two banks
    output wire [3:0] O_sdram_dqm // 32/4
);

// ---- declared first, so that Gowin cannot drop them (WARN EX3638) ----
wire [127:0] keyboard;
wire [7:0]   joystick0, joystick1;
wire         cfg_reset;
wire [1:0]   cfg_volume, cfg_mapper, cfg_mega;
wire [2:0]   cfg_cart;               // the menu's cartridge mapper, 0 = guess

// cartridge loader (rtl/cart_loader.v): while it is busy the processor is held
wire         ld_busy, ld_sd_rd, ld_wr, ld_rfsh;
wire [12:0]  ld_sector;
wire [8:0]   ld_baddr;
wire [20:0]  ld_addr;
wire [7:0]   ld_data;
wire         cart_present;           // a cartridge is in the MegaRAM, in slot 1
wire [2:0]   cart_kind;
wire [7:0]   cart_mask;
wire         cart_no_scc = cart_present && cart_kind != 3'd2;
wire         cfg_scan;
wire [1:0]   comp_leds;
wire         osd_strobe, osd_start, osd_status;
wire [7:0]   osd_data;
wire [15:0]  audio_vol;
wire [7:0]   sd_image_mounted_w;
wire [63:0]  sd_image_size_w;
wire         sd_pending_w;
wire         comp_config_read;
reg          cfg_machine_reset = 1'b1;   // R, or a changed slot setting
reg          comp_reset = 1'b1;          // power-on only; never the machine's reset

// EX3638: used before their declaration in the upstream file
wire         ex_bus_clk_3m6;
wire         vdp_int;
reg  [15:0]  VrmDbi2;
wire         megaram_req, megaram_wrt;
wire [20:0]  megaram_addr;
wire         config_enable_scanlines;
reg          flash_wait_n;

wire         clk_27m;
wire         clock_locked;
wire         ex_bus_reset_n;
