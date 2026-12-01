// Cartridge and save RAM controller for the Mega Drive port. SPDX-License-Identifier: GPL-3.0-or-later
// Derived from this project's Master System cart_ctrl.sv.
//
// Takes the Companion's "image inserted" reports from sd_card.v and moves the
// files between the SD card and SDRAM through a one sector buffer:
//
//   drive 0  cartridge (a plain, not interleaved, dump: .md .bin .gen)
//   drive 1  save RAM image (.sav, normally 64 KB)
//
// A cartridge may arrive at any time, before or after the reset is released,
// and a new one replaces the old one. The console may run only while run_ok is
// high. For each cartridge: the ROM goes to address 0, the 68000's work RAM is
// zeroed, the save RAM window is filled (0xFF, or 0 for one known game) and the
// save file, if there is one, is read over it.
//
// Save RAM is written back about a second after the game stops writing to it,
// at the latest eight seconds after the first unsaved write, when the menu is
// opened, and on request. It is tracked in eight 8 KB pieces; only changed
// pieces are written, and never beyond the end of the file.
//
// A save file belongs to the cartridge it was first used with: when another
// cartridge is inserted, unsaved data are written to it and it is then let go,
// so one game cannot overwrite another's save. A save file mounted after the
// new cartridge is used for that one.
module md_media #(
    parameter integer SETTLE      = 1 << 19,      // after a mount, before reading
    parameter integer IDLE_FLUSH  = 27_000_000,   // quiet time before autosave
    parameter integer MAX_AGE     = 216_000_000,  // longest an unsaved write waits
    parameter integer RETRY       = 54_000_000,   // ask the Pico again after this
    parameter integer GAP         = 128,          // between sectors: Pico's turn
    parameter integer DRAIN       = 1 << 24,      // quiet after a withdrawal
    parameter integer WRAM_WORDS  = 16384,        // 32 bit words of work RAM
    parameter integer SRAM_WORDS  = 16384         // and of the save RAM window
) (
    input  wire        clk,
    input  wire        reset,
    input  wire        ram_ready,

    // sd_card.v
    input  wire [7:0]  image_mounted,
    input  wire [63:0] image_size,
    output wire [7:0]  rstart,
    output wire [7:0]  wstart,
    output reg  [31:0] rsector,
    input  wire        rbusy,
    input  wire        rdone,
    input  wire        pending,        // sd_card holds a request of ours
    input  wire        outen,
    input  wire [8:0]  outaddr,
    input  wire [7:0]  outbyte,
    output wire [7:0]  inbyte,

    // SDRAM, 32 bit words, physical word address. m_valid is held until the
    // one clock pulse m_ready; m_rdata is valid with it.
    output reg         m_valid,
    output reg         m_wr,
    output reg  [22:2] m_addr,
    output reg  [31:0] m_wdata,
    input  wire        m_ready,
    input  wire [31:0] m_rdata,

    // the console wrote to save RAM (level, at least one clk long)
    input  wire        save_written,
    input  wire [2:0]  save_written_region,

    input  wire        autosave,
    input  wire        flush_now,      // pulse: write unsaved data now

    output wire        run_ok,
    output reg         cart_present,
    output wire        loading,
    output reg         load_error,
    output reg         save_attached,
    output wire        save_dirty,     // unsaved data and somewhere to put them
    output wire        flushing,

    // facts about the cartridge, stable while run_ok
    output reg  [20:0] rom_words,      // size in 32 bit words
    output reg         sram_reg,       // "RA" in the header: $A130F1 exists
    output reg  [7:0]  quirks,
    output reg  [1:0]  hdr_region      // 0 USA, 1 Europe, 2 Japan
);
    localparam [31:0] ROM_MAX = 32'h400000;
    localparam [20:0] WRAM_BASE = 21'h100000;    // byte 0x400000
    localparam [20:0] SRAM_BASE = 21'h108000;    // byte 0x420000

    localparam [4:0]
        IDLE        = 5'd0,
        CART_BEGIN  = 5'd1,
        CART_DETACH = 5'd2,
        CART_SETTLE = 5'd3,
        CART_RD     = 5'd4,
        CART_NEXT   = 5'd5,
        QUIRK       = 5'd6,
        CLEAR_W     = 5'd7,
        CLEAR_S     = 5'd8,
        SAVE_LOAD   = 5'd9,
        SAVE_NEXT   = 5'd10,
        DONE        = 5'd11,
        COPY        = 5'd12,   // sector buffer to memory
        FLUSH_NEXT  = 5'd13,
        FLUSH_COPY  = 5'd14,   // memory to sector buffer
        FLUSH_DONE  = 5'd15,
        SD_REQ      = 5'd16,
        SD_PAUSE    = 5'd17,
        SD_DRAIN    = 5'd18,
        SD_BUSY     = 5'd19,
        GAPWAIT     = 5'd20;

    reg [4:0]  state, sd_ret, gap_ret, copy_ret;
    reg        flush_ret_cart;     // after a write-back: go on with the new cartridge
    reg [26:0] count;              // settle, retry, gap and drain timer

    // reports from the Pico, held until the state machine takes them
    reg        ev_cart, ev_save;
    reg [22:0] ev_cart_size;
    reg        ev_cart_big;

    reg        cart_active;        // a cartridge has been accepted
    reg [13:0] cart_sectors;
    reg [13:0] sector;

    // save RAM
    reg [7:0]  save_sectors;       // 0..128
    reg        save_used;          // belongs to a cartridge
    reg        detach_pending;
    reg [7:0]  dirty;              // one bit per 16 sectors
    reg [27:0] idle_time, age;
    reg        flush_req;
    reg [7:0]  fsec;               // sector being written back
    reg [7:0]  lsec;               // sector being loaded

    // one sector between buffer and memory
    reg [20:0] base;               // memory word of the sector
    reg [20:0] words_end;          // writes at or after this word are skipped
    reg [6:0]  widx;               // word in the sector
    reg [2:0]  step;
    reg        parse;              // this sector belongs to the ROM

    reg [14:0] fill;               // clearing counter

    // SD request
    reg        sd_write;
    reg        sd_drive;
    reg        sd_cancelled;

    assign run_ok = cart_present && !ev_cart && !(ev_save && save_attached);
    assign loading = (cart_active && !cart_present) || (ev_cart && ev_cart_size != 23'd0);

    // dirty pieces which the save file actually covers
    wire [7:0] save_mask;
    genvar g;
    generate
        for (g = 0; g < 8; g = g + 1) begin : gm
            assign save_mask[g] = {1'b0, save_sectors[7:4]} > g[4:0] ||
                                  (save_sectors[3:0] != 4'd0 && save_sectors[7:4] == g[3:0]);
        end
    endgenerate
    wire dirty_valid = (dirty & save_mask) != 8'd0;
    assign save_dirty = save_attached && dirty_valid;
    assign flushing = state == FLUSH_NEXT || state == FLUSH_COPY || state == FLUSH_DONE ||
                      (state == GAPWAIT && gap_ret == FLUSH_NEXT) ||
                      (sd_write && state >= SD_REQ && state != GAPWAIT);

    assign rstart = (state == SD_REQ && !sd_write) ? {6'd0, sd_drive, ~sd_drive} : 8'd0;
    assign wstart = (state == SD_REQ &&  sd_write) ? {6'd0, sd_drive, ~sd_drive} : 8'd0;

    // ---- sector buffer: port A to the card, port B to this state machine ----
    reg        buf_we;
    reg  [8:0] buf_addr;
    reg  [7:0] buf_din;
    wire [7:0] buf_dout;
    wire       card_we = outen && state == SD_BUSY && !sd_write;

    sector_dpram buffer (
        .clka(clk), .reseta(1'b0), .cea(1'b1), .ocea(1'b1),
        .ada(outaddr), .wrea(card_we), .dina(outbyte), .douta(inbyte),
        .clkb(clk), .resetb(1'b0), .ceb(1'b1), .oceb(1'b1),
        .adb(buf_addr), .wreb(buf_we), .dinb(buf_din), .doutb(buf_dout)
    );

    // ---- the header, watched as the ROM goes past ----------------------------
    // file bytes b0 b1 b2 b3 end up as m_wdata = {b2, b3, b0, b1}
    wire [20:0] word_no = m_addr;                  // ROM sits at address 0
    wire [7:0]  b0 = m_wdata[15:8], b1 = m_wdata[7:0];
    wire [7:0]  b2 = m_wdata[31:24], b3 = m_wdata[23:16];

    reg [15:0] crc;                // CRC-16/CCITT of the serial, bytes 0x183..0x18A
    reg        saw_j, saw_u, saw_e;
    reg        saw_dnld;           // "DNLD" where the stack pointer belongs

    function automatic [15:0] crc16(input [15:0] c, input [7:0] d);
        reg [7:0] x;
        begin
            x = c[15:8] ^ d;
            x = x ^ (x >> 4);
            crc16 = {c[7:0], 8'h00} ^ {x[3:0], 12'h000} ^ {3'b000, x, 5'b00000} ^ {8'h00, x};
        end
    endfunction

    // the serial goes through the CRC one byte per clock
    reg [55:0] serial_sr;
    reg [3:0]  serial_n;

    // table of the cartridges which need help (tools/make_quirks.py)
    reg [4:0]  qidx;
    wire [23:0] qentry;            // {crc, quirk bits}
    md_quirk_table qtab (.index(qidx), .entry(qentry));

    // ---- main ------------------------------------------------------------------
    wire [31:0] size32 = image_size[63:32] != 32'd0 ? 32'hffffffff : image_size[31:0];
    wire        cart_event = image_mounted[0];
    // an ejection counts only while a cartridge is in use
    wire        cart_event_counts = cart_event && (size32 != 32'd0 ||
                    (ev_cart ? ev_cart_size != 23'd0 : cart_active));
    wire        cart_cancel = sd_drive ? ev_save : ev_cart;
    wire [13:0] ev_sectors = ev_cart_size[22:9] + {13'd0, ev_cart_size[8:0] != 9'd0};

    always @(posedge clk) begin
        buf_we <= 1'b0;

        if (serial_n != 4'd0) begin
            serial_n <= serial_n - 4'd1;
            crc <= crc16(crc, serial_sr[55:48]);
            serial_sr <= {serial_sr[47:0], 8'h00};
        end

        // autosave timers
        if (dirty_valid) begin
            if (idle_time != IDLE_FLUSH) idle_time <= idle_time + 28'd1;
            if (age != MAX_AGE) age <= age + 28'd1;
        end else begin
            idle_time <= 28'd0;
            age <= 28'd0;
        end
        if (flush_now) flush_req <= 1'b1;

        case (state)
            IDLE:
                if (ev_cart) begin
                    ev_cart <= 1'b0;
                    cart_present <= 1'b0;
                    cart_active <= ev_cart_size != 23'd0;
                    load_error <= 1'b0;
                    cart_sectors <= ev_sectors;
                    words_end <= ev_cart_size[22:2] + {20'd0, ev_cart_size[1:0] != 2'd0};
                    state <= CART_BEGIN;
                end else if (ev_save) begin
                    ev_save <= 1'b0;
                    if (save_attached && cart_present) begin
                        cart_present <= 1'b0;     // restart with the save in place
                        fill <= 15'd0;
                        state <= CLEAR_W;
                    end
                end else if (save_dirty && (flush_req || (autosave &&
                             (idle_time == IDLE_FLUSH || age == MAX_AGE)))) begin
                    flush_req <= 1'b0;
                    flush_ret_cart <= 1'b0;
                    fsec <= 8'd0;
                    state <= FLUSH_NEXT;
                end else if (flush_req && !save_dirty)
                    flush_req <= 1'b0;

            CART_BEGIN:
                // words_end is a register: it still holds the new cartridge's size
                if (detach_pending && save_dirty) begin
                    fsec <= 8'd0;
                    flush_ret_cart <= 1'b1;
                    state <= FLUSH_NEXT;
                end else
                    state <= CART_DETACH;

            CART_DETACH: begin
                if (detach_pending) begin
                    detach_pending <= 1'b0;
                    save_attached <= 1'b0;
                    save_used <= 1'b0;
                    dirty <= 8'd0;
                end
                if (!cart_active)
                    state <= IDLE;
                else if (cart_sectors == 14'd0 || cart_sectors > 14'd8192) begin
                    load_error <= 1'b1;
                    cart_active <= 1'b0;
                    state <= IDLE;
                end else begin
                    sector <= 14'd0;
                    sram_reg <= 1'b0;
                    quirks <= 8'd0;
                    saw_dnld <= 1'b0;
                    crc <= 16'hffff;
                    {saw_j, saw_u, saw_e} <= 3'd0;
                    count <= 27'd0;
                    state <= CART_SETTLE;
                end
            end

            // let the Pico finish telling sd_card where the file is
            CART_SETTLE:
                if (ev_cart)
                    state <= IDLE;
                else if (count < SETTLE || !ram_ready)
                    count <= count + 27'd1;
                else begin
                    rom_words <= words_end;
                    state <= CART_RD;
                end

            CART_RD: begin
                sd_write <= 1'b0;
                sd_drive <= 1'b0;
                rsector <= {18'd0, sector};
                sd_cancelled <= 1'b0;
                sd_ret <= CART_NEXT;
                count <= 27'd0;
                state <= SD_REQ;
            end

            CART_NEXT:
                if (sd_cancelled || ev_cart)
                    state <= IDLE;
                else begin
                    // the sector is in the buffer: put it in memory
                    base <= {1'b0, sector[12:0], 7'd0};
                    widx <= 7'd0;
                    step <= 3'd0;
                    parse <= 1'b1;
                    sector <= sector + 14'd1;
                    copy_ret <= (sector + 14'd1 == cart_sectors) ? QUIRK : CART_RD;
                    qidx <= 5'd0;
                    state <= COPY;
                end

            // look the serial up
            QUIRK:
                if (serial_n == 4'd0) begin
                    if (qentry[23:8] == crc)
                        quirks <= quirks | qentry[7:0];
                    qidx <= qidx + 5'd1;
                    if (qidx == 5'd31) begin
                        hdr_region <= saw_u ? 2'd0 : saw_j ? 2'd2 : saw_e ? 2'd1 : 2'd0;
                        fill <= 15'd0;
                        state <= CLEAR_W;
                    end
                end

            // the work RAM starts empty, as after switching a console on
            CLEAR_W:
                if (!m_valid) begin
                    if (ev_cart)
                        state <= IDLE;
                    else if (fill == WRAM_WORDS[14:0]) begin
                        fill <= 15'd0;
                        state <= CLEAR_S;
                    end else begin
                        m_valid <= 1'b1;
                        m_wr <= 1'b1;
                        m_addr <= WRAM_BASE | {6'd0, fill};
                        m_wdata <= 32'd0;
                    end
                end else if (m_ready) begin
                    m_valid <= 1'b0;
                    fill <= fill + 15'd1;
                end

            CLEAR_S:
                if (!m_valid) begin
                    if (ev_cart)
                        state <= IDLE;
                    else if (fill == SRAM_WORDS[14:0]) begin
                        lsec <= 8'd0;
                        ev_save <= 1'b0;      // what is mounted now is loaded now
                        dirty <= 8'd0;
                        state <= SAVE_LOAD;
                    end else begin
                        m_valid <= 1'b1;
                        m_wr <= 1'b1;
                        m_addr <= SRAM_BASE | {6'd0, fill};
                        m_wdata <= quirks[3] ? 32'd0 : 32'hffffffff;
                    end
                end else if (m_ready) begin
                    m_valid <= 1'b0;
                    fill <= fill + 15'd1;
                end

            SAVE_LOAD:
                if (ev_cart)
                    state <= IDLE;
                else if (ev_save || !save_attached || lsec >= save_sectors)
                    state <= DONE;
                else begin
                    sd_write <= 1'b0;
                    sd_drive <= 1'b1;
                    rsector <= {24'd0, lsec};
                    sd_cancelled <= 1'b0;
                    sd_ret <= SAVE_NEXT;
                    count <= 27'd0;
                    state <= SD_REQ;
                end

            SAVE_NEXT:
                if (sd_cancelled)
                    state <= DONE;
                else begin
                    base <= SRAM_BASE | {7'd0, lsec[6:0], 7'd0};
                    widx <= 7'd0;
                    step <= 3'd0;
                    parse <= 1'b0;
                    lsec <= lsec + 8'd1;
                    copy_ret <= SAVE_LOAD;
                    state <= COPY;
                end

            // buffer to memory: four bytes, one write
            COPY:
                case (step)
                    3'd0: begin buf_addr <= {widx, 2'd0}; step <= 3'd1; end
                    3'd1: begin buf_addr <= {widx, 2'd1}; step <= 3'd2; end
                    3'd2: begin buf_addr <= {widx, 2'd2}; m_wdata[15:8] <= buf_dout; step <= 3'd3; end
                    3'd3: begin buf_addr <= {widx, 2'd3}; m_wdata[7:0] <= buf_dout; step <= 3'd4; end
                    3'd4: begin m_wdata[31:24] <= buf_dout; step <= 3'd5; end
                    3'd5: begin
                        m_wdata[23:16] <= buf_dout;
                        m_addr <= base | {14'd0, widx};
                        m_wr <= 1'b1;
                        // never past the end of the ROM file
                        if (!parse || (base | {14'd0, widx}) < words_end) begin
                            m_valid <= 1'b1;
                            step <= 3'd6;
                        end else
                            step <= 3'd7;
                    end
                    3'd6: if (m_ready) begin
                        m_valid <= 1'b0;
                        step <= 3'd7;
                        if (parse) begin
                            // "RA" at 0x1B0, or at 0x2001B0 in a locked-on pair
                            if (!word_no[20] && word_no[18:0] == 19'h6c &&
                                b0 == "R" && b1 == "A")
                                sram_reg <= 1'b1;
                            // Micro Machines Military and '96: recognised as
                            // Genesis_MiSTer does, by "DNLD" and the checksum
                            if (word_no == 21'h0 && b0 == "D" && b1 == "N" &&
                                b2 == "L" && b3 == "D")
                                saw_dnld <= 1'b1;
                            if (word_no == 21'h63 && saw_dnld && b2 == 8'h16 &&
                                (b3 == 8'h5e || b3 == 8'h8b))
                                quirks[7] <= 1'b1;
                            if (word_no == 21'h60) begin
                                serial_sr <= {b3, 48'd0};
                                serial_n <= 4'd1;
                            end
                            if (word_no == 21'h61) begin
                                serial_sr <= {b0, b1, b2, b3, 24'd0};
                                serial_n <= 4'd4;
                            end
                            if (word_no == 21'h62) begin
                                serial_sr <= {b0, b1, b2, 32'd0};
                                serial_n <= 4'd3;
                            end
                            if (word_no == 21'h7c) begin
                                saw_j <= b0 == "J" || b1 == "J" || b2 == "J";
                                saw_u <= b0 == "U" || b1 == "U" || b2 == "U" ||
                                         b0 == "4" || b0 == "5" || b0 == "F";
                                saw_e <= b0 == "E" || b1 == "E" || b2 == "E" || b0 == "8";
                            end
                        end
                    end
                    default: begin
                        step <= 3'd0;
                        widx <= widx + 7'd1;
                        if (ev_cart)
                            state <= IDLE;
                        else if (widx == 7'd127) begin
                            count <= 27'd0;
                            gap_ret <= copy_ret;
                            state <= GAPWAIT;
                        end
                    end
                endcase

            GAPWAIT:
                if (count < GAP) count <= count + 27'd1;
                else state <= gap_ret;

            DONE: begin
                // if a save arrived meanwhile, IDLE restarts the console for it
                cart_present <= cart_active;
                state <= IDLE;
            end

            FLUSH_NEXT:
                if (ev_save || !save_attached || fsec >= save_sectors)
                    state <= flush_ret_cart ? CART_DETACH : IDLE;
                else if (fsec[3:0] == 4'd0 && !dirty[fsec[6:4]])
                    fsec <= {fsec[7:4] + 4'd1, 4'd0};
                else begin
                    // writes from now on mark the piece again
                    if (fsec[3:0] == 4'd0) dirty[fsec[6:4]] <= 1'b0;
                    widx <= 7'd0;
                    step <= 3'd0;
                    state <= FLUSH_COPY;
                end

            // memory to buffer: one read, four bytes
            FLUSH_COPY:
                case (step)
                    3'd0: begin
                        m_valid <= 1'b1;
                        m_wr <= 1'b0;
                        m_addr <= SRAM_BASE | {7'd0, fsec[6:0], widx};
                        step <= 3'd1;
                    end
                    3'd1: if (m_ready) begin
                        m_valid <= 1'b0;
                        m_wdata <= m_rdata;
                        step <= 3'd2;
                    end
                    3'd2, 3'd3, 3'd4, 3'd5: begin
                        buf_we <= 1'b1;
                        buf_addr <= {widx, step[1:0] ^ 2'b10};
                        case (step[1:0])
                            2'b10: buf_din <= m_wdata[15:8];     // byte 0
                            2'b11: buf_din <= m_wdata[7:0];      // byte 1
                            2'b00: buf_din <= m_wdata[31:24];    // byte 2
                            default: buf_din <= m_wdata[23:16];  // byte 3
                        endcase
                        step <= step + 3'd1;
                    end
                    default: begin
                        step <= 3'd0;
                        widx <= widx + 7'd1;
                        if (widx == 7'd127) begin
                            if (ev_save)
                                state <= flush_ret_cart ? CART_DETACH : IDLE;
                            else begin
                                sd_write <= 1'b1;
                                sd_drive <= 1'b1;
                                rsector <= {24'd0, fsec};
                                sd_cancelled <= 1'b0;
                                sd_ret <= FLUSH_DONE;
                                count <= 27'd0;
                                state <= SD_REQ;
                            end
                        end
                    end
                endcase

            FLUSH_DONE: begin
                fsec <= fsec + 8'd1;
                count <= 27'd0;
                gap_ret <= FLUSH_NEXT;
                state <= sd_cancelled ? (flush_ret_cart ? CART_DETACH : IDLE) : GAPWAIT;
                sd_write <= 1'b0;
            end

            // ---- one sector transfer; returns to sd_ret ----
            SD_REQ:
                // held until the card starts on it
                if (rbusy)
                    state <= SD_BUSY;
                else if (cart_cancel) begin
                    sd_cancelled <= 1'b1;
                    count <= 27'd0;
                    state <= SD_DRAIN;
                end else if (count < RETRY)
                    count <= count + 27'd1;
                else begin
                    count <= 27'd0;
                    state <= SD_PAUSE;
                end

            SD_PAUSE:
                if (cart_cancel) begin
                    sd_cancelled <= 1'b1;
                    count <= 27'd0;
                    state <= SD_DRAIN;
                end else if (count < GAP)
                    count <= count + 27'd1;
                else begin
                    count <= 27'd0;
                    state <= SD_REQ;
                end

            // A request that was withdrawn may already be held by sd_card,
            // which then carries it out: wait for that. And leave the Pico
            // time to finish answering it, so that its answer cannot be taken
            // for the answer to the next request.
            SD_DRAIN:
                if (rbusy)
                    state <= SD_BUSY;
                else if (pending)
                    count <= 27'd0;
                else if (count < DRAIN)
                    count <= count + 27'd1;
                else
                    state <= sd_ret;

            SD_BUSY:
                if (rdone) begin
                    count <= 27'd0;
                    state <= sd_cancelled ? SD_DRAIN : sd_ret;
                end

            default:
                state <= IDLE;
        endcase

        // ---- events; after the state machine so that none is lost ----
        if (save_written) begin
            dirty[save_written_region] <= 1'b1;
            idle_time <= 28'd0;
        end

        if (cart_event_counts) begin
            ev_cart <= 1'b1;
            ev_cart_size <= size32 > ROM_MAX ? {23{1'b1}} : size32[22:0];
            if (save_attached) begin
                if (save_used) detach_pending <= 1'b1;
                else if (size32 != 32'd0) save_used <= 1'b1;
            end
        end

        if (image_mounted[1]) begin
            ev_save <= 1'b1;
            save_attached <= size32 != 32'd0;
            save_sectors <= size32[31:16] != 16'd0 ? 8'd128 : {1'b0, size32[15:9]};
            save_used <= size32 != 32'd0 &&
                         (cart_active || (ev_cart && ev_cart_size != 23'd0));
            detach_pending <= 1'b0;
            dirty <= 8'd0;
        end

        if (reset) begin
            state <= IDLE;
            ev_cart <= 1'b0; ev_save <= 1'b0;
            ev_cart_size <= 23'd0;
            cart_active <= 1'b0; cart_present <= 1'b0;
            load_error <= 1'b0; rom_words <= 21'd0;
            m_valid <= 1'b0; m_wr <= 1'b0; m_addr <= 21'd0; m_wdata <= 32'd0;
            save_attached <= 1'b0; save_used <= 1'b0; detach_pending <= 1'b0;
            save_sectors <= 8'd0; dirty <= 8'd0; flush_req <= 1'b0;
            idle_time <= 28'd0; age <= 28'd0;
            sd_write <= 1'b0; sd_drive <= 1'b0; sd_cancelled <= 1'b0;
            sram_reg <= 1'b0; quirks <= 8'd0; hdr_region <= 2'd0; saw_dnld <= 1'b0;
            serial_n <= 4'd0;
            rsector <= 32'd0;
        end
    end
endmodule
