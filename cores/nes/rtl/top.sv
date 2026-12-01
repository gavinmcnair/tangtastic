// NES core for the Tang Nano 20K with a MiSTle FPGA Companion.
// The only file here with Gowin primitives (through NESTang's PLLs and
// nes2hdmi); everything else is in nes_system.v.
module top (
    input  wire sys_clk,            // 27 MHz crystal
    input  wire s1,                 // button S1 (pin 88), high when pressed
    input  wire s2,                 // button S2 (pin 87)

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

    // SDRAM inside the FPGA package; Gowin connects these by name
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

    output wire [5:0] leds_n,

    // HDMI
    output wire       tmds_clk_n,
    output wire       tmds_clk_p,
    output wire [2:0] tmds_d_n,
    output wire [2:0] tmds_d_p
);
    wire clk;       // 21.6 MHz: console and companion
    wire fclk;      // 64.8 MHz: SDRAM
    wire hclk;      // 74.25 MHz: 720p pixels
    wire hclk5;     // 371.25 MHz
    wire lock_nes, lock_hdmi;

    gowin_pll_nes pll_nes (
        .clkin(sys_clk), .clkoutd3(clk), .clkout(fclk), .clkoutp(O_sdram_clk),
        .lock(lock_nes)
    );
    gowin_pll_hdmi pll_hdmi (.clkin(sys_clk), .clkout(hclk5), .lock(lock_hdmi));

    // reset until both PLLs have locked and 4096 clocks more
    reg        resetn = 1'b0;
    reg [11:0] reset_cnt = 12'hfff;
    always @(posedge clk) begin
        if (!lock_nes || !lock_hdmi) begin
            reset_cnt <= 12'hfff;
            resetn <= 1'b0;
        end else if (reset_cnt != 12'd0)
            reset_cnt <= reset_cnt - 12'd1;
        else
            resetn <= 1'b1;
    end

    CLKDIV #(.DIV_MODE(5)) div5 (
        .CLKOUT(hclk), .HCLKIN(hclk5), .RESETN(resetn), .CALIB(1'b0)
    );

    wire [5:0]  color;
    wire [8:0]  cycle, scanline;
    wire [15:0] audio;
    wire [2:0]  status;
    wire [1:0]  screen;
    wire        overlay;
    wire [7:0]  overlay_x, overlay_y;
    wire [14:0] overlay_color;
    wire [5:0]  leds;
    assign leds_n = ~leds;

    nes_system #(.CONFIG_FILE("../gen/config.hex")) system (
        .clk(clk), .fclk(fclk), .resetn(resetn),
        .spi_csn(spi_csn), .spi_sck(spi_sck), .spi_mosi(spi_mosi),
        .spi_miso(spi_miso), .spi_irqn(spi_irqn),
        .sd_clk(sd_clk), .sd_cmd(sd_cmd), .sd_dat(sd_dat),
        .sdram_dq(IO_sdram_dq), .sdram_a(O_sdram_addr), .sdram_dqm(O_sdram_dqm),
        .sdram_ba(O_sdram_ba), .sdram_cs_n(O_sdram_cs_n),
        .sdram_we_n(O_sdram_wen_n), .sdram_ras_n(O_sdram_ras_n),
        .sdram_cas_n(O_sdram_cas_n), .sdram_cke(O_sdram_cke),
        // as in MiSTle's cores: S1 opens the overlay, S2 held 2 s restarts the Pico
        .buttons({s1, s2}),
        .color(color), .cycle(cycle), .scanline(scanline), .audio(audio),
        .status(status), .screen(screen),
        .pclk(hclk), .overlay_x(overlay_x), .overlay_y(overlay_y),
        .overlay(overlay), .overlay_color(overlay_color),
        .leds(leds)
    );

    nes2hdmi hdmi_out (
        .clk(clk), .resetn(resetn),
        .color(color), .cycle(cycle), .scanline(scanline), .sample(audio),
        .aspect_8x7(1'b0), .status(status), .screen(screen),
        .overlay(overlay), .overlay_x(overlay_x), .overlay_y(overlay_y),
        .overlay_color(overlay_color),
        .clk_pixel(hclk), .clk_5x_pixel(hclk5),
        .tmds_clk_n(tmds_clk_n), .tmds_clk_p(tmds_clk_p),
        .tmds_d_n(tmds_d_n), .tmds_d_p(tmds_d_p)
    );
endmodule
