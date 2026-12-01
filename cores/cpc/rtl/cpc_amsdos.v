// cpc_amsdos.v -- is the internal AMSDOS ROM (upper ROM 7) visible?
//
// OSD "AMSDOS": 0 = Off, 1 = On, 2 = Auto. Auto is On for the 6128 and 664.
// For the 464, upstream's Auto is always Off (tape machine), so a disk game
// started from the menu finds no disk commands. Here Auto is On for a 464 too
// when a disk image is in drive A or B, as with the disk drive add-on that a
// 464 owner who has disks would have. Without a disk it stays Off, so tapes
// load as before.
//
// The disk is looked at only while the CPC is in reset: the firmware searches
// for upper ROMs when it starts, and taking ROM 7 away from a running program
// (disk ejected) would crash it. A disk put into a running 464 therefore needs
// a Reset, as a ROM does.
`default_nettype none

module cpc_amsdos (
    input  wire        clk,
    input  wire        reset,
    input  wire  [1:0] sel,          // OSD value
    input  wire  [1:0] model,        // 0 = 6128, 1 = 664, 2 = 464
    input  wire        cpc_reset,    // 1 while the CPC is held in reset
    input  wire  [1:0] mount,        // one-cycle pulse: drive A / B image changed
    input  wire [31:0] mount_size,   // its size, 0 = ejected
    output wire        enable
);
    reg [1:0] inserted = 2'b00;
    reg       seen = 1'b0;           // a disk was in a drive during the last reset

    always @(posedge clk) begin
        if (reset) begin
            inserted <= 2'b00;
            seen     <= 1'b0;
        end else begin
            if (mount[0]) inserted[0] <= |mount_size;
            if (mount[1]) inserted[1] <= |mount_size;
            if (cpc_reset) seen <= |inserted;
        end
    end

    assign enable = sel[1] ? (model != 2'd2 || seen) : sel[0];
endmodule

`default_nettype wire
