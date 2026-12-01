// Cartridge and battery save handling: takes the place of a menu processor.
//
// Drive 0 is the cartridge (.gb / .gbc), drive 1 the save file (.sav, the raw
// cartridge RAM as emulators write it). The Companion mounts them; this module
// reads and writes their sectors through MiSTle's sd_card and keeps the data in
// SDRAM, where the Game Boy core finds it.
//
// On a cartridge mount: the machine is held in reset, the file is copied to
// SDRAM, the cartridge RAM area is cleared to FF, and the header of every 16 KB
// bank is passed to the cartridge module (which finds the mapper, RAM size and
// ROM size mask, as on MiSTer). If a save file is waiting it is copied into the
// cartridge RAM. Then the machine starts.
//
// Rules that protect saves:
//  - a save file belongs to the cartridge that was inserted when it was
//    mounted: inserting or removing a cartridge detaches it (after writing it,
//    if needed), so it can never receive another game's RAM;
//  - it is only used if the cartridge has battery RAM and the file is at least
//    as large as that RAM; nothing beyond the RAM size is written;
//  - a write stops at once when drive 1 changes, so one game's data cannot go
//    into a newly mounted file.
//
// The save is written back when the cartridge RAM has changed and then been
// left alone for AUTOSAVE_QUIET clocks (or has been changed for AUTOSAVE_MAX
// clocks), when the Companion's menu is opened, and on request.
//
// A request that sd_card has not even taken within REQUEST_TMO clocks is
// withdrawn and made again, which gives the Companion a new interrupt. A
// request is also withdrawn when its drive changes: sd_card may or may not
// have taken it by then, so nothing else is asked for until sd_card says it
// holds no request of the core (sd_core_active, patches/sd_card.patch).
module gb_loader #(
    parameter [22:0] CRAM_BASE      = 23'h780000,
    parameter [31:0] ROM_LIMIT      = 32'h00780000,     // 7.5 MB
    parameter [31:0] CRAM_CLEAR     = 32'h00020000,     // 128 KB
    parameter [31:0] AUTOSAVE_QUIET = 32'd67500000,     //  2 s at 33.75 MHz
    parameter [31:0] AUTOSAVE_MAX   = 32'd1012500000,   // 30 s
    parameter [31:0] REQUEST_TMO    = 32'd168750000,    //  5 s
    // clocks between a mount and its first sector request: the Companion sends
    // "inserted" and then the start sector of a contiguous file, and a request
    // in between would take the slow way
    parameter [31:0] SETTLE         = 32'd67500,        //  2 ms
    parameter [7:0]  IOCTL_GAP      = 8'd32             // clocks per header word
) (
    input  wire        clk,
    input  wire        reset,

    // MiSTle sd_card, core side
    output wire [7:0]  sd_rstart,
    output wire [7:0]  sd_wstart,
    output wire [31:0] sd_rsector,
    input  wire        sd_rbusy,
    input  wire        sd_rdone,
    input  wire        sd_core_active,  // sd_card holds a request of the core
    input  wire        sd_outen,
    input  wire [8:0]  sd_outaddr,
    input  wire [7:0]  sd_outbyte,
    output wire [7:0]  sd_inbyte,
    input  wire [7:0]  image_mounted,
    input  wire [63:0] image_size,

    // SDRAM, 32 bit words (memsys low priority port)
    output reg         mem_req,
    output reg         mem_we,
    output reg  [20:0] mem_addr,
    output reg  [31:0] mem_wdata,
    output wire [3:0]  mem_be,
    input  wire        mem_ack,
    input  wire        mem_rvalid,
    input  wire [31:0] mem_rdata,

    // cart_top header download
    output reg         cart_download,
    output reg         ioctl_wr,
    output reg  [24:0] ioctl_addr,
    output reg  [15:0] ioctl_dout,

    // from the running machine
    input  wire        cram_wr,        // the game writes cartridge RAM

    // control
    input  wire        autosave_en,
    input  wire        save_now,       // level; a rising edge saves
    input  wire        menu_open,      // level; a rising edge saves if changed

    // state
    output wire        core_hold,      // keep the Game Boy in reset
    output reg         game_loaded,
    output reg  [2:0]  status,         // see ST_* below
    output reg         save_dirty,
    output reg         save_attached,
    output wire        busy
);
    localparam ST_EMPTY = 3'd0, ST_LOADING = 3'd1, ST_RUNNING = 3'd2,
               ST_BADFILE = 3'd3, ST_TOOBIG = 3'd4;

    assign mem_be = 4'hf;

    // ------------------------------------------------------------ requests
    reg        rom_pending, sav_pending;
    reg [63:0] rom_new_size, sav_new_size;
    reg        sav_event;                 // drive 1 changed (aborts a write)
    reg        save_wanted;

    reg        save_now_d, menu_d;

    // ------------------------------------------------------------ cartridge
    reg [31:0] rom_size;
    reg [7:0]  cart_type, cart_ram_code;

    function automatic has_battery(input [7:0] t);
        case (t)
            8'h03, 8'h06, 8'h09, 8'h0d, 8'h0f, 8'h10, 8'h13,
            8'h1b, 8'h1e, 8'hfc, 8'hfd, 8'hfe, 8'hff: has_battery = 1'b1;
            default: has_battery = 1'b0;
        endcase
    endfunction

    // bytes of cartridge RAM kept in the save file
    function automatic [17:0] ram_bytes(input [7:0] t, input [7:0] code);
        if (t == 8'h05 || t == 8'h06) ram_bytes = 18'd512;           // MBC2
        else case (code)
            8'h01:   ram_bytes = 18'd2048;
            8'h02:   ram_bytes = 18'd8192;
            8'h03:   ram_bytes = 18'd32768;
            8'h04:   ram_bytes = 18'd131072;
            8'h05:   ram_bytes = 18'd65536;
            default: ram_bytes = 18'd0;
        endcase
    endfunction

    reg [17:0] save_bytes;                // 0: nothing to keep
    wire [8:0] save_sectors = save_bytes[17:9];

    // ------------------------------------------------------------ sector buffer
    // port A faces the card, port B this module
    reg  [8:0] buf_addr;
    reg        buf_we;
    reg  [7:0] buf_din;
    wire [7:0] buf_dout;
    reg        sd_writing;

    sector_dpram buffer (
        .clka(clk), .reseta(1'b0), .cea(1'b1), .ocea(1'b1),
        .ada(sd_outaddr), .wrea(sd_outen && !sd_writing), .dina(sd_outbyte),
        .douta(sd_inbyte),
        .clkb(clk), .resetb(1'b0), .ceb(1'b1), .oceb(1'b1),
        .adb(buf_addr), .wreb(buf_we), .dinb(buf_din), .doutb(buf_dout)
    );

    // ------------------------------------------------------------ SD request
    reg        req_start;        // pulse
    reg        req_cancel;       // pulse: withdraw a request not yet started
    reg        req_write;
    reg        req_drive;        // 0 cartridge, 1 save
    reg [31:0] req_sector;
    reg [2:0]  sdstate;
    localparam SD_IDLE = 3'd0, SD_REQUEST = 3'd1, SD_TRANSFER = 3'd2,
               SD_REARM = 3'd3, SD_DRAIN = 3'd4;
    reg [31:0] req_age;
    reg [5:0]  rearm;
    reg        sd_done;          // pulse

    assign sd_rstart = (sdstate == SD_REQUEST && !sd_writing) ?
                       (req_drive ? 8'h02 : 8'h01) : 8'h00;
    assign sd_wstart = (sdstate == SD_REQUEST && sd_writing) ?
                       (req_drive ? 8'h02 : 8'h01) : 8'h00;
    assign sd_rsector = req_sector;

    always @(posedge clk) begin
        sd_done <= 1'b0;
        if (reset) begin
            sdstate <= SD_IDLE;
            sd_writing <= 1'b0;
        end else case (sdstate)
            SD_IDLE:
                if (req_start) begin
                    sd_writing <= req_write;
                    req_age <= 32'd0;
                    sdstate <= SD_REQUEST;
                end
            SD_REQUEST:
                if (sd_rbusy) sdstate <= SD_TRANSFER;
                else if (req_cancel) begin
                    rearm <= 6'd0;
                    sdstate <= SD_DRAIN;
                end else if (req_age != REQUEST_TMO) req_age <= req_age + 32'd1;
                else if (!sd_core_active) begin    // never taken: ask again
                    rearm <= 6'd0;
                    sdstate <= SD_REARM;
                end
            SD_REARM: begin                       // request low for a moment
                rearm <= rearm + 6'd1;
                if (req_cancel) begin
                    rearm <= 6'd0;
                    sdstate <= SD_DRAIN;
                end else if (&rearm) begin
                    req_age <= 32'd0;
                    sdstate <= SD_REQUEST;
                end
            end
            SD_TRANSFER:
                if (sd_rdone) begin
                    sdstate <= SD_IDLE;
                    sd_done <= 1'b1;
                end
            default: begin                         // SD_DRAIN
                if (rearm != 6'd8) rearm <= rearm + 6'd1;
                else if (!sd_core_active && !sd_rbusy) sdstate <= SD_IDLE;
            end
        endcase
    end

    // ------------------------------------------------------------ dirty RAM
    reg [31:0] quiet, age;
    reg        cram_wr_d;
    reg        clear_dirty, forget_dirty;     // pulses from the sequencer

    wire autosave_due = autosave_en && save_dirty &&
                        (quiet >= AUTOSAVE_QUIET || age >= AUTOSAVE_MAX);

    always @(posedge clk) begin
        cram_wr_d <= cram_wr;
        if (reset || forget_dirty) begin
            save_dirty <= 1'b0;
            quiet <= 32'd0;
            age <= 32'd0;
        end else if (cram_wr && !core_hold) begin
            save_dirty <= 1'b1;
            quiet <= 32'd0;
            if (clear_dirty) age <= 32'd0;
        end else if (clear_dirty) begin
            save_dirty <= 1'b0;
            quiet <= 32'd0;
            age <= 32'd0;
        end else if (save_dirty) begin
            if (quiet < AUTOSAVE_QUIET) quiet <= quiet + 32'd1;
            if (age < AUTOSAVE_MAX) age <= age + 32'd1;
        end
    end

    // ------------------------------------------------------------ sequencer
    typedef enum logic [4:0] {
        S_IDLE,
        S_ROM_BEGIN, S_ROM_READ, S_ROM_WAIT, S_COPY0, S_COPY1, S_COPY2, S_ROM_NEXT,
        S_CLEAR, S_HDR_BEGIN, S_HDR_READ, S_HDR_WAIT, S_HDR_LO, S_HDR_HI, S_HDR_NEXT,
        S_HDR_END,
        S_SAV_BEGIN, S_SAV_READ, S_SAV_WAIT, S_SAV_NEXT,
        S_WR_BEGIN, S_FILL0, S_FILL1, S_FILL2, S_WR_REQ, S_WR_WAIT,
        S_ABANDON
    } state_t;
    state_t state;

    reg [31:0] sector;             // sector within the file
    reg [31:0] settle;             // clocks still to wait after a mount
    reg [31:0] sectors;
    reg [6:0]  word;               // word within the sector
    reg [2:0]  step;               // byte within the word
    reg [31:0] shift;
    reg        copy_save;          // S_COPY*: to cartridge RAM instead of ROM
    reg [31:0] clear_addr;
    reg [31:0] bank;               // header download: bank start
    reg [8:0]  hoff;               //                  offset in the bank
    reg [31:0] hword;
    reg [7:0]  wait_cnt;
    reg        loading_rom, loading_sav;
    reg        flushing;           // the write in progress saves the old game

    // a mounted save file that will be copied into the cartridge RAM
    wire sav_usable = save_bytes != 18'd0 && sav_new_size >= {46'd0, save_bytes};

    assign core_hold = !game_loaded || loading_rom || loading_sav ||
                       rom_pending || (sav_pending && game_loaded && sav_usable);
    assign busy = state != S_IDLE;

    // byte address in SDRAM of the sector being copied
    wire [22:0] copy_base = copy_save ? CRAM_BASE + {sector[13:0], 9'd0}
                                      : {sector[13:0], 9'd0};

    wire save_edge = save_now && !save_now_d;
    wire menu_edge = menu_open && !menu_d;

    always @(posedge clk) begin
        buf_we <= 1'b0;
        ioctl_wr <= 1'b0;
        req_start <= 1'b0;
        req_cancel <= 1'b0;
        clear_dirty <= 1'b0;
        forget_dirty <= 1'b0;
        save_now_d <= save_now;
        menu_d <= menu_open;

        if (reset) begin
            state <= S_IDLE;
            mem_req <= 1'b0;
            mem_we <= 1'b0;
            cart_download <= 1'b0;
            game_loaded <= 1'b0;
            save_attached <= 1'b0;
            status <= ST_EMPTY;
            rom_pending <= 1'b0;
            sav_pending <= 1'b0;
            sav_event <= 1'b0;
            save_wanted <= 1'b0;
            loading_rom <= 1'b0;
            loading_sav <= 1'b0;
            flushing <= 1'b0;
            save_bytes <= 18'd0;
            rom_size <= 32'd0;
            settle <= 32'd0;
        end else begin
            // requests to save are remembered until the sequencer is free
            if (save_attached && (save_edge ||
                (menu_edge && autosave_en && save_dirty) ||
                (autosave_due && state == S_IDLE)))
                save_wanted <= 1'b1;

            case (state)
            S_IDLE: begin
                sav_event <= 1'b0;
                if (rom_pending) begin
                    // write the old game's save first, while its file is mounted
                    if (save_attached && save_dirty && autosave_en && !sav_pending) begin
                        flushing <= 1'b1;
                        state <= S_WR_BEGIN;
                    end else
                        state <= S_ROM_BEGIN;
                end else if (sav_pending && game_loaded) begin
                    state <= S_SAV_BEGIN;
                end else if (save_wanted) begin
                    save_wanted <= 1'b0;
                    if (save_attached && game_loaded) state <= S_WR_BEGIN;
                end
            end

            // ---------------------------------------------------- cartridge
            S_ROM_BEGIN: begin
                rom_pending <= 1'b0;
                loading_rom <= 1'b1;
                game_loaded <= 1'b0;
                save_attached <= 1'b0;
                save_wanted <= 1'b0;
                forget_dirty <= 1'b1;
                save_bytes <= 18'd0;
                cart_download <= 1'b0;
                rom_size <= rom_new_size[31:0];
                settle <= SETTLE;
                sector <= 32'd0;
                sectors <= (rom_new_size[31:0] + 32'd511) >> 9;
                if (rom_new_size == 64'd0) begin
                    status <= ST_EMPTY;
                    state <= S_ABANDON;
                end else if (rom_new_size < 64'h150) begin
                    status <= ST_BADFILE;
                    state <= S_ABANDON;
                end else if (rom_new_size > {32'd0, ROM_LIMIT}) begin
                    status <= ST_TOOBIG;
                    state <= S_ABANDON;
                end else begin
                    status <= ST_LOADING;
                    state <= S_ROM_READ;
                end
            end
            S_ROM_READ: begin
                if (rom_pending) state <= S_ROM_BEGIN;      // another file
                else if (settle != 32'd0) settle <= settle - 32'd1;
                else begin
                    req_start <= 1'b1;
                    req_write <= 1'b0;
                    req_drive <= 1'b0;
                    req_sector <= sector;
                    state <= S_ROM_WAIT;
                end
            end
            S_ROM_WAIT: begin
                // a new mount withdraws a request the card has not started
                if (rom_pending && sdstate != SD_TRANSFER && !req_start && !sd_done) begin
                    req_cancel <= 1'b1;
                    if (sdstate == SD_IDLE) state <= S_ROM_BEGIN;
                end
                if (sd_done) begin
                    if (rom_pending) state <= S_ROM_BEGIN;
                    else begin
                        copy_save <= 1'b0;
                        word <= 7'd0;
                        state <= S_COPY0;
                    end
                end
            end
            // sector buffer -> SDRAM, 128 words
            S_COPY0: begin
                buf_addr <= {word, 2'b00};
                step <= 3'd0;
                state <= S_COPY1;
            end
            S_COPY1: begin
                // buf_dout follows buf_addr by two clocks (register, then RAM)
                step <= step + 3'd1;
                if (step < 3'd3) buf_addr <= {word, step[1:0] + 2'd1};
                if (step >= 3'd1 && step <= 3'd4)
                    shift <= {buf_dout, shift[31:8]};
                if (step == 3'd4) begin
                    mem_req <= 1'b1;
                    mem_we <= 1'b1;
                    mem_addr <= copy_base[22:2] + {14'd0, word};
                    mem_wdata <= {buf_dout, shift[31:8]};
                    state <= S_COPY2;
                end
            end
            S_COPY2:
                if (mem_ack) begin
                    mem_req <= 1'b0;
                    word <= word + 7'd1;
                    if (word != 7'd127) state <= S_COPY0;
                    else if (copy_save) state <= S_SAV_NEXT;
                    else state <= S_ROM_NEXT;
                end
            S_ROM_NEXT: begin
                sector <= sector + 32'd1;
                if (sector + 32'd1 < sectors) state <= S_ROM_READ;
                else begin
                    clear_addr <= 32'd0;
                    state <= S_CLEAR;
                end
            end
            // cartridge RAM to FF
            S_CLEAR: begin
                if (!mem_req) begin
                    mem_req <= 1'b1;
                    mem_we <= 1'b1;
                    mem_addr <= CRAM_BASE[22:2] + clear_addr[22:2];
                    mem_wdata <= 32'hffffffff;
                end else if (mem_ack) begin
                    mem_req <= 1'b0;
                    clear_addr <= clear_addr + 32'd4;
                    if (clear_addr + 32'd4 >= CRAM_CLEAR) state <= S_HDR_BEGIN;
                end
            end

            // ---------------------------------------------------- headers
            S_HDR_BEGIN: begin
                cart_download <= 1'b1;
                bank <= 32'd0;
                hoff <= 9'd0;
                wait_cnt <= IOCTL_GAP;
                state <= S_HDR_READ;
            end
            S_HDR_READ: begin
                if (wait_cnt != 8'd0) wait_cnt <= wait_cnt - 8'd1;
                else if (!mem_req) begin
                    mem_req <= 1'b1;
                    mem_we <= 1'b0;
                    mem_addr <= bank[22:2] + {14'd0, hoff[8:2]};
                end else if (mem_ack) begin
                    mem_req <= 1'b0;
                    state <= S_HDR_WAIT;
                end
            end
            S_HDR_WAIT:
                if (mem_rvalid) begin
                    hword <= mem_rdata;
                    state <= S_HDR_LO;
                    // the header fields this module needs
                    if (bank == 32'd0 && hoff == 9'h144) cart_type <= mem_rdata[31:24];
                    if (bank == 32'd0 && hoff == 9'h148) cart_ram_code <= mem_rdata[15:8];
                end
            S_HDR_LO: begin
                ioctl_wr <= 1'b1;
                ioctl_addr <= bank[24:0] + {16'd0, hoff[8:2], 2'b00};
                ioctl_dout <= hword[15:0];
                wait_cnt <= IOCTL_GAP;
                state <= S_HDR_HI;
            end
            S_HDR_HI: begin
                if (wait_cnt != 8'd0) wait_cnt <= wait_cnt - 8'd1;
                else begin
                    ioctl_wr <= 1'b1;
                    ioctl_addr <= bank[24:0] + {16'd0, hoff[8:2], 2'b10};
                    ioctl_dout <= hword[31:16];
                    wait_cnt <= IOCTL_GAP;
                    state <= S_HDR_NEXT;
                end
            end
            S_HDR_NEXT: begin
                if (rom_pending) state <= S_ROM_BEGIN;
                else if (hoff + 9'd4 < 9'h150) begin
                    hoff <= hoff + 9'd4;
                    state <= S_HDR_READ;
                end else begin
                    hoff <= 9'd0;
                    bank <= bank + 32'h4000;
                    if (bank + 32'h4000 < rom_size) state <= S_HDR_READ;
                    else begin
                        wait_cnt <= 8'hff;
                        state <= S_HDR_END;
                    end
                end
            end
            S_HDR_END: begin
                if (wait_cnt != 8'd0) wait_cnt <= wait_cnt - 8'd1;
                else begin
                    cart_download <= 1'b0;
                    save_bytes <= has_battery(cart_type) ?
                                  ram_bytes(cart_type, cart_ram_code) : 18'd0;
                    game_loaded <= 1'b1;
                    loading_rom <= 1'b0;
                    status <= ST_RUNNING;
                    state <= S_IDLE;
                end
            end

            // ---------------------------------------------------- save file in
            S_SAV_BEGIN: begin
                sav_pending <= 1'b0;
                sav_event <= 1'b0;
                save_attached <= 1'b0;
                save_wanted <= 1'b0;
                sector <= 32'd0;
                settle <= SETTLE;
                if (sav_usable) begin
                    loading_sav <= 1'b1;
                    status <= ST_LOADING;
                    state <= S_SAV_READ;
                end else begin
                    // removed, too small, or nothing to keep: not used
                    state <= S_IDLE;
                end
            end
            S_SAV_READ: begin
                if (sav_pending || rom_pending) state <= S_ABANDON;
                else if (settle != 32'd0) settle <= settle - 32'd1;
                else begin
                    req_start <= 1'b1;
                    req_write <= 1'b0;
                    req_drive <= 1'b1;
                    req_sector <= sector;
                    state <= S_SAV_WAIT;
                end
            end
            S_SAV_WAIT: begin
                if ((sav_pending || rom_pending) && sdstate != SD_TRANSFER &&
                    !req_start && !sd_done) begin
                    req_cancel <= 1'b1;
                    if (sdstate == SD_IDLE) state <= S_ABANDON;
                end
                if (sd_done) begin
                    if (sav_pending || rom_pending) state <= S_ABANDON;
                    else begin
                        copy_save <= 1'b1;
                        word <= 7'd0;
                        state <= S_COPY0;
                    end
                end
            end
            S_SAV_NEXT: begin
                sector <= sector + 32'd1;
                if (sector + 32'd1 < {23'd0, save_sectors}) state <= S_SAV_READ;
                else begin
                    save_attached <= 1'b1;
                    forget_dirty <= 1'b1;
                    loading_sav <= 1'b0;
                    status <= ST_RUNNING;
                    state <= S_IDLE;
                end
            end

            // ---------------------------------------------------- save file out
            S_WR_BEGIN: begin
                clear_dirty <= 1'b1;        // a write from now on counts again
                save_wanted <= 1'b0;
                sector <= 32'd0;
                sav_event <= 1'b0;
                if (sav_pending) state <= S_ABANDON;
                else state <= S_FILL0;
                word <= 7'd0;
            end
            // SDRAM -> sector buffer
            S_FILL0: begin
                if (!mem_req) begin
                    mem_req <= 1'b1;
                    mem_we <= 1'b0;
                    mem_addr <= CRAM_BASE[22:2] + {sector[13:0], word};
                end else if (mem_ack) begin
                    mem_req <= 1'b0;
                    state <= S_FILL1;
                end
            end
            S_FILL1:
                if (mem_rvalid) begin
                    shift <= mem_rdata;
                    step <= 3'd0;
                    state <= S_FILL2;
                end
            S_FILL2: begin
                buf_we <= 1'b1;
                buf_addr <= {word, step[1:0]};
                buf_din <= shift[7:0];
                shift <= {8'h00, shift[31:8]};
                step <= step + 3'd1;
                if (step == 3'd3) begin
                    word <= word + 7'd1;
                    if (word == 7'd127) state <= S_WR_REQ;
                    else state <= S_FILL0;
                end
            end
            S_WR_REQ: begin
                // drive 1 has changed: nothing may be written any more
                if (sav_event || sav_pending) state <= S_ABANDON;
                else if (!buf_we) begin
                    req_start <= 1'b1;
                    req_write <= 1'b1;
                    req_drive <= 1'b1;
                    req_sector <= sector;
                    state <= S_WR_WAIT;
                end
            end
            S_WR_WAIT: begin
                if ((sav_event || sav_pending) && sdstate != SD_TRANSFER &&
                    !req_start && !sd_done) begin
                    req_cancel <= 1'b1;
                    if (sdstate == SD_IDLE) state <= S_ABANDON;
                end
                if (sd_done) begin
                    sector <= sector + 32'd1;
                    word <= 7'd0;
                    if (sav_event || sav_pending) state <= S_ABANDON;
                    else if (sector + 32'd1 < {23'd0, save_sectors}) state <= S_FILL0;
                    else begin
                        if (flushing) begin
                            flushing <= 1'b0;
                            state <= S_ROM_BEGIN;
                        end else
                            state <= S_IDLE;
                    end
                end
            end

            // give up what was being done; S_IDLE takes the next request
            S_ABANDON: begin
                loading_rom <= 1'b0;
                loading_sav <= 1'b0;
                if (flushing) begin
                    flushing <= 1'b0;
                    save_attached <= 1'b0;
                end
                if (status == ST_LOADING && game_loaded) status <= ST_RUNNING;
                mem_req <= 1'b0;
                state <= S_IDLE;
            end
            default: state <= S_IDLE;
            endcase

            // ---------------------------------------------------- mounts
            // (last, so that a mount arriving now wins over the sequencer)
            if (image_mounted[0]) begin
                rom_pending <= 1'b1;
                rom_new_size <= image_size;
                sav_pending <= 1'b0;      // it belonged to the old cartridge
            end
            if (image_mounted[1]) begin
                sav_pending <= 1'b1;
                sav_new_size <= image_size;
                sav_event <= 1'b1;
                save_attached <= 1'b0;
                save_wanted <= 1'b0;
            end
        end
    end
endmodule
