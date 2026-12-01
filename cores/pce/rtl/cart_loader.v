// SPDX-License-Identifier: GPL-3.0-or-later
//
// Puts a HuCard image that the Pico has mounted in drive slot 0 into the
// ROM area of the SDRAM. Written for this project.
//
// The sector handling (remounts, ejects, abandoned transfers) is
// companion_rom_loader (porting/rtl, copied here). This module packs its bytes
// into 32 bit words, writes them through pce_sdram_bank2's SD write port and
// works out the three facts the console needs about the image:
//
//   rom_sz     the size code pce_top's mapper takes (0x28 = Street Fighter II)
//   rom_flip   a US dump with every byte bit reversed
//   the 512 byte copier header (file size bit 9) is skipped
//
// SDRAM write port: w_req is a toggle; address, data and mask are held until
// w_ack equals it. w_ack comes from the SDRAM clock, which is twice this
// clock and from the same PLL; it is registered here before use.
`default_nettype none

module cart_loader #(
    parameter integer SETTLE_BITS = 16
) (
    input  wire        clk,          // clk_sys
    input  wire        reset,        // power-on only

    // sd_card.v, slot 0
    input  wire        mounted,
    input  wire [63:0] image_size,
    output wire        sd_rstart,
    output wire [31:0] sd_rsector,
    input  wire        sd_rbusy,
    input  wire        sd_rdone,
    input  wire        sd_outen,
    input  wire [8:0]  sd_outaddr,
    input  wire [7:0]  sd_outbyte,

    // SDRAM write port (word address inside the 4 MB ROM area)
    input  wire        mem_ready,
    output reg  [19:0] w_addr,
    output reg  [31:0] w_din,
    output wire [3:0]  w_dqm,
    output reg         w_req,
    input  wire        w_ack,

    // the console
    output wire        loading,      // an image is on its way
    output wire        loaded,       // an image is complete in memory
    output reg         done,         // one clock: the load finished
    output reg  [7:0]  rom_sz,
    output reg         rom_flip
);
    // two 2 MB SDRAM banks, plus room for a copier header
    localparam [31:0] MAX_BYTES = 32'd4194304 + 32'd512;

    wire        start, valid, ready, ldr_loading, ldr_loaded;
    wire [7:0]  data;
    wire [31:0] size;

    companion_rom_loader #(
        .MAX_BYTES(MAX_BYTES), .SETTLE_BITS(SETTLE_BITS), .TAIL_CLOCKS(8'd64)
    ) loader (
        .clk(clk), .reset(reset),
        .mounted(mounted), .image_size(image_size),
        .sd_rstart(sd_rstart), .sd_rsector(sd_rsector),
        .sd_rbusy(sd_rbusy), .sd_rdone(sd_rdone), .sd_outen(sd_outen),
        .sd_outaddr(sd_outaddr), .sd_outbyte(sd_outbyte), .sd_active(),
        .loading(ldr_loading), .loaded(ldr_loaded), .start(start), .size(size),
        .rejected(), .data(data), .valid(valid), .ready(ready)
    );

    // a file no longer than a copier header holds no ROM: never run it
    wire empty = size[31:9] == 23'd0;
    assign loading = ldr_loading;
    assign loaded  = ldr_loaded && !empty;
    assign w_dqm   = 4'b0000;                 // always a whole word

    reg ack_s;
    always @(posedge clk) ack_s <= w_ack;
    wire busy = w_req != ack_s;
    assign ready = mem_ready && !busy && !start;

    reg [31:0] pos;                           // byte offset in the file
    reg [31:0] word;                          // bytes of the word being built
    wire        hdr      = size[9];
    wire [31:0] rom_len  = size - (hdr ? 32'd512 : 32'd0);
    wire        in_hdr   = hdr && pos < 32'd512;
    wire [31:0] rom_off  = pos - (hdr ? 32'd512 : 32'd0);
    wire        last     = pos == size - 32'd1;
    wire        take     = valid && ready;

    wire [31:0] word_next =
        rom_off[1:0] == 2'd0 ? {24'd0, data} :
        rom_off[1:0] == 2'd1 ? {16'd0, data, word[7:0]} :
        rom_off[1:0] == 2'd2 ? {8'd0, data, word[15:0]} :
                               {data, word[23:0]};

    // The size code the core's mapper wants: the number of 64 KB blocks for
    // the sizes that are wired specially, and Street Fighter II's bank switch
    // for anything larger than 1 MB. Everything else is mapped straight.
    function [7:0] size_code(input [31:0] n);
        if      (n == 32'h020000) size_code = 8'h02;
        else if (n == 32'h040000) size_code = 8'h04;
        else if (n == 32'h060000) size_code = 8'h06;
        else if (n == 32'h080000) size_code = 8'h08;
        else if (n == 32'h0C0000) size_code = 8'h0C;
        else if (n >  32'h100000) size_code = 8'h28;
        else                      size_code = 8'h00;
    endfunction

    // A real card's reset vector (offset 0x1FFF) is E0 or above.
    wire [7:0] reversed = {data[0], data[1], data[2], data[3],
                           data[4], data[5], data[6], data[7]};

    reg loading_d;
    always @(posedge clk) begin
        if (reset) begin
            w_req <= 1'b0;
            w_addr <= 20'd0;
            w_din <= 32'd0;
            pos <= 32'd0;
            word <= 32'd0;
            rom_sz <= 8'h00;
            rom_flip <= 1'b0;
            done <= 1'b0;
            loading_d <= 1'b0;
        end else begin
            loading_d <= ldr_loading;
            done <= loading_d && !ldr_loading;
            if (start) begin
                // a new file: a write already requested still finishes
                pos <= 32'd0;
                word <= 32'd0;
                rom_flip <= 1'b0;
                rom_sz <= size_code(rom_len);
            end else if (take) begin
                pos <= pos + 32'd1;
                if (!in_hdr) begin
                    word <= word_next;
                    if (rom_off == 32'h1FFF)
                        rom_flip <= data < 8'hE0 && reversed >= 8'hE0;
                    if (rom_off[1:0] == 2'd3 || last) begin
                        w_addr <= rom_off[21:2];
                        w_din <= word_next;
                        w_req <= ~w_req;
                    end
                end
            end
        end
    end
endmodule
`default_nettype wire
