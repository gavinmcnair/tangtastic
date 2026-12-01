// Tang Nano 20K top level of the Uzebox core: clocks, resets and pins. The
// clock set-up is UzeTang's (rtl/tang20k/uzetang_top.v, GPL-3.0-or-later,
// Copyright (C) 2026 UzeTang contributors); the pins are this project's.
//   PLL A: 135 MHz TMDS clock, /5 = 27 MHz pixel clock (720x480p)
//   PLL B: 459 MHz / 16 = 28.6875 MHz: AVR, SDRAM and the Companion side
// SPDX-License-Identifier: GPL-3.0-or-later
module uze_tn20k_top (
    input  wire        sys_clk,        // 27 MHz

    // Companion SPI
    input  wire        spi_csn,
    input  wire        spi_sck,
    input  wire        spi_mosi,
    output wire        spi_miso,
    output wire        spi_irqn,

    output wire        sd_clk,
    inout  wire        sd_cmd,
    inout  wire [3:0]  sd_dat,

    output wire [5:0]  leds_n,

    output wire        tmds_clk_p,
    output wire        tmds_clk_n,
    output wire [2:0]  tmds_d_p,
    output wire [2:0]  tmds_d_n,

    // the SDRAM in the FPGA package: Gowin connects these names by itself
    output wire        O_sdram_clk,
    output wire        O_sdram_cke,
    output wire        O_sdram_cs_n,
    output wire        O_sdram_cas_n,
    output wire        O_sdram_ras_n,
    output wire        O_sdram_wen_n,
    inout  wire [31:0] IO_sdram_dq,
    output wire [10:0] O_sdram_addr,
    output wire [1:0]  O_sdram_ba,
    output wire [3:0]  O_sdram_dqm
);
    // ------------------------------------------------------------------
    // Clocks
    // ------------------------------------------------------------------
    wire clk_tmds, clk_pix, clk_cpu, lock_a, lock_b;

    rPLL #(
        .FCLKIN("27"), .DEVICE("GW2AR-18C"),
        .DYN_IDIV_SEL("false"), .IDIV_SEL(0),
        .DYN_FBDIV_SEL("false"), .FBDIV_SEL(4),          // 27 * 5 = 135 MHz
        .DYN_ODIV_SEL("false"), .ODIV_SEL(4),            // VCO 540 MHz
        .PSDA_SEL("0000"), .DYN_DA_EN("false"), .DUTYDA_SEL("1000"),
        .CLKOUT_FT_DIR(1'b1), .CLKOUTP_FT_DIR(1'b1),
        .CLKOUT_DLY_STEP(0), .CLKOUTP_DLY_STEP(0),
        .CLKFB_SEL("internal"), .CLKOUT_BYPASS("false"), .CLKOUTP_BYPASS("false"),
        .CLKOUTD_BYPASS("false"), .DYN_SDIV_SEL(2),
        .CLKOUTD_SRC("CLKOUT"), .CLKOUTD3_SRC("CLKOUT")
    ) pll_a (
        .CLKOUT(clk_tmds), .LOCK(lock_a), .CLKOUTP(), .CLKOUTD(), .CLKOUTD3(),
        .RESET(1'b0), .RESET_P(1'b0), .CLKIN(sys_clk), .CLKFB(1'b0),
        .FBDSEL(6'd0), .IDSEL(6'd0), .ODSEL(6'd0), .PSDA(4'd0), .DUTYDA(4'd0), .FDLY(4'd0)
    );

    CLKDIV #(.DIV_MODE("5"), .GSREN("false")) pix_div (
        .CLKOUT(clk_pix), .HCLKIN(clk_tmds), .RESETN(lock_a), .CALIB(1'b0)
    );

    rPLL #(
        .FCLKIN("27"), .DEVICE("GW2AR-18C"),
        .DYN_IDIV_SEL("false"), .IDIV_SEL(0),
        .DYN_FBDIV_SEL("false"), .FBDIV_SEL(16),         // 27 * 17 = 459 MHz
        .DYN_ODIV_SEL("false"), .ODIV_SEL(2),            // VCO 918 MHz
        .PSDA_SEL("0000"), .DYN_DA_EN("false"), .DUTYDA_SEL("1000"),
        .CLKOUT_FT_DIR(1'b1), .CLKOUTP_FT_DIR(1'b1),
        .CLKOUT_DLY_STEP(0), .CLKOUTP_DLY_STEP(0),
        .CLKFB_SEL("internal"), .CLKOUT_BYPASS("false"), .CLKOUTP_BYPASS("false"),
        .CLKOUTD_BYPASS("false"), .DYN_SDIV_SEL(16),     // 459 / 16 = 28.6875 MHz
        .CLKOUTD_SRC("CLKOUT"), .CLKOUTD3_SRC("CLKOUT")
    ) pll_b (
        .CLKOUT(), .LOCK(lock_b), .CLKOUTP(), .CLKOUTD(clk_cpu), .CLKOUTD3(),
        .RESET(1'b0), .RESET_P(1'b0), .CLKIN(sys_clk), .CLKFB(1'b0),
        .FBDSEL(6'd0), .IDSEL(6'd0), .ODSEL(6'd0), .PSDA(4'd0), .DUTYDA(4'd0), .FDLY(4'd0)
    );

    // ---- resets ----
    // power on: about 36 ms after both PLLs have locked. Only this resets the
    // Companion side.
    reg [19:0] rst_cnt = 20'd0;
    reg        reset = 1'b1;
    wire       locked = lock_a & lock_b;
    always @(posedge clk_cpu or negedge locked)
        if (!locked) begin
            rst_cnt <= 20'd0;
            reset <= 1'b1;
        end else if (rst_cnt != 20'hFFFFF)
            rst_cnt <= rst_cnt + 20'd1;
        else
            reset <= 1'b0;

    reg [3:0] rst_pix_s = 4'hF;
    always @(posedge clk_pix or negedge lock_a)
        if (!lock_a) rst_pix_s <= 4'hF;
        else rst_pix_s <= {rst_pix_s[2:0], 1'b0};

    wire [31:0] dq_out;
    wire        dq_oe;
    assign IO_sdram_dq = dq_oe ? dq_out : 32'hzzzzzzzz;
    assign O_sdram_clk = ~clk_cpu;

    wire [2:0] tmds;
    wire       tmds_clock;
    wire [5:0] leds;
    assign leds_n = ~leds;

    uze_machine #(.CONFIG_FILE("../gen/config.hex")) machine (
        .clk(clk_cpu), .reset(reset),
        .clk_pix(clk_pix), .clk_pix5(clk_tmds), .rst_pix(rst_pix_s[3]),
        .spi_csn(spi_csn), .spi_sck(spi_sck), .spi_mosi(spi_mosi),
        .spi_miso(spi_miso), .spi_irqn(spi_irqn),
        .sd_clk(sd_clk), .sd_cmd(sd_cmd), .sd_dat(sd_dat),
        .sdram_cke(O_sdram_cke), .sdram_cs_n(O_sdram_cs_n),
        .sdram_ras_n(O_sdram_ras_n), .sdram_cas_n(O_sdram_cas_n),
        .sdram_we_n(O_sdram_wen_n), .sdram_addr(O_sdram_addr),
        .sdram_ba(O_sdram_ba), .sdram_dqm(O_sdram_dqm),
        .sdram_dq_out(dq_out), .sdram_dq_oe(dq_oe), .sdram_dq_in(IO_sdram_dq),
        .tmds(tmds), .tmds_clock(tmds_clock),
        .leds(leds)
    );

    // emulated LVDS, as UzeTang's Gowin build and this project's other cores
    ELVDS_OBUF tmds_bufd [2:0] (.I(tmds), .O(tmds_d_p), .OB(tmds_d_n));
    ELVDS_OBUF tmds_bufc (.I(tmds_clock), .O(tmds_clk_p), .OB(tmds_clk_n));
endmodule
