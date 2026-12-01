// SPDX-License-Identifier: GPL-3.0-only
// 27 MHz -> 371.25 MHz (5 x the 74.25 MHz pixel clock): 27 * 55 / 4.
// Settings as used for 720p on this board by loader/rtl/pll_hdmi.v.
module pll_hdmi (
    input  wire clkin,
    output wire clkout,
    output wire lock
);
    rPLL #(
        .FCLKIN("27"),
        .DYN_IDIV_SEL("false"),  .IDIV_SEL(3),
        .DYN_FBDIV_SEL("false"), .FBDIV_SEL(54),
        .DYN_ODIV_SEL("false"),  .ODIV_SEL(2),
        .DYN_DA_EN("false"),     .PSDA_SEL("0000"), .DUTYDA_SEL("1000"),
        .DYN_SDIV_SEL(2),
        .CLKFB_SEL("internal"),
        .CLKOUT_BYPASS("false"), .CLKOUTP_BYPASS("false"), .CLKOUTD_BYPASS("false"),
        .CLKOUTD_SRC("CLKOUT"),  .CLKOUTD3_SRC("CLKOUT"),
        .CLKOUT_FT_DIR(1'b1),    .CLKOUTP_FT_DIR(1'b1),
        .CLKOUT_DLY_STEP(0),     .CLKOUTP_DLY_STEP(0),
        .DEVICE("GW2AR-18C")
    ) pll (
        .CLKOUT(clkout), .LOCK(lock), .CLKOUTP(), .CLKOUTD(), .CLKOUTD3(),
        .RESET(1'b0), .RESET_P(1'b0), .CLKIN(clkin), .CLKFB(1'b0),
        .FBDSEL(6'd0), .IDSEL(6'd0), .ODSEL(6'd0),
        .PSDA(4'd0), .DUTYDA(4'd0), .FDLY(4'd0)
    );
endmodule

// The machine's clock: 27 MHz * 27 / 7 = 104.14 MHz, halved on CLKOUTD to
// 52.07 MHz (the MiSTer core runs at 52 MHz: 0.14 % fast).
module pll_sys (
    input  wire clkin,
    output wire clk_sys,
    output wire lock
);
    wire clkout;
    rPLL #(
        .FCLKIN("27"),
        .DYN_IDIV_SEL("false"),  .IDIV_SEL(6),
        .DYN_FBDIV_SEL("false"), .FBDIV_SEL(26),
        .DYN_ODIV_SEL("false"),  .ODIV_SEL(8),
        .DYN_DA_EN("false"),     .PSDA_SEL("0000"), .DUTYDA_SEL("1000"),
        .DYN_SDIV_SEL(2),
        .CLKFB_SEL("internal"),
        .CLKOUT_BYPASS("false"), .CLKOUTP_BYPASS("false"), .CLKOUTD_BYPASS("false"),
        .CLKOUTD_SRC("CLKOUT"),  .CLKOUTD3_SRC("CLKOUT"),
        .CLKOUT_FT_DIR(1'b1),    .CLKOUTP_FT_DIR(1'b1),
        .CLKOUT_DLY_STEP(0),     .CLKOUTP_DLY_STEP(0),
        .DEVICE("GW2AR-18C")
    ) pll (
        .CLKOUT(clkout), .LOCK(lock), .CLKOUTP(), .CLKOUTD(clk_sys), .CLKOUTD3(),
        .RESET(1'b0), .RESET_P(1'b0), .CLKIN(clkin), .CLKFB(1'b0),
        .FBDSEL(6'd0), .IDSEL(6'd0), .ODSEL(6'd0),
        .PSDA(4'd0), .DUTYDA(4'd0), .FDLY(4'd0)
    );
endmodule
