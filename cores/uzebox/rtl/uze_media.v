// Everything between the Companion's drive images and the console.
// Written for this project (Uzebox port of UzeTang).
// SPDX-License-Identifier: GPL-3.0-or-later
//
//  drive 0  the game. What it is, is read from its first sector:
//             "UZEBOX" at byte 0: a .uze file. The program (from byte 512) is
//             written into the AVR's flash and the console starts at 0.
//             anything else: an SD card image. The flash is erased, the
//             console starts Bootloader5 and sees the image as its card
//             (uze_sdcard.v).
//  drive 1  the EEPROM, a file of 2048 bytes (optional). Read when mounted,
//             written back after the game has stopped writing the EEPROM, and
//             when the menu is opened.
//
// One sector request at a time. A request that has been given to sd_card is
// never abandoned: if its result is no longer wanted it is still waited for
// and then ignored. There are no time limits.
module uze_media #(
    parameter SETTLE_BITS = 16,      // pause between a mount and its first read
    parameter FLUSH_BITS  = 25       // quiet time before the EEPROM is saved
) (
    input  wire        clk,
    input  wire        reset,        // power on only

    // sd_card
    input  wire [7:0]  image_mounted,
    input  wire [63:0] image_size,
    output wire [1:0]  sd_rstart,
    output wire [1:0]  sd_wstart,
    output reg  [31:0] sd_rsector,
    input  wire        sd_rbusy,
    input  wire        sd_rdone,
    input  wire        sd_outen,
    input  wire [8:0]  sd_outaddr,
    input  wire [7:0]  sd_outbyte,
    output wire [7:0]  sd_inbyte,

    // AVR flash, written while the console is held
    output reg         ld_we,
    output reg  [14:0] ld_addr,      // word address
    output reg  [15:0] ld_data,

    // AVR EEPROM, second port
    output wire [10:0] ee_addr,
    output wire        ee_we,
    output wire [7:0]  ee_wdata,
    input  wire [7:0]  ee_rdata,
    input  wire        ee_dirtied,   // pulse: the console wrote the EEPROM
    input  wire        flush_now,    // pulse: the menu was opened

    // console
    output wire        hold,         // keep it in reset
    output reg         boot_loader,  // 1: start at Bootloader5, 0: at the game

    // emulated card
    output reg         card_present,
    output reg  [31:0] card_blocks,
    input  wire        card_rd,      // pulses
    input  wire        card_wr,
    input  wire [31:0] card_lba,
    input  wire        card_abort,
    output reg         card_done,
    input  wire [8:0]  buf_addr,
    input  wire        buf_we,
    input  wire [7:0]  buf_wdata,
    output reg  [7:0]  buf_q,

    // status
    output wire        busy_led,
    output wire        game_loaded,
    output wire        save_present_o
);
    localparam J_IDLE    = 4'd0,
               J_CLEAR   = 4'd1,     // erase the game area of the flash
               J_SETTLE  = 4'd2,
               J_SNIFF   = 4'd3,     // read sector 0 of the game
               J_PROG    = 4'd4,     // program sectors into the flash
               J_SAVE_LD = 4'd5,
               J_SAVE_WR = 4'd6,
               J_CARD_RD = 4'd7,
               J_CARD_WR = 4'd8;

    localparam [14:0] APP_WORDS = 15'h7800;    // below the boot section
    localparam [31:0] APP_BYTES = 32'h0000F000;

    reg [3:0]  job;

    // pending work
    reg        g_pending, s_pending, c_rd_pending, c_wr_pending;
    reg        g_busy;
    reg [31:0] g_size, s_size;
    reg [31:0] c_lba, c_wlba;
    reg        c_stale;
    reg        save_present;
    reg        loaded;

    // the sector request
    reg        req;                 // asked, not yet accepted
    reg        inflight;            // accepted or asked, not yet finished
    reg        req_wr;
    reg        req_slot;
    reg        issued;              // this job step has issued its request

    reg [14:0] clr_addr;
    reg [SETTLE_BITS-1:0] settle;
    reg [47:0] magic;
    reg [31:0] prog_size;           // bytes still wanted
    reg [7:0]  low_byte;
    reg [31:0] byte_pos;            // offset in the program of the next byte
    reg [1:0]  s_sector;

    reg        dirty;
    reg [FLUSH_BITS-1:0] quiet;
    reg        flush_req;

    assign sd_rstart = {2{req & ~req_wr}} & {req_slot, ~req_slot};
    assign sd_wstart = {2{req &  req_wr}} & {req_slot, ~req_slot};

    assign hold = g_pending | g_busy | s_pending | (job == J_SAVE_LD);
    assign busy_led = inflight;
    assign game_loaded = loaded;
    assign save_present_o = save_present;

    // ---------------- the 512 byte block buffer of the emulated card ------
    reg [7:0] buffer [0:511];
    wire      card_fill = job == J_CARD_RD && sd_outen && !c_stale && !g_pending;
    wire      bw        = card_fill | buf_we;
    wire [8:0] bwa      = card_fill ? sd_outaddr : buf_addr;
    wire [7:0] bwd      = card_fill ? sd_outbyte : buf_wdata;
    wire [8:0] bra      = (job == J_CARD_WR) ? sd_outaddr : buf_addr;
    always @(posedge clk) begin
        if (bw) buffer[bwa] <= bwd;
        buf_q <= buffer[bra];
    end

    // ---------------- EEPROM ----------------
    assign ee_addr  = {s_sector, sd_outaddr};
    assign ee_we    = job == J_SAVE_LD && sd_outen;
    assign ee_wdata = sd_outbyte;
    assign sd_inbyte = req_slot ? ee_rdata : buf_q;

    wire mount0 = image_mounted[0];
    wire mount1 = image_mounted[1];
    // an operation ends
    wire op_done = inflight && sd_rdone;

    always @(posedge clk) begin
        ld_we <= 1'b0;
        card_done <= 1'b0;

        if (reset) begin
            job <= J_IDLE;
            g_pending <= 1'b0; s_pending <= 1'b0;
            c_rd_pending <= 1'b0; c_wr_pending <= 1'b0;
            g_busy <= 1'b0; g_size <= 32'd0; s_size <= 32'd0;
            c_stale <= 1'b0; save_present <= 1'b0; loaded <= 1'b0;
            req <= 1'b0; inflight <= 1'b0; req_wr <= 1'b0; req_slot <= 1'b0;
            issued <= 1'b0; sd_rsector <= 32'd0;
            boot_loader <= 1'b1; card_present <= 1'b0; card_blocks <= 32'd0;
            dirty <= 1'b0; quiet <= 0; flush_req <= 1'b0;
            clr_addr <= 15'd0; settle <= 0; s_sector <= 2'd0;
        end else begin
            if (req && sd_rbusy) req <= 1'b0;
            if (op_done) begin
                req <= 1'b0;
                inflight <= 1'b0;
            end

            // ---------------- EEPROM bookkeeping ----------------
            if (ee_dirtied) begin
                dirty <= 1'b1;
                quiet <= 0;
            end else if (dirty && !(&quiet))
                quiet <= quiet + 1'b1;
            if (flush_now && dirty) flush_req <= 1'b1;

            // ---------------- the jobs ----------------
            case (job)
            J_IDLE: begin
                issued <= 1'b0;
                if (g_pending) begin
                    g_pending <= 1'b0;
                    g_busy <= 1'b1;
                    card_present <= 1'b0;
                    loaded <= 1'b0;
                    c_rd_pending <= 1'b0;
                    c_wr_pending <= 1'b0;
                    clr_addr <= 15'd0;
                    job <= J_CLEAR;
                end else if (s_pending) begin
                    s_pending <= 1'b0;
                    s_sector <= 2'd0;
                    save_present <= 1'b0;
                    dirty <= 1'b0;
                    flush_req <= 1'b0;
                    settle <= 0;
                    job <= J_SAVE_LD;
                end else if (c_wr_pending) begin
                    c_wr_pending <= 1'b0;
                    job <= J_CARD_WR;
                end else if (c_rd_pending) begin
                    c_rd_pending <= 1'b0;
                    c_stale <= 1'b0;
                    job <= J_CARD_RD;
                end else if (save_present && dirty && (flush_req || &quiet)) begin
                    dirty <= 1'b0;
                    flush_req <= 1'b0;
                    s_sector <= 2'd0;
                    job <= J_SAVE_WR;
                end
            end

            J_CLEAR: begin
                ld_we <= 1'b1;
                ld_addr <= clr_addr;
                ld_data <= 16'hFFFF;
                clr_addr <= clr_addr + 15'd1;
                if (clr_addr == APP_WORDS - 15'd1) begin
                    settle <= 0;
                    job <= J_SETTLE;
                end
                if (g_pending) job <= J_IDLE;      // another game: again
            end

            J_SETTLE: begin
                settle <= settle + 1'b1;
                if (&settle) begin
                    issued <= 1'b0;
                    byte_pos <= 32'd0;
                    magic <= 48'd0;
                    job <= J_SNIFF;
                end
                if (g_pending) job <= J_IDLE;
            end

            J_SNIFF: begin
                if (!issued) begin
                    issued <= 1'b1;
                    req <= 1'b1; inflight <= 1'b1;
                    req_wr <= 1'b0; req_slot <= 1'b0;
                    sd_rsector <= 32'd0;
                end
                if (sd_outen && inflight) begin
                    if (sd_outaddr < 9'd6) magic <= {magic[39:0], sd_outbyte};
                    // program size, little endian, at byte 8
                    if (sd_outaddr == 9'd8)  prog_size[7:0]   <= sd_outbyte;
                    if (sd_outaddr == 9'd9)  prog_size[15:8]  <= sd_outbyte;
                    if (sd_outaddr == 9'd10) prog_size[23:16] <= sd_outbyte;
                    if (sd_outaddr == 9'd11) prog_size[31:24] <= sd_outbyte;
                end
                if (issued && op_done) begin
                    issued <= 1'b0;
                    if (g_pending)
                        job <= J_IDLE;
                    else if (magic == "UZEBOX" && g_size > 32'd512) begin
                        boot_loader <= 1'b0;
                        // what the file really holds, at most the game area
                        if (prog_size == 32'd0 || prog_size > g_size - 32'd512)
                            prog_size <= (g_size - 32'd512 > APP_BYTES) ?
                                         APP_BYTES : g_size - 32'd512;
                        else if (prog_size > APP_BYTES)
                            prog_size <= APP_BYTES;
                        sd_rsector <= 32'd1;
                        job <= J_PROG;
                    end else begin
                        // a card image
                        boot_loader <= 1'b1;
                        card_present <= g_size >= 32'd512;
                        card_blocks <= {9'd0, g_size[31:9]};
                        g_busy <= 1'b0;
                        loaded <= 1'b1;
                        job <= J_IDLE;
                    end
                end
            end

            J_PROG: begin
                if (!issued) begin
                    issued <= 1'b1;
                    req <= 1'b1; inflight <= 1'b1;
                    req_wr <= 1'b0; req_slot <= 1'b0;
                end
                if (sd_outen && inflight && !g_pending && byte_pos < prog_size) begin
                    byte_pos <= byte_pos + 32'd1;
                    if (!byte_pos[0]) begin
                        low_byte <= sd_outbyte;
                        if (byte_pos + 32'd1 == prog_size) begin
                            ld_we <= 1'b1;
                            ld_addr <= byte_pos[15:1];
                            ld_data <= {8'hFF, sd_outbyte};
                        end
                    end else begin
                        ld_we <= 1'b1;
                        ld_addr <= byte_pos[15:1];
                        ld_data <= {sd_outbyte, low_byte};
                    end
                end
                if (issued && op_done) begin
                    issued <= 1'b0;
                    if (g_pending)
                        job <= J_IDLE;
                    else if (byte_pos >= prog_size) begin
                        g_busy <= 1'b0;
                        loaded <= 1'b1;
                        job <= J_IDLE;
                    end else
                        sd_rsector <= sd_rsector + 32'd1;
                end
            end

            J_SAVE_LD: begin
                if (!issued) begin
                    settle <= settle + 1'b1;
                    if (&settle) begin
                        issued <= 1'b1;
                        req <= 1'b1; inflight <= 1'b1;
                        req_wr <= 1'b0; req_slot <= 1'b1;
                        sd_rsector <= {30'd0, s_sector};
                    end
                end
                if (issued && op_done) begin
                    issued <= 1'b0;
                    settle <= {SETTLE_BITS{1'b1}};
                    s_sector <= s_sector + 2'd1;
                    if (s_pending || g_pending)
                        begin
                            // start again later: a game goes first
                            if (!s_pending) s_pending <= 1'b1;
                            job <= J_IDLE;
                        end
                    else if (s_sector == 2'd3) begin
                        save_present <= 1'b1;
                        dirty <= 1'b0;
                        job <= J_IDLE;
                    end
                end
            end

            J_SAVE_WR: begin
                if (!issued) begin
                    issued <= 1'b1;
                    req <= 1'b1; inflight <= 1'b1;
                    req_wr <= 1'b1; req_slot <= 1'b1;
                    sd_rsector <= {30'd0, s_sector};
                end
                if (issued && op_done) begin
                    issued <= 1'b0;
                    s_sector <= s_sector + 2'd1;
                    // a new save file: the old one is gone
                    if (s_sector == 2'd3 || s_pending) job <= J_IDLE;
                end
            end

            J_CARD_RD, J_CARD_WR: begin
                if (!issued) begin
                    if (g_pending || !card_present)
                        job <= J_IDLE;
                    else begin
                        issued <= 1'b1;
                        req <= 1'b1; inflight <= 1'b1;
                        req_wr <= job == J_CARD_WR; req_slot <= 1'b0;
                        sd_rsector <= (job == J_CARD_WR) ? c_wlba : c_lba;
                    end
                end
                if (issued && op_done) begin
                    issued <= 1'b0;
                    if (!(job == J_CARD_RD && c_stale) && !g_pending &&
                        !c_rd_pending && !c_wr_pending)
                        card_done <= 1'b1;
                    job <= J_IDLE;
                end
            end

            default: job <= J_IDLE;
            endcase

            // ---------------- the emulated card's requests ----------------
            // after the jobs: a new request wins over the one being taken
            // A read that is no longer wanted is dropped; a write that has
            // been accepted is always carried out.
            if (card_abort || card_rd || card_wr) begin
                c_stale <= 1'b1;
                c_rd_pending <= card_rd;
                card_done <= 1'b0;
            end
            if (card_rd) c_lba <= card_lba;
            if (card_wr) begin
                c_wr_pending <= 1'b1;
                c_wlba <= card_lba;
            end

            // ---------------- mounts, at any time ----------------
            if (mount0) begin
                if (image_size[31:0] != 32'd0) begin
                    g_pending <= 1'b1;
                    g_size <= image_size[31:0];
                end else
                    card_present <= 1'b0;      // ejected
            end
            if (mount1) begin
                if (image_size[31:0] >= 32'd2048) begin
                    s_pending <= 1'b1;
                    s_size <= image_size[31:0];
                end else if (image_size[31:0] == 32'd0) begin
                    s_pending <= 1'b0;
                    save_present <= 1'b0;
                end
            end
        end
    end
endmodule
