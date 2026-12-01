// Clocks for the Data East (NanoDeco) core on the Tang Nano 20K, 27 MHz crystal.
// From upstream's src/tang_pll.v (GPL-3.0), without the unused 24 MHz output.
// The SDRAM chip clock is clk48 inverted (180 degrees, the phase upstream's
// sdram_cal.v holds), made by the clock pin's output DDR cell as pce/ and
// MiSTer do, instead of the PLL's shifted output: its delay to the pad is then
// the one the constraints use and that pce/ has proved on this board.
//
// PLL A: 27 * 16/9 = 48 MHz (VCO 768 MHz): game, SDRAM controller, system side.
// PLL B: 27 * 14/3 = 126 MHz (VCO 1008 MHz) HDMI serial clock, / 5 = 25.2 MHz
//        pixel clock (640x480 at 60 Hz).
// 25.2 MHz / 48 MHz = 21/40 exactly: the game's pixel enable locks to HDMI.
module nd_pll(
    input  clk27,
    output clk48,
    output clk48_sdram,
    output clk_tmds,
    output clk_pixel,
    output locked
);

wire lock_a, lock_b;
wire gnd = 1'b0;
assign locked = lock_a & lock_b;

rPLL #(
    .FCLKIN         ( "27"      ),
    .DYN_IDIV_SEL   ( "false"   ),
    .IDIV_SEL       ( 8         ),  // /9
    .DYN_FBDIV_SEL  ( "false"   ),
    .FBDIV_SEL      ( 15        ),  // *16
    .DYN_ODIV_SEL   ( "false"   ),
    .ODIV_SEL       ( 16        ),
    .PSDA_SEL       ( "0000"    ),
    .DYN_DA_EN      ( "false"   ),
    .DUTYDA_SEL     ( "1000"    ),  // 50 % duty
    .CLKOUT_FT_DIR  ( 1'b1      ),
    .CLKOUTP_FT_DIR ( 1'b1      ),
    .CLKOUT_DLY_STEP( 0         ),
    .CLKOUTP_DLY_STEP(0         ),
    .CLKFB_SEL      ( "internal"),
    .CLKOUT_BYPASS  ( "false"   ),
    .CLKOUTP_BYPASS ( "false"   ),
    .CLKOUTD_BYPASS ( "false"   ),
    .DYN_SDIV_SEL   ( 2         ),
    .CLKOUTD_SRC    ( "CLKOUT"  ),
    .CLKOUTD3_SRC   ( "CLKOUT"  ),
    .DEVICE         ( "GW2AR-18C")
) u_pll_game (
    .CLKOUT  ( clk48        ),
    .LOCK    ( lock_a       ),
    .CLKOUTP (              ),
    .CLKOUTD (              ),
    .CLKOUTD3(              ),
    .RESET   ( gnd          ),
    .RESET_P ( gnd          ),
    .CLKIN   ( clk27        ),
    .CLKFB   ( gnd          ),
    .FBDSEL  ( 6'd0         ),
    .IDSEL   ( 6'd0         ),
    .ODSEL   ( 6'd0         ),
    .PSDA    ( 4'd0         ),
    .DUTYDA  ( 4'd0         ),
    .FDLY    ( 4'd0         )
);

// D0 goes out while clk48 is high, D1 while it is low
ODDR u_ck(
    .Q0 ( clk48_sdram ),
    .Q1 (             ),
    .D0 ( 1'b0        ),
    .D1 ( 1'b1        ),
    .TX ( 1'b0        ),
    .CLK( clk48       )
);

rPLL #(
    .FCLKIN         ( "27"      ),
    .DYN_IDIV_SEL   ( "false"   ),
    .IDIV_SEL       ( 2         ),  // /3
    .DYN_FBDIV_SEL  ( "false"   ),
    .FBDIV_SEL      ( 13        ),  // *14
    .DYN_ODIV_SEL   ( "false"   ),
    .ODIV_SEL       ( 8         ),
    .PSDA_SEL       ( "0000"    ),
    .DYN_DA_EN      ( "false"   ),
    .DUTYDA_SEL     ( "1000"    ),
    .CLKOUT_FT_DIR  ( 1'b1      ),
    .CLKOUTP_FT_DIR ( 1'b1      ),
    .CLKOUT_DLY_STEP( 0         ),
    .CLKOUTP_DLY_STEP(0         ),
    .CLKFB_SEL      ( "internal"),
    .CLKOUT_BYPASS  ( "false"   ),
    .CLKOUTP_BYPASS ( "false"   ),
    .CLKOUTD_BYPASS ( "false"   ),
    .DYN_SDIV_SEL   ( 2         ),
    .CLKOUTD_SRC    ( "CLKOUT"  ),
    .CLKOUTD3_SRC   ( "CLKOUT"  ),
    .DEVICE         ( "GW2AR-18C")
) u_pll_hdmi (
    .CLKOUT  ( clk_tmds     ),
    .LOCK    ( lock_b       ),
    .CLKOUTP (              ),
    .CLKOUTD (              ),
    .CLKOUTD3(              ),
    .RESET   ( gnd          ),
    .RESET_P ( gnd          ),
    .CLKIN   ( clk27        ),
    .CLKFB   ( gnd          ),
    .FBDSEL  ( 6'd0         ),
    .IDSEL   ( 6'd0         ),
    .ODSEL   ( 6'd0         ),
    .PSDA    ( 4'd0         ),
    .DUTYDA  ( 4'd0         ),
    .FDLY    ( 4'd0         )
);

CLKDIV #(.DIV_MODE("5"), .GSREN("false")) u_div5(
    .CLKOUT ( clk_pixel ),
    .HCLKIN ( clk_tmds  ),
    .RESETN ( lock_b    ),
    .CALIB  ( 1'b0      )
);

endmodule
