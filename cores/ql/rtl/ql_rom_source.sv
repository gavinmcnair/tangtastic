// Where the QL ROM comes from. There is none in the core: it is a file on the
// card, either one chosen as "QL ROM" (drive slot 2), or the first 48 KiB of
// the file in the Microdrive slot (slot 0). That slot takes
//     a cartridge              174930 bytes
//     a ROM and a cartridge    49152 + 174930 bytes
//     a ROM alone              49152 bytes (drive empty)
// A ROM chosen in slot 2 wins. The one in slot 0 is read only if no ROM has
// been read since the core started (or after the chosen one is removed), so
// that changing cartridges does not restart the QL. This module stands between
// the slots' mount events and upstream's Microdrive stream and ROM loader.
// SPDX-License-Identifier: GPL-3.0-or-later
module ql_rom_source #(
    parameter [63:0] ROM_BYTES = 64'd49152,
    parameter [63:0] MDV_BYTES = 64'd174930
) (
    input  wire        clk,
    input  wire        reset,
    input  wire        run,             // the system has released the QL

    // the card's drive slots 0 and 2: pulse, size valid; size 0: ejected
    input  wire        cart_mounted,
    input  wire [63:0] cart_size,
    input  wire        card_mounted,
    input  wire [63:0] card_size,

    // to the Microdrive
    output reg         mdv_mounted,     // pulse, a cycle after mdv_size
    output reg  [63:0] mdv_size,
    output reg  [31:0] mdv_offset,      // sectors before the cartridge

    // the ROM loader
    input  wire        loader_loading,
    output reg         loader_mounted,  // pulse, a cycle after loader_size
    output reg  [63:0] loader_size,
    output reg         from_cart        // 1: its sectors come from slot 0
);
    reg        cart_rom;                // slot 0 holds a file with a ROM
    reg        card_rom;                // slot 2 holds a file
    reg        card_waiting;            // which the loader has not had
    reg [63:0] card_size_held;
    reg        given;                   // the loader has been given a ROM
    reg        gone;                    // the chosen file in use was ejected
    reg        mdv_announce, announce;
    reg [3:0]  settle;                  // until the loader shows "loading"

    wire idle = !loader_loading && !announce && settle == 4'd0 &&
                !loader_mounted;
    wire with_cart = cart_size == ROM_BYTES + MDV_BYTES;
    wire rom_only = cart_size == ROM_BYTES;

    always @(posedge clk) begin
        loader_mounted <= announce;
        announce <= 1'b0;
        mdv_mounted <= mdv_announce;
        mdv_announce <= 1'b0;
        if (reset) begin
            cart_rom <= 1'b0;
            card_rom <= 1'b0;
            card_waiting <= 1'b0;
            card_size_held <= 64'd0;
            given <= 1'b0;
            gone <= 1'b0;
            from_cart <= 1'b0;
            loader_size <= 64'd0;
            loader_mounted <= 1'b0;
            mdv_mounted <= 1'b0;
            mdv_size <= 64'd0;
            mdv_offset <= 32'd0;
            settle <= 4'd0;
        end else begin
            if (settle != 4'd0)
                settle <= settle - 4'd1;
            if (loader_mounted)
                settle <= 4'd15;

            if (cart_mounted) begin
                cart_rom <= with_cart || rom_only;
                mdv_size <= with_cart ? MDV_BYTES :
                            rom_only ? 64'd0 : cart_size;
                mdv_offset <= with_cart ? ROM_BYTES[40:9] : 32'd0;
                mdv_announce <= 1'b1;
            end

            if (card_waiting && idle) begin
                card_waiting <= 1'b0;
                from_cart <= 1'b0;
                given <= 1'b1;
                loader_size <= card_size_held;
                announce <= 1'b1;
            end else if (!given && cart_rom && !card_rom && idle) begin
                from_cart <= 1'b1;
                given <= 1'b1;
                loader_size <= ROM_BYTES;
                announce <= 1'b1;
            end

            // The system ejects before it mounts, so a size of 0 only marks
            // the chosen ROM as gone; the cartridge file's ROM replaces it if
            // nothing else has arrived when the QL is next held in reset.
            if (gone && !run) begin
                gone <= 1'b0;
                if (cart_rom)
                    given <= 1'b0;
            end
            if (card_mounted) begin
                card_rom <= card_size != 64'd0;
                if (card_size != 64'd0) begin
                    card_waiting <= 1'b1;
                    card_size_held <= card_size;
                    gone <= 1'b0;
                end else begin
                    card_waiting <= 1'b0;
                    if (card_rom && !from_cart)
                        gone <= 1'b1;
                end
            end
        end
    end

endmodule
