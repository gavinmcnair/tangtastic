// Cartridge and save RAM controller. Written for this project.
//
// Takes the Companion's "image inserted" reports from sd_card.v and moves the
// files between the SD card and SDRAM, one 512 byte sector at a time through
// its own buffer:
//
//   drive 0  cartridge (.sms, or .gg recognised by its header)
//   drive 1  save RAM image (.sav, normally 32 KB)
//   drive 2  Game Gear cartridge (.gg: Game Gear whatever the header says)
//
// A cartridge may arrive at any time, before or after the Pico releases the
// core's reset, and a new one replaces the old one. The console is allowed to
// run only while run_ok is high.
//
// Save RAM is written back to its file about a second after the game stops
// writing to it, at the latest eight seconds after the first unsaved write,
// when the overlay is opened, and from the menu. Only 512 byte pieces that
// changed are written, and never beyond the end of the file.
//
// A save file belongs to the cartridge it was first used with: when another
// cartridge is inserted, unsaved data are written to it and it is then let go,
// so one game cannot overwrite another's save. A save file mounted after the
// new cartridge is used for that one.
module cart_ctrl #(
    parameter integer SETTLE      = 1 << 20,     // after a mount, before reading
    parameter integer IDLE_FLUSH  = 64_800_000,  // quiet time before autosave
    parameter integer MAX_AGE     = 518_400_000, // longest an unsaved write waits
    parameter integer RETRY       = 130_000_000, // ask the Pico again after this
    parameter integer GAP         = 256,         // between sectors: Pico's turn
    parameter integer DRAIN       = 1 << 25      // quiet after a withdrawal
                                                 // (half a second: the Pico
                                                 // may still be answering)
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

    // SDRAM, through sms_memory's second port
    output reg         ld_valid,
    output reg         ld_wr,
    output reg  [22:0] ld_addr,
    output reg  [7:0]  ld_wdata,
    input  wire        ld_ack,
    input  wire [7:0]  ld_rdata,

    // the console wrote to save RAM
    input  wire        save_written,
    input  wire [5:0]  save_written_sector,

    input  wire [1:0]  cfg_mode,       // 0 auto, 1 Master System, 2 Game Gear
    input  wire        flush_now,      // pulse: write unsaved data now

    output wire        run_ok,
    output reg         cart_present,
    output wire        gg,             // Game Gear mode
    output reg  [21:0] rom_mask,
    output wire        loading,
    output reg         load_error,
    output reg         save_attached,
    output wire        save_dirty,     // unsaved data and somewhere to put them
    output wire        flushing
);
    localparam [22:0] SAVE_BASE = 23'h400000;
    localparam [31:0] ROM_MAX = 32'h400000;

    localparam [4:0]
        IDLE        = 5'd0,
        CART_BEGIN  = 5'd1,
        CART_DETACH = 5'd2,
        CART_SETTLE = 5'd3,
        CART_RD     = 5'd4,
        CART_COPY   = 5'd5,
        CART_PAD    = 5'd6,
        CLEAR       = 5'd7,
        SAVE_LOAD   = 5'd8,
        SAVE_COPY   = 5'd9,
        DONE        = 5'd10,
        FLUSH_NEXT  = 5'd11,
        FLUSH_COPY  = 5'd12,
        FLUSH_DONE  = 5'd13,
        SD_REQ      = 5'd14,
        SD_PAUSE    = 5'd15,
        SD_DRAIN    = 5'd16,
        SD_BUSY     = 5'd17,
        GAPWAIT     = 5'd18;

    reg [4:0]  state, sd_ret, flush_ret, gap_ret;
    reg [31:0] count;          // settle, retry, gap and drain timer

    // reports from the Pico, held until the state machine takes them
    reg        ev_cart, ev_save;
    reg [31:0] ev_cart_size;
    reg [1:0]  ev_cart_drive;
    reg        ev_cart_big;

    reg [1:0]  cart_drive;     // drive of the cartridge being loaded or loaded
    reg        cart_active;    // a cartridge has been accepted
    reg [31:0] data_len;       // bytes of ROM in the file
    reg [31:0] pad_len;        // rounded up to a power of two
    reg        skip_header;
    reg [22:0] done_bytes;     // bytes put in SDRAM
    reg [31:0] sector;

    // save RAM
    reg [6:0]  save_sectors;
    reg        save_used;      // belongs to a cartridge
    reg        detach_pending;
    reg [63:0] dirty;
    reg [31:0] idle_time, age;
    reg        flush_req;
    reg [6:0]  fsec;           // sector being written back
    reg [6:0]  lsec;           // sector being loaded

    // byte copy between the sector buffer and SDRAM
    reg [9:0]  idx;
    reg [1:0]  step;

    // SD request
    reg        sd_write;
    reg [2:0]  sd_drive;
    reg        sd_cancelled;

    // "TMR SEGA" header: its last byte holds the region in the top four bits
    reg        hdr_match, hdr_found;
    reg [3:0]  hdr_region;

    wire hdr_gg = hdr_found && (hdr_region == 4'd5 || hdr_region == 4'd6 ||
                                hdr_region == 4'd7);
    assign gg = cfg_mode == 2'd2 ||
                (cfg_mode != 2'd1 && (cart_drive == 2'd2 || hdr_gg));

    assign run_ok = cart_present && !ev_cart && !(ev_save && save_attached);
    assign loading = (cart_active && !cart_present) || ev_cart && ev_cart_size != 0;

    wire [63:0] save_mask = save_sectors[6] ? {64{1'b1}} :
                            ~({64{1'b1}} << save_sectors[5:0]);
    wire        dirty_valid = (dirty & save_mask) != 64'd0;
    assign save_dirty = save_attached && dirty_valid;
    assign flushing = state != IDLE && (state == FLUSH_NEXT || state == FLUSH_COPY ||
                      state == FLUSH_DONE || (sd_write && state >= SD_REQ));

    assign rstart = (state == SD_REQ && !sd_write) ? (8'd1 << sd_drive) : 8'd0;
    assign wstart = (state == SD_REQ &&  sd_write) ? (8'd1 << sd_drive) : 8'd0;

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

    function automatic [31:0] pow2_ceil(input [31:0] value);
        integer i;
        begin
            pow2_ceil = 32'd8192;
            for (i = 13; i < 22; i = i + 1)
                if (value > (32'd1 << i)) pow2_ceil = 32'd1 << (i + 1);
        end
    endfunction

    function automatic [7:0] tmr(input [2:0] i);
        case (i)
            3'd0: tmr = "T";
            3'd1: tmr = "M";
            3'd2: tmr = "R";
            3'd3: tmr = " ";
            3'd4: tmr = "S";
            3'd5: tmr = "E";
            3'd6: tmr = "G";
            default: tmr = "A";
        endcase
    endfunction

    // the cartridge header sits at 0x1FF0, 0x3FF0 or 0x7FF0
    wire hdr_area = done_bytes[22:15] == 8'd0 && done_bytes[12:4] == 9'h1ff &&
                    (done_bytes[14:13] == 2'b00 || done_bytes[14:13] == 2'b01 ||
                     done_bytes[14:13] == 2'b11);

    wire [31:0] ev_data_len = (ev_cart_size[9:0] == 10'h200) ?
                              ev_cart_size - 32'd512 : ev_cart_size;
    wire [31:0] size32 = image_size[63:32] != 32'd0 ? 32'hffffffff : image_size[31:0];
    wire        cart_event = image_mounted[0] || image_mounted[2];
    wire [1:0]  cart_event_drive = image_mounted[2] ? 2'd2 : 2'd0;
    // an ejection counts only for the drive whose cartridge is in use
    wire        cart_event_counts = cart_event && (size32 != 32'd0 ||
                    (ev_cart ? ev_cart_size != 32'd0 && ev_cart_drive == cart_event_drive
                             : (cart_active && cart_drive == cart_event_drive)));
    wire        cart_cancel = (sd_drive == 3'd1) ? ev_save : ev_cart;

    always @(posedge clk) begin
        buf_we <= 1'b0;

        // autosave timers
        if (dirty_valid) begin
            if (idle_time != IDLE_FLUSH) idle_time <= idle_time + 32'd1;
            if (age != MAX_AGE) age <= age + 32'd1;
        end else begin
            idle_time <= 32'd0;
            age <= 32'd0;
        end
        if (flush_now) flush_req <= 1'b1;

        case (state)
            IDLE:
                if (ev_cart) begin
                    ev_cart <= 1'b0;
                    cart_present <= 1'b0;
                    cart_active <= ev_cart_size != 32'd0;
                    load_error <= 1'b0;
                    cart_drive <= ev_cart_drive;
                    skip_header <= ev_cart_size[9:0] == 10'h200;
                    data_len <= ev_cart_big ? 32'hffffffff : ev_data_len;
                    state <= CART_BEGIN;
                end else if (ev_save) begin
                    ev_save <= 1'b0;
                    if (save_attached && cart_present) begin
                        cart_present <= 1'b0;     // restart with the save in place
                        idx <= 10'd0;
                        done_bytes <= 23'd0;
                        step <= 2'd0;
                        state <= CLEAR;
                    end
                end else if (save_dirty && (idle_time == IDLE_FLUSH ||
                                            age == MAX_AGE || flush_req)) begin
                    flush_req <= 1'b0;
                    fsec <= 7'd0;
                    flush_ret <= IDLE;
                    state <= FLUSH_NEXT;
                end else if (flush_req && !save_dirty)
                    flush_req <= 1'b0;

            CART_BEGIN:
                if (detach_pending && save_dirty) begin
                    fsec <= 7'd0;
                    flush_ret <= CART_DETACH;
                    state <= FLUSH_NEXT;
                end else
                    state <= CART_DETACH;

            CART_DETACH: begin
                if (detach_pending) begin
                    detach_pending <= 1'b0;
                    save_attached <= 1'b0;
                    save_used <= 1'b0;
                    dirty <= 64'd0;
                end
                if (!cart_active)
                    state <= IDLE;
                else if (data_len == 32'd0 || data_len > ROM_MAX) begin
                    load_error <= 1'b1;
                    cart_active <= 1'b0;
                    state <= IDLE;
                end else begin
                    pad_len <= pow2_ceil(data_len);
                    sector <= {31'd0, skip_header};
                    done_bytes <= 23'd0;
                    hdr_match <= 1'b0;
                    hdr_found <= 1'b0;
                    hdr_region <= 4'd0;
                    count <= 32'd0;
                    state <= CART_SETTLE;
                end
            end

            // let the Pico finish telling sd_card where the file is
            CART_SETTLE:
                if (ev_cart)
                    state <= IDLE;
                else if (count < SETTLE || !ram_ready)
                    count <= count + 32'd1;
                else begin
                    rom_mask <= pad_len[21:0] - 22'd1;
                    state <= CART_RD;
                end

            CART_RD: begin
                sd_write <= 1'b0;
                sd_drive <= {1'b0, cart_drive};
                rsector <= sector;
                sd_cancelled <= 1'b0;
                sd_ret <= CART_COPY;
                count <= 32'd0;
                idx <= 10'd0;
                step <= 2'd0;
                state <= SD_REQ;
            end

            CART_COPY:
                if (sd_cancelled)
                    state <= IDLE;
                else case (step)
                    2'd0: begin buf_addr <= idx[8:0]; step <= 2'd1; end
                    2'd1: step <= 2'd2;
                    2'd2: begin
                        ld_valid <= 1'b1;
                        ld_wr <= 1'b1;
                        ld_addr <= done_bytes;
                        ld_wdata <= buf_dout;
                        step <= 2'd3;
                    end
                    default: if (ld_ack) begin
                        ld_valid <= 1'b0;
                        step <= 2'd0;
                        if (hdr_area) begin
                            if (!done_bytes[3])
                                hdr_match <= (done_bytes[2:0] == 3'd0 || hdr_match) &&
                                             ld_wdata == tmr(done_bytes[2:0]);
                            else if (done_bytes[3:0] == 4'hf && hdr_match) begin
                                hdr_found <= 1'b1;
                                hdr_region <= ld_wdata[7:4];
                            end
                        end
                        done_bytes <= done_bytes + 23'd1;
                        if ({9'd0, done_bytes} + 32'd1 == data_len) begin
                            state <= CART_PAD;
                        end else if (idx == 10'd511) begin
                            sector <= sector + 32'd1;
                            if (ev_cart)
                                state <= IDLE;
                            else begin
                                count <= 32'd0;
                                gap_ret <= CART_RD;
                                state <= GAPWAIT;
                            end
                        end else
                            idx <= idx + 10'd1;
                    end
                endcase

            GAPWAIT:
                if (count < GAP) count <= count + 32'd1;
                else state <= gap_ret;

            // fill up to the power of two the address mask covers
            CART_PAD:
                if (!ld_valid) begin
                    if (ev_cart)
                        state <= IDLE;
                    else if ({9'd0, done_bytes} < pad_len) begin
                        ld_valid <= 1'b1;
                        ld_wr <= 1'b1;
                        ld_addr <= done_bytes;
                        ld_wdata <= 8'h00;
                    end else begin
                        done_bytes <= 23'd0;
                        state <= CLEAR;
                    end
                end else if (ld_ack) begin
                    ld_valid <= 1'b0;
                    done_bytes <= done_bytes + 23'd1;
                end

            // empty save RAM reads as 0xFF
            CLEAR:
                if (!ld_valid) begin
                    if (ev_cart)
                        state <= IDLE;
                    else if (done_bytes < 23'h8000) begin
                        ld_valid <= 1'b1;
                        ld_wr <= 1'b1;
                        ld_addr <= SAVE_BASE | done_bytes;
                        ld_wdata <= 8'hff;
                    end else begin
                        lsec <= 7'd0;
                        ev_save <= 1'b0;      // what is mounted now is loaded now
                        dirty <= 64'd0;
                        state <= SAVE_LOAD;
                    end
                end else if (ld_ack) begin
                    ld_valid <= 1'b0;
                    done_bytes <= done_bytes + 23'd1;
                end

            SAVE_LOAD:
                if (ev_cart)
                    state <= IDLE;
                else if (ev_save || !save_attached || lsec >= save_sectors)
                    state <= DONE;
                else begin
                    sd_write <= 1'b0;
                    sd_drive <= 3'd1;
                    rsector <= {25'd0, lsec};
                    sd_cancelled <= 1'b0;
                    sd_ret <= SAVE_COPY;
                    count <= 32'd0;
                    idx <= 10'd0;
                    step <= 2'd0;
                    state <= SD_REQ;
                end

            SAVE_COPY:
                if (sd_cancelled)
                    state <= DONE;
                else case (step)
                    2'd0: begin buf_addr <= idx[8:0]; step <= 2'd1; end
                    2'd1: step <= 2'd2;
                    2'd2: begin
                        ld_valid <= 1'b1;
                        ld_wr <= 1'b1;
                        ld_addr <= SAVE_BASE | {8'd0, lsec[5:0], idx[8:0]};
                        ld_wdata <= buf_dout;
                        step <= 2'd3;
                    end
                    default: if (ld_ack) begin
                        ld_valid <= 1'b0;
                        step <= 2'd0;
                        if (idx == 10'd511) begin
                            lsec <= lsec + 7'd1;
                            count <= 32'd0;
                            gap_ret <= SAVE_LOAD;
                            state <= GAPWAIT;
                        end else
                            idx <= idx + 10'd1;
                    end
                endcase

            DONE: begin
                // if a save arrived meanwhile, IDLE restarts the console for it
                cart_present <= cart_active;
                state <= IDLE;
            end

            FLUSH_NEXT:
                if (ev_save || !save_attached || fsec >= save_sectors)
                    state <= flush_ret;
                else if (!dirty[fsec[5:0]])
                    fsec <= fsec + 7'd1;
                else begin
                    dirty[fsec[5:0]] <= 1'b0;   // writes from now on mark it again
                    idx <= 10'd0;
                    step <= 2'd0;
                    state <= FLUSH_COPY;
                end

            FLUSH_COPY:
                case (step)
                    2'd0: begin
                        ld_valid <= 1'b1;
                        ld_wr <= 1'b0;
                        ld_addr <= SAVE_BASE | {8'd0, fsec[5:0], idx[8:0]};
                        step <= 2'd1;
                    end
                    2'd1: if (ld_ack) begin
                        ld_valid <= 1'b0;
                        buf_we <= 1'b1;
                        buf_addr <= idx[8:0];
                        buf_din <= ld_rdata;
                        step <= 2'd2;
                    end
                    default: begin
                        step <= 2'd0;
                        if (idx != 10'd511)
                            idx <= idx + 10'd1;
                        else if (ev_save)
                            state <= flush_ret;
                        else begin
                            sd_write <= 1'b1;
                            sd_drive <= 3'd1;
                            rsector <= {25'd0, fsec[5:0]};
                            sd_cancelled <= 1'b0;
                            sd_ret <= FLUSH_DONE;
                            count <= 32'd0;
                            state <= SD_REQ;
                        end
                    end
                endcase

            FLUSH_DONE: begin
                fsec <= fsec + 7'd1;
                count <= 32'd0;
                gap_ret <= FLUSH_NEXT;
                state <= sd_cancelled ? flush_ret : GAPWAIT;
                sd_write <= 1'b0;
            end

            // ---- one sector transfer; returns to sd_ret ----
            SD_REQ:
                // held until the card starts on it
                if (rbusy)
                    state <= SD_BUSY;
                else if (cart_cancel) begin
                    sd_cancelled <= 1'b1;
                    count <= 32'd0;
                    state <= SD_DRAIN;
                end else if (count < RETRY)
                    count <= count + 32'd1;
                else begin
                    count <= 32'd0;
                    state <= SD_PAUSE;
                end

            SD_PAUSE:
                if (cart_cancel) begin
                    sd_cancelled <= 1'b1;
                    count <= 32'd0;
                    state <= SD_DRAIN;
                end else if (count < GAP)
                    count <= count + 32'd1;
                else begin
                    count <= 32'd0;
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
                    count <= 32'd0;
                else if (count < DRAIN)
                    count <= count + 32'd1;
                else
                    state <= sd_ret;

            SD_BUSY:
                if (rdone) begin
                    count <= 32'd0;
                    state <= sd_cancelled ? SD_DRAIN : sd_ret;
                end

            default:
                state <= IDLE;
        endcase

        // ---- events; after the state machine so that none is lost ----
        if (save_written) begin
            dirty[save_written_sector] <= 1'b1;
            idle_time <= 32'd0;
        end

        if (cart_event_counts) begin
            ev_cart <= 1'b1;
            ev_cart_size <= size32;
            ev_cart_big <= size32 > ROM_MAX + 32'd512;
            ev_cart_drive <= cart_event_drive;
            if (save_attached) begin
                if (save_used) detach_pending <= 1'b1;
                else if (size32 != 32'd0) save_used <= 1'b1;
            end
        end

        if (image_mounted[1]) begin
            ev_save <= 1'b1;
            save_attached <= size32 != 32'd0;
            save_sectors <= size32[31:15] != 17'd0 ? 7'd64 : {1'b0, size32[14:9]};
            save_used <= size32 != 32'd0 &&
                         (cart_active || (ev_cart && ev_cart_size != 32'd0));
            detach_pending <= 1'b0;
            dirty <= 64'd0;
        end

        if (reset) begin
            state <= IDLE;
            ev_cart <= 1'b0; ev_save <= 1'b0;
            ev_cart_size <= 32'd0; ev_cart_drive <= 2'd0; ev_cart_big <= 1'b0;
            cart_drive <= 2'd0; cart_active <= 1'b0; cart_present <= 1'b0;
            load_error <= 1'b0; rom_mask <= 22'd0;
            ld_valid <= 1'b0; ld_wr <= 1'b0; ld_addr <= 23'd0; ld_wdata <= 8'd0;
            save_attached <= 1'b0; save_used <= 1'b0; detach_pending <= 1'b0;
            save_sectors <= 7'd0; dirty <= 64'd0; flush_req <= 1'b0;
            idle_time <= 32'd0; age <= 32'd0;
            sd_write <= 1'b0; sd_drive <= 3'd0; sd_cancelled <= 1'b0;
            hdr_found <= 1'b0; hdr_region <= 4'd0; hdr_match <= 1'b0;
            rsector <= 32'd0;
        end
    end
endmodule
