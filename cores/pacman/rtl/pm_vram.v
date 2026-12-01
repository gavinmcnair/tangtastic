// The 4 KB main RAM (video RAM, colour RAM, work RAM), two ports: the CPU's
// (read and write) and the video's (read). It takes the place of Gowin's IP
// "ram" (tangnano9k/src/gowin_dpb/ram.v of the upstream project) under the same
// name and ports, written so that any synthesiser can infer it.
// SPDX-License-Identifier: GPL-3.0-only
module ram (
    output reg  [7:0]  douta,
    output reg  [7:0]  doutb,
    input  wire        clka,
    input  wire        ocea,
    input  wire        cea,
    input  wire        reseta,
    input  wire        wrea,
    input  wire        clkb,
    input  wire        oceb,
    input  wire        ceb,
    input  wire        resetb,
    input  wire        wreb,
    input  wire [11:0] ada,
    input  wire [7:0]  dina,
    input  wire [11:0] adb,
    input  wire [7:0]  dinb
);
    // One true two port RAM in the "normal" write mode (the port keeps its last
    // read while it writes), the pattern the Arcade core's Donkey Kong build
    // (rtl/dkong/dpram.v) places on this chip. Two copies written alike, each a
    // plain one write one read RAM, were tried first: Gowin then asked for a
    // write mode (2'b10) the chip does not have (PA2122).
    reg [7:0] mem [0:4095];
    always @(posedge clka)
        if (cea) begin
            if (wrea) mem[ada] <= dina;
            else douta <= mem[ada];
        end
    always @(posedge clkb) if (ceb) doutb <= mem[adb];
endmodule
