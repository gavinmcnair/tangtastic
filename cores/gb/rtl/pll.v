// The two PLLs (Gowin rPLL), all from the 27 MHz crystal.

// 371.25 MHz = 5 x the 74.25 MHz pixel clock: 27 * 55 / 4. The settings the
// loader core uses on this board (from SNESTang's Nano 20K build).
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

// 135 MHz = 5 x 27 MHz for the 720x480 build: 27 * 5 (open-pocket-gbc).
module pll_hdmi480 (
    input  wire clkin,
    output wire clkout,
    output wire lock
);
    rPLL #(
        .FCLKIN("27"), .IDIV_SEL(0), .FBDIV_SEL(4), .ODIV_SEL(4),
        .DEVICE("GW2AR-18C")
    ) pll (
        .CLKOUT(clkout), .LOCK(lock), .CLKOUTP(), .CLKOUTD(), .CLKOUTD3(),
        .RESET(1'b0), .RESET_P(1'b0), .CLKIN(clkin), .CLKFB(1'b0),
        .FBDSEL(6'd0), .IDSEL(6'd0), .ODSEL(6'd0),
        .PSDA(4'd0), .DUTYDA(4'd0), .FDLY(4'd0)
    );
endmodule

// 33.75 MHz Game Boy clk_sys (27 * 5 / 4) and the same shifted by 180 degrees
// for the SDRAM chip (open-pocket-gbc's pll_gb.v, device name corrected).
module pll_gb (
    input  wire clock_in,
    output wire clk_sys,
    output wire clk_sys_p,
    output wire locked
);
    rPLL #(
        .FCLKIN("27"), .IDIV_SEL(3), .FBDIV_SEL(4), .ODIV_SEL(16),
        .PSDA_SEL("1000"), .DUTYDA_SEL("1000"),
        .DEVICE("GW2AR-18C")
    ) pll (
        .CLKOUT(clk_sys), .CLKOUTP(clk_sys_p), .LOCK(locked),
        .CLKOUTD(), .CLKOUTD3(), .RESET(1'b0), .RESET_P(1'b0), .CLKIN(clock_in),
        .CLKFB(1'b0), .FBDSEL(6'd0), .IDSEL(6'd0), .ODSEL(6'd0),
        .PSDA(4'd0), .DUTYDA(4'd0), .FDLY(4'd0)
    );
endmodule
