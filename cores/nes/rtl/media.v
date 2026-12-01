// Cartridge and save RAM: everything between the Companion's two drives and
// the console's memory. Written for this project; the SD request handshake is
// the one of MiSTle's sd_card.v.
//
// Drive 0 is the cartridge (.nes), drive 1 the battery save file (.sav, a raw
// copy of the cartridge RAM). The Pico only ever "mounts" a file: it reports
// the size (0 = ejected) and this module reads and writes the file's sectors.
//
// Cartridge change:  console held in reset, file read sector by sector into a
//   buffer and fed to NESTang's GameLoader, cartridge RAM cleared, save file
//   (if the game has a battery and a file is mounted) copied into it, then the
//   console is released.
// Save writing:      on request (overlay opened, menu button, or a cartridge
//   change with unwritten saves) the cartridge RAM is copied back to the file
//   while the game keeps running.
//
// A save file belongs to the first battery cartridge that is started after it
// was mounted. Starting a different cartridge leaves it alone, until a save
// file is mounted again: choosing another game can then never overwrite it.
//
// Only sectors that lie wholly inside the mounted file are ever written.
module media #(
    // clock cycles of quiet after a mount before acting on it: the Pico sends
    // "ejected" and "inserted" in turn, and maps the file just after
    parameter [31:0] DEBOUNCE = 32'd2_160_000,          // 100 ms
    // a cancelled card request that the card never takes up is dropped after this
    parameter [31:0] STUCK = 32'd32_400_000,            // 1.5 s
    parameter [3:0]  FEED_GAP = 4'd8,                   // cycles per ROM byte
    parameter [16:0] CLEAR_BYTES = 17'd65536,           // cartridge RAM
    parameter [7:0]  MAX_SAVE_SECTORS = 8'd128          // 64 KB
) (
    input  wire        clk,
    input  wire        reset,
    input  wire        ram_ready,        // SDRAM has been set up

    // sd_card, drives 0 and 1
    input  wire [1:0]  image_mounted,
    input  wire [31:0] image_size,
    output reg  [1:0]  sd_rstart,
    output reg  [1:0]  sd_wstart,
    output reg  [31:0] sd_rsector,
    input  wire        sd_rbusy,
    input  wire        sd_rdone,
    input  wire        sd_outen,
    input  wire [8:0]  sd_outaddr,
    input  wire [7:0]  sd_outbyte,
    output wire [7:0]  sd_inbyte,

    // NESTang GameLoader
    output reg         ld_reset,
    output reg         loading,          // GameLoader owns the CPU memory port
    output reg  [7:0]  ld_data,
    output reg         ld_strobe,
    input  wire        ld_done,
    input  wire        ld_error,
    input  wire [63:0] ld_flags,

    // SDRAM, extra port: toggle dma_req, wait for dma_ack to follow
    output reg         dma_req,
    output reg         dma_we,
    output reg  [21:0] dma_addr,
    output reg  [7:0]  dma_din,
    input  wire        dma_ack,
    input  wire [7:0]  dma_dout,

    // the console
    input  wire        cart_ram_write,   // the game wrote into cartridge RAM
    output reg         cart_ready,       // may leave reset
    output reg  [63:0] mapper_flags,

    // requests
    input  wire        osd_open,
    input  wire        autosave,
    input  wire        save_now,

    // state, for the picture border and the LEDs
    output wire        busy_loading,
    output wire        busy_saving,
    output reg         load_error,
    output reg         save_attached,    // saves go to the mounted file
    output reg         save_dirty        // cartridge RAM not yet written back
);
    localparam [21:0] CART_RAM = 22'h3C0000;

    // ---- what is mounted ------------------------------------------------
    reg [31:0] rom_size, sav_size;
    reg        rom_changed, sav_changed;
    reg [31:0] quiet;

    // sectors of the save file that may be used: whole ones, at least 8 KB
    wire [22:0] sav_whole = sav_size[31:9];
    wire        sav_usable = sav_size >= 32'd8192;
    wire [7:0]  sav_sectors = (sav_whole >= {15'd0, MAX_SAVE_SECTORS}) ?
                              MAX_SAVE_SECTORS : sav_whole[7:0];

    wire has_battery = mapper_flags[25];

    // ---- the sector buffer ----------------------------------------------
    reg [7:0] buffer [0:511] /* synthesis syn_ramstyle="block_ram" */;
    reg [7:0] buffer_q;
    reg [9:0] index;                  // 0..512
    reg       buffer_from_dma;        // write dma_dout at index
    reg       card_reading, card_writing;

    wire       buffer_we = card_reading ? sd_outen : buffer_from_dma;
    wire [8:0] buffer_a = card_reading ? sd_outaddr :
                          card_writing ? sd_outaddr : index[8:0];
    always @(posedge clk) begin
        if (buffer_we)
            buffer[buffer_a] <= card_reading ? sd_outbyte : dma_dout;
        buffer_q <= buffer[buffer_a];
    end
    assign sd_inbyte = buffer_q;

    // ---- one card request at a time --------------------------------------
    localparam C_IDLE = 2'd0, C_REQUEST = 2'd1, C_WAIT = 2'd2;
    reg [1:0]  card;
    reg        card_go_read, card_go_write;   // one cycle: start a request
    reg        card_drive;
    reg [31:0] card_sector;
    reg        card_cancel;                   // one cycle: give up
    reg        cancelled;
    reg        card_done;                     // one cycle: finished, data good
    reg [31:0] stuck;

    wire card_idle = card == C_IDLE;

    always @(posedge clk) begin
        card_done <= 1'b0;
        if (reset) begin
            card <= C_IDLE;
            sd_rstart <= 2'b00;
            sd_wstart <= 2'b00;
            sd_rsector <= 32'd0;
            card_reading <= 1'b0;
            card_writing <= 1'b0;
            cancelled <= 1'b0;
            stuck <= 32'd0;
        end else begin
            case (card)
                C_IDLE: begin
                    cancelled <= 1'b0;
                    stuck <= 32'd0;
                    if (card_go_read || card_go_write) begin
                        sd_rsector <= card_sector;
                        if (card_go_read) sd_rstart[card_drive] <= 1'b1;
                        else sd_wstart[card_drive] <= 1'b1;
                        card_reading <= card_go_read;
                        card_writing <= card_go_write;
                        card <= C_REQUEST;
                    end
                end
                C_REQUEST: begin
                    if (sd_rbusy || sd_rdone) begin
                        sd_rstart <= 2'b00;
                        sd_wstart <= 2'b00;
                        card <= C_WAIT;
                    end
                    // A write that is given up is withdrawn at once, so that it
                    // cannot be carried out against a newly mounted file. A read
                    // is left standing: if the card takes it up the data is
                    // thrown away. Either way a request nobody answers (the
                    // Pico has closed the file) is dropped after a while.
                    if (card_cancel) begin
                        cancelled <= 1'b1;
                        sd_wstart <= 2'b00;
                    end
                    if (cancelled || card_cancel) begin
                        stuck <= stuck + 32'd1;
                        if (stuck >= STUCK && !sd_rbusy) begin
                            sd_rstart <= 2'b00;
                            sd_wstart <= 2'b00;
                            card_reading <= 1'b0;
                            card_writing <= 1'b0;
                            card <= C_IDLE;
                        end
                    end
                end
                C_WAIT: begin
                    if (card_cancel) cancelled <= 1'b1;
                    if (sd_rdone) begin
                        card_done <= !(cancelled || card_cancel);
                        card_reading <= 1'b0;
                        card_writing <= 1'b0;
                        card <= C_IDLE;
                    end
                end
                default: card <= C_IDLE;
            endcase
        end
    end

    // ---- requests to write the save -------------------------------------
    reg osd_open_d, save_now_d;
    reg flush_wanted;

    // attached only between a successful start and the next change of files
    wire can_flush = save_attached;
    wire ask_flush = (osd_open && !osd_open_d && autosave && save_dirty) ||
                     (save_now && !save_now_d);

    // ---- cartridge signature, to tell games apart ------------------------
    reg [15:0] crc;
    reg [39:0] bound_to;
    reg        bound;
    wire [39:0] signature = {rom_size[23:0], crc};

    function [15:0] crc16(input [15:0] c, input [7:0] d);
        integer i;
        reg [15:0] v;
        begin
            v = c ^ {d, 8'h00};
            for (i = 0; i < 8; i = i + 1)
                v = v[15] ? {v[14:0], 1'b0} ^ 16'h1021 : {v[14:0], 1'b0};
            crc16 = v;
        end
    endfunction

    // ---- the main sequence ------------------------------------------------
    localparam S_IDLE = 4'd0,  S_ABORT = 4'd1,
               S_ROM_REQ = 4'd2, S_ROM_FEED = 4'd3, S_ROM_END = 4'd4,
               S_CLEAR = 4'd5, S_SAVE_PICK = 4'd6, S_SAVE_REQ = 4'd7,
               S_SAVE_COPY = 4'd8, S_START = 4'd9,
               S_FLUSH_FETCH = 4'd10, S_FLUSH_WRITE = 4'd11;
    reg [3:0]  state;
    reg [22:0] rom_left;              // bytes of the file not yet fed
    reg [9:0]  chunk;                 // bytes of this sector to use
    reg [3:0]  gap;
    reg [7:0]  sector_n;              // save file sector
    reg [31:0] rom_sector;
    reg [16:0] clear_n;
    reg        dma_busy;
    reg        waiting;               // a card request is on its way
    reg [1:0]  feed_step;
    reg [3:0]  settle;

    wire dma_idle = dma_ack == dma_req;

    assign busy_loading = state != S_IDLE && state != S_FLUSH_FETCH &&
                          state != S_FLUSH_WRITE;
    assign busy_saving = state == S_FLUSH_FETCH || state == S_FLUSH_WRITE;

    wire in_load = state >= S_ROM_REQ && state <= S_START;

    always @(posedge clk) begin
        ld_reset <= 1'b0;
        ld_strobe <= 1'b0;
        card_go_read <= 1'b0;
        card_go_write <= 1'b0;
        card_cancel <= 1'b0;
        buffer_from_dma <= 1'b0;
        osd_open_d <= osd_open;
        save_now_d <= save_now;

        if (reset) begin
            rom_size <= 32'd0; sav_size <= 32'd0;
            rom_changed <= 1'b0; sav_changed <= 1'b0;
            quiet <= 32'd0;
            state <= S_IDLE;
            loading <= 1'b0;
            ld_data <= 8'd0;
            dma_req <= 1'b0; dma_we <= 1'b0; dma_addr <= 22'd0; dma_din <= 8'd0;
            cart_ready <= 1'b0;
            mapper_flags <= 64'd0;
            load_error <= 1'b0;
            save_attached <= 1'b0;
            save_dirty <= 1'b0;
            flush_wanted <= 1'b0;
            bound <= 1'b0; bound_to <= 40'd0;
            dma_busy <= 1'b0;
            waiting <= 1'b0;
            index <= 10'd0;
            crc <= 16'hffff;
        end else begin
            if (quiet != 32'd0) quiet <= quiet - 32'd1;

            if (cart_ram_write && cart_ready && has_battery) save_dirty <= 1'b1;
            if (ask_flush) flush_wanted <= 1'b1;

            case (state)
                S_IDLE: begin
                    waiting <= 1'b0;
                    if (flush_wanted) begin
                        flush_wanted <= 1'b0;
                        // never in the very cycle the save file is replaced
                        if (can_flush && !image_mounted[1]) begin
                            save_dirty <= cart_ram_write;
                            sector_n <= 8'd0;
                            index <= 10'd0;
                            dma_busy <= 1'b0;
                            state <= S_FLUSH_FETCH;
                        end
                    end else if (ram_ready && quiet == 32'd0 && card_idle && dma_idle &&
                                 image_mounted == 2'b00) begin
                        // (a mount arriving now is seen first: nothing may
                        // start on the size and place of the file before)
                        if (rom_changed) begin
                            if (save_dirty && can_flush && autosave) begin
                                cart_ready <= 1'b0;          // stop the old game
                                flush_wanted <= 1'b1;        // and keep its saves
                            end else begin
                                rom_changed <= 1'b0;
                                sav_changed <= 1'b0;
                                cart_ready <= 1'b0;
                                save_attached <= 1'b0;
                                save_dirty <= 1'b0;
                                load_error <= 1'b0;
                                if (rom_size == 32'd0) begin
                                    mapper_flags <= 64'd0;   // cartridge removed
                                end else if (rom_size < 32'd16 || rom_size > 32'h400200) begin
                                    load_error <= 1'b1;
                                end else begin
                                    loading <= 1'b1;
                                    ld_reset <= 1'b1;
                                    crc <= 16'hffff;
                                    rom_left <= rom_size[22:0];
                                    rom_sector <= 32'd0;
                                    state <= S_ROM_REQ;
                                end
                            end
                        end else if (sav_changed) begin
                            sav_changed <= 1'b0;
                            save_attached <= 1'b0;
                            save_dirty <= 1'b0;
                            // a save file for the running battery game: start the
                            // game again with it
                            if (cart_ready && has_battery && sav_usable) begin
                                cart_ready <= 1'b0;
                                clear_n <= 17'd0;
                                dma_busy <= 1'b0;
                                state <= S_CLEAR;
                            end
                        end
                    end
                end

                // wait for a cancelled card or memory request to end
                S_ABORT: begin
                    loading <= 1'b0;
                    if (card_idle && dma_idle) state <= S_IDLE;
                end

                // ---- the cartridge ----
                S_ROM_REQ: begin
                    if (!waiting && card_idle && !card_go_read) begin
                        card_drive <= 1'b0;
                        card_sector <= rom_sector;
                        card_go_read <= 1'b1;
                        waiting <= 1'b1;
                    end else if (card_done) begin
                        waiting <= 1'b0;
                        chunk <= (rom_left > 23'd512) ? 10'd512 : rom_left[9:0];
                        index <= 10'd0;
                        gap <= 4'd0;
                        feed_step <= 2'd0;
                        state <= S_ROM_FEED;
                    end
                end

                S_ROM_FEED: begin
                    // one byte every FEED_GAP cycles: GameLoader writes it to
                    // memory in the two cycles after the strobe
                    gap <= gap + 4'd1;
                    if (gap == 4'd2) begin
                        ld_data <= buffer_q;
                        ld_strobe <= 1'b1;
                        crc <= crc16(crc, buffer_q);
                    end
                    if (gap == FEED_GAP - 4'd1) begin
                        gap <= 4'd0;
                        if (index == chunk - 10'd1) begin
                            rom_left <= rom_left - {13'd0, chunk};
                            rom_sector <= rom_sector + 32'd1;
                            settle <= 4'd15;
                            state <= S_ROM_END;
                        end else
                            index <= index + 10'd1;
                    end
                end

                S_ROM_END: begin
                    if (settle != 4'd0) settle <= settle - 4'd1;
                    else if (ld_error) begin
                        loading <= 1'b0;
                        load_error <= 1'b1;
                        state <= S_IDLE;
                    end else if (ld_done) begin
                        loading <= 1'b0;
                        mapper_flags <= ld_flags;
                        clear_n <= 17'd0;
                        dma_busy <= 1'b0;
                        state <= S_CLEAR;
                    end else if (rom_left != 23'd0) begin
                        state <= S_ROM_REQ;
                    end else begin
                        loading <= 1'b0;             // the file is too short
                        load_error <= 1'b1;
                        state <= S_IDLE;
                    end
                end

                // ---- cartridge RAM: cleared, then filled from the save ----
                S_CLEAR: begin
                    if (!dma_busy && dma_idle) begin
                        if (clear_n == CLEAR_BYTES) state <= S_SAVE_PICK;
                        else begin
                            dma_we <= 1'b1;
                            dma_addr <= CART_RAM + {5'd0, clear_n};
                            dma_din <= 8'h00;
                            dma_req <= !dma_req;
                            dma_busy <= 1'b1;
                        end
                    end else if (dma_busy && dma_idle) begin
                        dma_busy <= 1'b0;
                        clear_n <= clear_n + 17'd1;
                    end
                end

                S_SAVE_PICK: begin
                    waiting <= 1'b0;
                    sector_n <= 8'd0;
                    if (has_battery && sav_usable && (!bound || bound_to == signature))
                        state <= S_SAVE_REQ;
                    else
                        state <= S_START;
                end

                S_SAVE_REQ: begin
                    if (!waiting && card_idle && !card_go_read) begin
                        card_drive <= 1'b1;
                        card_sector <= {24'd0, sector_n};
                        card_go_read <= 1'b1;
                        waiting <= 1'b1;
                    end else if (card_done) begin
                        waiting <= 1'b0;
                        index <= 10'd0;
                        dma_busy <= 1'b0;
                        feed_step <= 2'd0;
                        state <= S_SAVE_COPY;
                    end
                end

                S_SAVE_COPY: begin
                    if (feed_step != 2'd2) feed_step <= feed_step + 2'd1;  // buffer_q
                    else if (!dma_busy && dma_idle) begin
                        dma_we <= 1'b1;
                        dma_addr <= CART_RAM + {5'd0, sector_n, index[8:0]};
                        dma_din <= buffer_q;
                        dma_req <= !dma_req;
                        dma_busy <= 1'b1;
                    end else if (dma_busy && dma_idle) begin
                        dma_busy <= 1'b0;
                        feed_step <= 2'd0;
                        if (index == 10'd511) begin
                            if (sector_n + 8'd1 == sav_sectors) begin
                                save_attached <= 1'b1;
                                bound <= 1'b1;
                                bound_to <= signature;
                                state <= S_START;
                            end else begin
                                sector_n <= sector_n + 8'd1;
                                state <= S_SAVE_REQ;
                            end
                        end else
                            index <= index + 10'd1;
                    end
                end

                S_START: begin
                    cart_ready <= 1'b1;
                    save_dirty <= 1'b0;
                    state <= S_IDLE;
                end

                // ---- writing the save back ----
                S_FLUSH_FETCH: begin
                    if (buffer_from_dma) begin
                        // the byte is being stored this cycle
                        if (index == 10'd511) begin
                            waiting <= 1'b0;
                            state <= S_FLUSH_WRITE;
                        end else
                            index <= index + 10'd1;
                    end else if (!dma_busy && dma_idle) begin
                        dma_we <= 1'b0;
                        dma_addr <= CART_RAM + {5'd0, sector_n, index[8:0]};
                        dma_req <= !dma_req;
                        dma_busy <= 1'b1;
                    end else if (dma_busy && dma_idle) begin
                        dma_busy <= 1'b0;
                        buffer_from_dma <= 1'b1;
                    end
                end

                S_FLUSH_WRITE: begin
                    if (!waiting && card_idle && !card_go_write) begin
                        card_drive <= 1'b1;
                        card_sector <= {24'd0, sector_n};
                        card_go_write <= 1'b1;
                        waiting <= 1'b1;
                    end else if (card_done) begin
                        waiting <= 1'b0;
                        if (sector_n + 8'd1 == sav_sectors) state <= S_IDLE;
                        else begin
                            sector_n <= sector_n + 8'd1;
                            index <= 10'd0;
                            dma_busy <= 1'b0;
                            state <= S_FLUSH_FETCH;
                        end
                    end
                end

                default: state <= S_IDLE;
            endcase

            // ---- mounts come last: they overrule whatever was under way ----
            if (image_mounted[0]) begin
                rom_size <= image_size;
                rom_changed <= 1'b1;
                quiet <= DEBOUNCE;
                if (in_load) begin
                    card_cancel <= 1'b1;
                    card_go_read <= 1'b0;
                    cart_ready <= 1'b0;
                    state <= S_ABORT;
                end
            end
            if (image_mounted[1]) begin
                sav_size <= image_size;
                sav_changed <= 1'b1;
                quiet <= DEBOUNCE;
                bound <= 1'b0;
                save_attached <= 1'b0;
                save_dirty <= 1'b0;
                if (busy_saving) begin
                    // never carry on writing into a file that has been replaced
                    card_cancel <= 1'b1;
                    card_go_write <= 1'b0;
                    flush_wanted <= 1'b0;
                    state <= S_ABORT;
                end else if (in_load) begin
                    // start the cartridge over, with the new file
                    card_cancel <= 1'b1;
                    card_go_read <= 1'b0;
                    cart_ready <= 1'b0;
                    rom_changed <= 1'b1;
                    state <= S_ABORT;
                end
            end
        end
    end
endmodule
