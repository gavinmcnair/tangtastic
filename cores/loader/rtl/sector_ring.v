// Four 512 byte sector buffers in one block RAM, seen from two sides: sd_card.v.
// The primitive as in MiSTeryNano's sector_dpram (Gowin's IP tool), with the two
// upper address bits used. Simulation: sim/sector_dpram_sim.v.
module sector_ring (
    input  wire        clka,
    input  wire [10:0] ada,
    input  wire        wrea,
    input  wire [7:0]  dina,
    output wire [7:0]  douta,
    input  wire        clkb,
    input  wire [10:0] adb,
    input  wire        wreb,
    input  wire [7:0]  dinb,
    output wire [7:0]  doutb
);
    wire [7:0] spare_a, spare_b;
    DPB dpb_inst_0 (
        .DOA({spare_a, douta}),
        .DOB({spare_b, doutb}),
        .CLKA(clka), .OCEA(1'b1), .CEA(1'b1), .RESETA(1'b0), .WREA(wrea),
        .CLKB(clkb), .OCEB(1'b1), .CEB(1'b1), .RESETB(1'b0), .WREB(wreb),
        .BLKSELA(3'b000), .BLKSELB(3'b000),
        .ADA({ada, 3'b000}),
        .DIA({8'h00, dina}),
        .ADB({adb, 3'b000}),
        .DIB({8'h00, dinb})
    );
    defparam dpb_inst_0.READ_MODE0 = 1'b0;
    defparam dpb_inst_0.READ_MODE1 = 1'b0;
    defparam dpb_inst_0.WRITE_MODE0 = 2'b00;
    defparam dpb_inst_0.WRITE_MODE1 = 2'b00;
    defparam dpb_inst_0.BIT_WIDTH_0 = 8;
    defparam dpb_inst_0.BIT_WIDTH_1 = 8;
    defparam dpb_inst_0.BLK_SEL_0 = 3'b000;
    defparam dpb_inst_0.BLK_SEL_1 = 3'b000;
    defparam dpb_inst_0.RESET_MODE = "SYNC";
endmodule
