// 512 x 8 true dual port RAM, in the shape MiSTle's sd_card.v instantiates
// (it normally gets a Gowin IP block of this name). Written for this project;
// inferred as block RAM by Gowin and simulated by Icarus as it stands.
module sector_dpram (
    input  wire       clka,
    input  wire       reseta,
    input  wire       cea,
    input  wire       ocea,
    input  wire [8:0] ada,
    input  wire       wrea,
    input  wire [7:0] dina,
    output reg  [7:0] douta,
    input  wire       clkb,
    input  wire       resetb,
    input  wire       ceb,
    input  wire       oceb,
    input  wire [8:0] adb,
    input  wire       wreb,
    input  wire [7:0] dinb,
    output reg  [7:0] doutb
);
    reg [7:0] mem [0:511];

    always @(posedge clka)
        if (cea) begin
            if (wrea) mem[ada] <= dina;
            else douta <= mem[ada];
        end

    always @(posedge clkb)
        if (ceb) begin
            if (wreb) mem[adb] <= dinb;
            else doutb <= mem[adb];
        end
endmodule
