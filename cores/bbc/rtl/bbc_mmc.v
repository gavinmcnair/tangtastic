// A pretend SD card for the Beeb, backed by files the Companion mounts.
//
// Upstream wires MMFS's memory mapped SPI port (&FE1C) to the SD card socket
// and lets MMFS own the card. Here the card belongs to the Companion's sd_card
// module, so MMFS talks to this instead. It answers the SD commands MMFS 1.61
// uses (SPI mode: CMD0, 1, 8, 10, 16, 17, 24, 55, 41, 58; block addressed, as
// an SDHC card) and moves 512 byte blocks between the mounted file and the
// Beeb through sd_card's core port. MMFS and its ROM are unchanged.
//
// What the "card" holds depends on the size of the file in slot 0:
//
//  * more than 400 KB, or exactly one disc's MMB (212,992 bytes): the file IS
//    the card, block for block. That covers .mmb files (MMFS takes a card
//    without a boot sector signature as a bare BEEB.MMB) and whole FAT card
//    images that contain BEEB.MMB.
//  * otherwise slot 0 and slot 1 are floppy images (.ssd or .dsd) and the card
//    is an MMB made up here: a disc table of four discs, followed by
//        disc 0 = slot 0 side 0   (Beeb drive :0)
//        disc 1 = slot 1 side 0   (drive :1)
//        disc 2 = slot 0 side 1   (drive :2, .dsd only)
//        disc 3 = slot 1 side 1   (drive :3, .dsd only)
//    A .dsd is track interleaved: ten 256 byte sectors of side 0, ten of
//    side 1, and so on; that is five blocks a side a track.
//    A drive with nothing in it answers a read of its catalogue with an empty
//    disc titled "NO DISC" (a refusal brings up a page of fault codes, which
//    reads as a broken machine); everything else there is refused.
//    Writes to the made up disc table are accepted and forgotten.
//
// Safety rules, because sd_card does no checking of its own and the Companion
// maps a block beyond the end of a file to some other part of the card:
//  * no block at or beyond the end of the mounted file is ever requested;
//  * a write is refused unless the whole 512 byte block lies inside the file
//    (the file cannot grow; tools/mkdisk.py pads images to full size);
//  * after a floppy is changed while the machine is using the card, the first
//    write to it is refused unless the machine has read its catalogue again
//    (MMFS keeps the old one in memory and would write it to the new disc);
//  * a request not yet started is dropped if its drive's file changes.
// A change of a card-sized image asks for the machine to be restarted.
//
// SPI: mode 0, MSB first, SCK from the core's SPI_Port in the same clock; data
// out changes after the falling edge.
`default_nettype none
module bbc_mmc #(
    // pause after a mount before the format of the new file is looked at, and
    // after dropping a request that the Companion may already be translating
    parameter [31:0] DETECT_DELAY = 32'd9_600_000,    // 200 ms at 48 MHz
    parameter [31:0] DROP_DELAY = 32'd4_800_000       // 100 ms
) (
    input  wire        clk,
    input  wire        reset,

    // the Beeb's SPI port
    input  wire        spi_ss_n,
    input  wire        spi_sck,
    input  wire        spi_mosi,
    output wire        spi_miso,

    // from sd_card: slots 0 and 1
    input  wire [1:0]  image_mounted,
    input  wire [63:0] image_size,

    input  wire [1:0]  disk_format,     // 0 auto, 1 SSD, 2 DSD
    input  wire        write_protect,

    // sd_card's core port
    output wire [1:0]  sd_rstart,
    output wire [1:0]  sd_wstart,
    output reg  [31:0] sd_rsector,
    // the card port is shared with bbc_rom_files, which uses it while the
    // machine is held
    input  wire        hold,            // start nothing new
    output wire        idle,            // nothing in hand
    input  wire        sd_rbusy,
    input  wire        sd_rdone,
    input  wire        sd_outen,
    input  wire [8:0]  sd_outaddr,
    input  wire [7:0]  sd_outbyte,
    output wire [7:0]  sd_inbyte,

    output reg         media_changed,   // pulse: restart the machine
    output wire        drive0_present,
    output wire        passthrough,
    output wire [1:0]  is_dsd,
    output wire        activity
);
    // ------------------------------------------------------------------
    // the mounted files
    // ------------------------------------------------------------------
    localparam [31:0] SSD_MAX = 32'd204800, DSD_MAX = 32'd409600,
                      MMB_ONE = 32'd212992;

    function card_sized(input [31:0] s);
        card_sized = s > DSD_MAX || s == MMB_ONE;
    endfunction

    reg [31:0] size0, size1;
    wire [31:0] new_size = image_size[63:32] != 32'd0 ? 32'hffffffff
                                                      : image_size[31:0];
    assign passthrough = card_sized(size0);
    wire present0 = !passthrough && size0 != 32'd0;
    wire present1 = !passthrough && size1 != 32'd0 && !card_sized(size1);
    assign drive0_present = size0 != 32'd0;

    // blocks the file touches, and blocks that lie wholly inside it
    wire [23:0] touched0 = {1'b0, size0[31:9]} + {23'd0, |size0[8:0]};
    wire [23:0] touched1 = {1'b0, size1[31:9]} + {23'd0, |size1[8:0]};
    wire [23:0] whole0 = {1'b0, size0[31:9]};
    wire [23:0] whole1 = {1'b0, size1[31:9]};

    reg [1:0] dsd_found;
    assign is_dsd[0] = disk_format == 2'd1 ? 1'b0 :
                       disk_format == 2'd2 ? 1'b1 : dsd_found[0];
    assign is_dsd[1] = disk_format == 2'd1 ? 1'b0 :
                       disk_format == 2'd2 ? 1'b1 : dsd_found[1];

    // ------------------------------------------------------------------
    // SPI bytes
    // ------------------------------------------------------------------
    reg        sck_d;
    reg [2:0]  bitn;
    reg [6:0]  rx_shift;
    reg [7:0]  tx_shift;
    reg [7:0]  tx_next;
    reg        rx_valid;
    reg [7:0]  rx_byte;

    assign spi_miso = tx_shift[7];
    wire rise = spi_sck && !sck_d;
    wire fall = !spi_sck && sck_d;

    always @(posedge clk) begin
        sck_d <= spi_sck;
        rx_valid <= 1'b0;
        if (reset || spi_ss_n) begin
            bitn <= 3'd0;
            tx_shift <= 8'hff;
        end else begin
            if (rise) begin
                rx_shift <= {rx_shift[5:0], spi_mosi};
                bitn <= bitn + 3'd1;
                if (bitn == 3'd7) begin
                    rx_byte <= {rx_shift, spi_mosi};
                    rx_valid <= 1'b1;
                end
            end
            if (fall)
                tx_shift <= bitn == 3'd0 ? tx_next : {tx_shift[6:0], 1'b1};
        end
    end

    // ------------------------------------------------------------------
    // the block buffer: one side for the card, one for the Beeb
    // ------------------------------------------------------------------
    reg  [9:0] idx;             // byte of the block, Beeb side
    reg        buf_we;
    reg  [8:0] buf_waddr;
    reg  [7:0] buf_wdata;
    wire [7:0] buf_q;
    wire       card_fills;      // the card is reading a block for the Beeb

    sector_dpram buffer (
        // card side
        .clka(clk), .reseta(1'b0), .cea(1'b1), .ocea(1'b1),
        .ada(sd_outaddr), .wrea(sd_outen && card_fills), .dina(sd_outbyte),
        .douta(sd_inbyte),
        // Beeb side
        .clkb(clk), .resetb(1'b0), .ceb(1'b1), .oceb(1'b1),
        .adb(buf_we ? buf_waddr : idx[8:0]), .wreb(buf_we), .dinb(buf_wdata),
        .doutb(buf_q)
    );

    // ------------------------------------------------------------------
    // the card's side: one transfer at a time through sd_card
    // ------------------------------------------------------------------
    localparam C_IDLE = 2'd0, C_REQUEST = 2'd1, C_TRANSFER = 2'd2, C_COOL = 2'd3;
    reg [1:0]  cstate;
    reg        c_write, c_slot, c_detect;
    reg [31:0] cool;

    // a transfer the Beeb wants
    reg        job_pending, job_write, job_slot;
    reg [23:0] job_block;
    reg        job_done, job_failed;      // pulses

    // looking at a newly mounted floppy
    reg [1:0]  need_detect;
    reg        det_second;      // reading block 5 (side 1's catalogue)
    reg        det_stale;
    reg [31:0] det_wait;
    reg [9:0]  det_sectors0;    // sector count in side 0's catalogue
    reg [7:0]  det_b261, det_b262, det_b263;

    assign card_fills = cstate == C_TRANSFER && !c_write && !c_detect;
    assign idle = cstate == C_IDLE;
    assign sd_rstart = cstate == C_REQUEST && !c_write ?
                       (c_slot ? 2'b10 : 2'b01) : 2'b00;
    assign sd_wstart = cstate == C_REQUEST && c_write ?
                       (c_slot ? 2'b10 : 2'b01) : 2'b00;

    wire det_slot_next = !need_detect[0];     // slot 0 first
    wire det_can_start = need_detect != 2'b00 && det_wait == 32'd0;
    wire changed_now = image_mounted[c_slot];

    wire        d_present = c_slot ? present1 : present0;
    wire [31:0] d_size = c_slot ? size1 : size0;
    wire [9:0]  det_sectors1 = {det_b262[1:0], det_b263};

    always @(posedge clk) begin
        job_done <= 1'b0;
        job_failed <= 1'b0;
        media_changed <= 1'b0;

        if (det_wait != 32'd0) det_wait <= det_wait - 32'd1;

        if (sd_outen && c_detect && cstate == C_TRANSFER) begin
            if (sd_outaddr == 9'd261) det_b261 <= sd_outbyte;
            if (sd_outaddr == 9'd262) det_b262 <= sd_outbyte;
            if (sd_outaddr == 9'd263) det_b263 <= sd_outbyte;
        end

        if (reset) begin
            cstate <= C_IDLE;
            c_write <= 1'b0;
            c_slot <= 1'b0;
            c_detect <= 1'b0;
            cool <= 32'd0;
            sd_rsector <= 32'd0;
            size0 <= 32'd0;
            size1 <= 32'd0;
            dsd_found <= 2'b00;
            need_detect <= 2'b00;
            det_second <= 1'b0;
            det_stale <= 1'b0;
            det_wait <= 32'd0;
        end else begin
            case (cstate)
                C_IDLE:
                    if (hold) begin
                        // someone else has the card port
                    end else if (det_can_start) begin
                        c_slot <= det_slot_next;
                        c_detect <= 1'b1;
                        c_write <= 1'b0;
                        det_stale <= 1'b0;
                        det_second <= 1'b0;
                        // a file too big for one side needs no looking at
                        if (det_slot_next ? (!present1 || size1 > SSD_MAX)
                                          : (!present0 || size0 > SSD_MAX)) begin
                            dsd_found[det_slot_next] <=
                                det_slot_next ? present1 : present0;
                            need_detect[det_slot_next] <= 1'b0;
                        end else begin
                            sd_rsector <= 32'd0;
                            cstate <= C_REQUEST;
                        end
                    end else if (job_pending && !job_done && !job_failed &&
                                 need_detect == 2'b00 &&
                                 !image_mounted[job_slot]) begin
                        c_slot <= job_slot;
                        c_detect <= 1'b0;
                        c_write <= job_write;
                        sd_rsector <= {8'd0, job_block};
                        cstate <= C_REQUEST;
                    end

                C_REQUEST:
                    if (sd_rbusy) cstate <= C_TRANSFER;
                    else if (changed_now) begin
                        // not started: drop it
                        cstate <= C_COOL;
                        cool <= DROP_DELAY;
                        if (!c_detect) job_failed <= 1'b1;
                    end

                C_TRANSFER:
                    if (sd_rdone) begin
                        cstate <= C_IDLE;
                        if (!c_detect)
                            job_done <= 1'b1;
                        else if (!det_stale && !changed_now) begin
                            if (!det_second) begin
                                det_sectors0 <= det_sectors1;
                                if ((det_sectors1 == 10'd400 ||
                                     det_sectors1 == 10'd800) &&
                                    d_size >= 32'd3072) begin
                                    det_second <= 1'b1;
                                    sd_rsector <= 32'd5;
                                    cstate <= C_REQUEST;
                                end else begin
                                    dsd_found[c_slot] <= 1'b0;
                                    need_detect[c_slot] <= 1'b0;
                                end
                            end else begin
                                // two sides: block 5 is a catalogue like block 0
                                dsd_found[c_slot] <=
                                    det_sectors1 == det_sectors0 &&
                                    det_b261[2:0] == 3'd0 && det_b261 <= 8'd248;
                                need_detect[c_slot] <= 1'b0;
                            end
                        end
                    end

                C_COOL:
                    if (cool != 32'd0) cool <= cool - 32'd1;
                    else cstate <= C_IDLE;
            endcase

            // a file was put in or taken out (size 0)
            if (image_mounted[0]) begin
                size0 <= new_size;
                dsd_found[0] <= 1'b0;
                need_detect[0] <= new_size != 32'd0;
                det_wait <= DETECT_DELAY;
                if (passthrough || card_sized(new_size))
                    media_changed <= 1'b1;
            end
            if (image_mounted[1]) begin
                size1 <= new_size;
                dsd_found[1] <= 1'b0;
                need_detect[1] <= new_size != 32'd0;
                det_wait <= DETECT_DELAY;
            end
            if (c_detect && cstate != C_IDLE && changed_now) det_stale <= 1'b1;
        end
    end

    // ------------------------------------------------------------------
    // the SD card protocol
    // ------------------------------------------------------------------
    localparam S_IDLE = 4'd0, S_ARG = 4'd1, S_REPLY = 4'd2, S_CHECK = 4'd3,
               S_MAP = 4'd4, S_RD_WAIT = 4'd5, S_RD_DATA = 4'd6,
               S_RD_CRC = 4'd7, S_WR_TOKEN = 4'd8, S_WR_DATA = 4'd9,
               S_WR_CRC = 4'd10, S_WR_RESP = 4'd11, S_WR_BUSY = 4'd12;

    reg [3:0]  state;
    reg [5:0]  cmd;
    reg [31:0] arg;
    reg [2:0]  argn;

    reg [7:0]  r1;
    reg [4:0]  reply_len, reply_pos;

    // the answer: R1, then for some commands more bytes
    reg [7:0] reply_byte;
    always @* begin
        reply_byte = 8'h00;
        if (reply_pos == 5'd0)
            reply_byte = r1;
        else case (cmd)
            6'd8:                       // the voltage and check pattern echoed
                if (reply_pos == 5'd3) reply_byte = 8'h01;
                else if (reply_pos == 5'd4) reply_byte = 8'haa;
            6'd58:                      // OCR: powered up, block addressed
                case (reply_pos)
                    5'd1: reply_byte = 8'hc0;
                    5'd2: reply_byte = 8'hff;
                    5'd3: reply_byte = 8'h80;
                    default: ;
                endcase
            6'd10:          // a gap, a token, 16 bytes of CID, then its CRC,
                case (reply_pos)        // which never changes: MMFS keeps the
                    5'd1:  reply_byte = 8'hff;      // card it knows
                    5'd2:  reply_byte = 8'hfe;
                    5'd4:  reply_byte = "T";
                    5'd5:  reply_byte = "N";
                    5'd6:  reply_byte = "B";
                    5'd7:  reply_byte = "B";
                    5'd8:  reply_byte = "C";
                    5'd9:  reply_byte = "M";
                    5'd10: reply_byte = "C";
                    5'd11: reply_byte = 8'h10;
                    5'd19: reply_byte = 8'h5a;
                    5'd20: reply_byte = 8'hc3;
                    default: ;
                endcase
            default: ;
        endcase
    end

    // where the block asked for is
    localparam K_FILE = 2'd0, K_HEADER = 2'd1, K_ZERO = 2'd2, K_EMPTY = 2'd3;
    reg [1:0]  kind;
    reg        ready;           // the block to be read is here
    reg        failed;          // it never will be
    reg [1:0]  mstep;
    reg [10:0] disc_off;        // block within the discs
    reg [8:0]  off;             // block within one disc side
    reg [8:0]  rem;             // off mod 5, by subtraction
    reg [3:0]  remstep;
    reg        slot, side;

    reg [1:0]  used;            // the Beeb has used this drive's catalogue
    reg [1:0]  swapped;         // changed since: no write before a re-read
    reg        crc_second;

    // bytes of the file beyond its end read as zero
    wire [31:0] byte_pos = {job_block[22:0], idx[8:0]};
    wire        past_end = byte_pos >= (job_slot ? size1 : size0);

    // the made up disc table (block 0..15 of the card)
    reg [7:0] header_byte;
    wire [12:0] hpos = {arg[3:0], idx[8:0]};
    wire [8:0]  entry = hpos[12:4] - 9'd1;
    always @* begin
        header_byte = 8'h00;
        if (hpos < 13'd16) begin
            // drives 0..3 hold discs 0..3
            if (hpos[3:2] == 2'b00) header_byte = {6'd0, hpos[1:0]};
        end else if (entry < 9'd4) begin
            case (hpos[3:0])
                4'd0: header_byte = "D";
                4'd1: header_byte = "R";
                4'd2: header_byte = "I";
                4'd3: header_byte = "V";
                4'd4: header_byte = "E";
                4'd5: header_byte = " ";
                4'd6: header_byte = {6'b001100, entry[1:0]};
                4'd15: header_byte = write_protect ? 8'h00 : 8'h0f;
                default: header_byte = 8'h00;
            endcase
        end else if (hpos[3:0] == 4'd15)
            header_byte = 8'hff;                       // no such disc
    end

    // the catalogue of an empty drive: a title, no files, 800 sectors
    reg [7:0] empty_byte;
    always @* case (idx[8:0])
        9'd0: empty_byte = "N";
        9'd1: empty_byte = "O";
        9'd2: empty_byte = " ";
        9'd3: empty_byte = "D";
        9'd4: empty_byte = "I";
        9'd5: empty_byte = "S";
        9'd6: empty_byte = "C";
        9'd262: empty_byte = 8'h03;
        9'd263: empty_byte = 8'h20;
        default: empty_byte = 8'h00;
    endcase

    wire [7:0] data_byte = kind == K_HEADER ? header_byte :
                           kind == K_EMPTY ? empty_byte :
                           kind == K_ZERO || past_end ? 8'h00 : buf_q;

    wire [10:0] less_1200 = disc_off - 11'd1200;
    wire [10:0] less_800 = disc_off - 11'd800;
    wire [10:0] less_400 = disc_off - 11'd400;

    wire card_free = cstate == C_IDLE && !job_pending && need_detect == 2'b00;
    assign activity = state != S_IDLE || job_pending;

    task set_reply(input [4:0] length);
        begin
            reply_len <= length;
            reply_pos <= 5'd0;
            state <= S_REPLY;
        end
    endtask

    task answer_r1(input [7:0] value);
        begin
            r1 <= value;
            set_reply(5'd1);
        end
    endtask

    always @(posedge clk) begin
        buf_we <= 1'b0;

        if (job_done || job_failed) job_pending <= 1'b0;
        if (job_done) ready <= 1'b1;
        if (job_failed) failed <= 1'b1;
        // one still waiting its turn must not be applied to a new file
        if (job_pending && image_mounted[job_slot] &&
            (cstate == C_IDLE || cstate == C_COOL || c_detect)) begin
            job_pending <= 1'b0;
            failed <= 1'b1;
        end

        if (reset) begin
            state <= S_IDLE;
            tx_next <= 8'hff;
            job_pending <= 1'b0;
            job_write <= 1'b0;
            job_slot <= 1'b0;
            job_block <= 24'd0;
            ready <= 1'b0;
            failed <= 1'b0;
            used <= 2'b00;
            swapped <= 2'b00;
            idx <= 10'd0;
            kind <= K_ZERO;
        end else begin
            if (image_mounted[0] && used[0]) swapped[0] <= 1'b1;
            if (image_mounted[1] && used[1]) swapped[1] <= 1'b1;

            // ---- working out where a block is (no byte needed) ----
            if (state == S_MAP) case (mstep)
                2'd0: begin
                    if (passthrough) begin
                        slot <= 1'b0;
                        kind <= K_FILE;
                        if (arg[31:24] != 8'd0 || arg[23:0] >= touched0 ||
                            (cmd == 6'd24 &&
                             (write_protect || arg[23:0] >= whole0)))
                            answer_r1(8'h40);
                        else begin
                            job_block <= arg[23:0];
                            mstep <= 2'd3;
                        end
                    end else if (arg < 32'd16) begin
                        kind <= K_HEADER;
                        if (cmd == 6'd24 && write_protect) answer_r1(8'h40);
                        else mstep <= 2'd3;
                    end else if (arg >= 32'd1616) begin
                        answer_r1(8'h40);
                    end else begin
                        kind <= K_FILE;
                        disc_off <= arg[10:0] - 11'd16;
                        mstep <= 2'd1;
                    end
                end
                2'd1: begin
                    // which disc: 400 blocks each
                    if (disc_off >= 11'd1200) begin
                        {side, slot} <= 2'b11; off <= less_1200[8:0];
                        rem <= less_1200[8:0];
                    end else if (disc_off >= 11'd800) begin
                        {side, slot} <= 2'b10; off <= less_800[8:0];
                        rem <= less_800[8:0];
                    end else if (disc_off >= 11'd400) begin
                        {side, slot} <= 2'b01; off <= less_400[8:0];
                        rem <= less_400[8:0];
                    end else begin
                        {side, slot} <= 2'b00; off <= disc_off[8:0];
                        rem <= disc_off[8:0];
                    end
                    remstep <= 4'd6;
                    mstep <= 2'd2;
                end
                2'd2: begin
                    // rem = off mod 5: take away 320, 160, ... 10, 5
                    if ({1'b0, rem} >= (10'd5 << remstep))
                        rem <= rem - (9'd5 << remstep);
                    if (remstep != 4'd0) remstep <= remstep - 4'd1;
                    else mstep <= 2'd3;
                end
                2'd3: begin
                    mstep <= 2'd0;
                    idx <= 10'd0;
                    ready <= 1'b0;
                    failed <= 1'b0;
                    if (passthrough) begin
                        job_slot <= 1'b0;
                        job_write <= cmd == 6'd24;
                        if (cmd == 6'd17) job_pending <= 1'b1;
                        answer_r1(8'h00);
                    end else if (kind == K_HEADER) begin
                        ready <= 1'b1;
                        answer_r1(8'h00);
                    end else if (!(slot ? present1 : present0) ||
                                 (side && !is_dsd[slot])) begin
                        if (cmd == 6'd17 && off == 9'd0) begin
                            // used like a disc: one put in afterwards is not
                            // written before its catalogue has been read
                            kind <= K_EMPTY;
                            ready <= 1'b1;
                            used[slot] <= 1'b1;
                            swapped[slot] <= 1'b0;
                            answer_r1(8'h00);
                        end else
                            answer_r1(8'h40);
                    end else begin : floppy
                        reg [23:0] fblk;
                        fblk = !is_dsd[slot] ? {15'd0, off} :
                               {14'd0, {off, 1'b0} - {1'b0, rem}} +
                               (side ? 24'd5 : 24'd0);
                        job_slot <= slot;
                        job_block <= fblk;
                        job_write <= cmd == 6'd24;
                        if (cmd == 6'd17) begin
                            if (off == 9'd0) swapped[slot] <= 1'b0;
                            used[slot] <= 1'b1;
                            if (fblk >= (slot ? touched1 : touched0)) begin
                                kind <= K_ZERO;
                                ready <= 1'b1;
                            end else begin
                                kind <= K_FILE;
                                job_pending <= 1'b1;
                            end
                            answer_r1(8'h00);
                        end else begin
                            kind <= K_FILE;
                            if (write_protect ||
                                fblk >= (slot ? whole1 : whole0))
                                answer_r1(8'h40);
                            else if (swapped[slot]) begin
                                swapped[slot] <= 1'b0;
                                answer_r1(8'h40);
                            end else begin
                                used[slot] <= 1'b1;
                                answer_r1(8'h00);
                            end
                        end
                    end
                end
            endcase

            // ---- the Beeb moved on to another byte ----
            if (rx_valid) case (state)
                S_IDLE: begin
                    tx_next <= 8'hff;
                    if (rx_byte[7:6] == 2'b01) begin
                        cmd <= rx_byte[5:0];
                        argn <= 3'd0;
                        state <= S_ARG;
                    end
                end
                S_ARG: begin
                    tx_next <= 8'hff;
                    argn <= argn + 3'd1;
                    if (argn < 3'd4)
                        arg <= {arg[23:0], rx_byte};
                    else begin
                        // the CRC byte: not checked. One 0xff goes out next.
                        case (cmd)
                            6'd0: begin
                                used <= 2'b00;
                                swapped <= 2'b00;
                                answer_r1(8'h01);
                            end
                            6'd8: begin r1 <= 8'h01; set_reply(5'd5); end
                            6'd55: answer_r1(8'h01);
                            6'd1, 6'd41:
                                // still starting up until a new floppy has
                                // been looked at
                                answer_r1(card_free ? 8'h00 : 8'h01);
                            6'd58: begin r1 <= 8'h00; set_reply(5'd5); end
                            6'd16: answer_r1(8'h00);
                            6'd10: begin r1 <= 8'h00; set_reply(5'd21); end
                            6'd17, 6'd24: state <= S_CHECK;
                            default: answer_r1(8'h04);      // illegal command
                        endcase
                    end
                end
                S_REPLY: begin
                    tx_next <= reply_byte;
                    reply_pos <= reply_pos + 5'd1;
                    if (reply_pos == reply_len - 5'd1) begin
                        if (cmd == 6'd17 && r1 == 8'h00)
                            state <= S_RD_WAIT;
                        else if (cmd == 6'd24 && r1 == 8'h00)
                            state <= S_WR_TOKEN;
                        else
                            state <= S_IDLE;
                    end
                end
                S_CHECK: begin
                    // wait until the card has nothing else in hand. A new
                    // command byte means the Beeb gave up.
                    tx_next <= 8'hff;
                    if (rx_byte[7:6] == 2'b01) begin
                        cmd <= rx_byte[5:0];
                        argn <= 3'd0;
                        state <= S_ARG;
                    end else if (card_free) begin
                        mstep <= 2'd0;
                        state <= S_MAP;
                    end
                end
                S_MAP: tx_next <= 8'hff;
                S_RD_WAIT: begin
                    tx_next <= 8'hff;
                    if (ready) begin
                        tx_next <= 8'hfe;
                        idx <= 10'd0;
                        state <= S_RD_DATA;
                    end
                end
                S_RD_DATA: begin
                    tx_next <= data_byte;
                    idx <= idx + 10'd1;
                    if (idx == 10'd511) begin
                        crc_second <= 1'b0;
                        state <= S_RD_CRC;
                    end
                end
                S_RD_CRC: begin
                    tx_next <= 8'hff;
                    crc_second <= 1'b1;
                    if (crc_second) state <= S_IDLE;
                end
                S_WR_TOKEN: begin
                    tx_next <= 8'hff;
                    idx <= 10'd0;
                    if (rx_byte == 8'hfe) state <= S_WR_DATA;
                end
                S_WR_DATA: begin
                    tx_next <= 8'hff;
                    buf_we <= kind == K_FILE;
                    buf_waddr <= idx[8:0];
                    buf_wdata <= rx_byte;
                    idx <= idx + 10'd1;
                    if (idx == 10'd511) begin
                        crc_second <= 1'b0;
                        state <= S_WR_CRC;
                    end
                end
                S_WR_CRC: begin
                    tx_next <= 8'hff;
                    crc_second <= 1'b1;
                    if (crc_second) begin
                        failed <= 1'b0;
                        if (kind == K_FILE && !passthrough &&
                            swapped[job_slot]) begin
                            // the disc was changed while the data came
                            tx_next <= 8'h0d;           // write error
                            swapped[job_slot] <= 1'b0;
                            state <= S_IDLE;
                        end else begin
                            tx_next <= 8'h05;           // data accepted
                            ready <= kind != K_FILE;
                            job_pending <= kind == K_FILE;
                            state <= S_WR_RESP;
                        end
                    end
                end
                S_WR_RESP: begin
                    tx_next <= 8'h00;                   // busy
                    state <= S_WR_BUSY;
                end
                S_WR_BUSY: begin
                    tx_next <= 8'h00;
                    if (ready) begin
                        tx_next <= 8'hff;
                        state <= S_IDLE;
                    end
                end
                default: state <= S_IDLE;
            endcase

            // the port was reset (BREAK): whatever was being said is over. A
            // write whose data has all arrived still happens.
            if (spi_ss_n) begin
                state <= S_IDLE;
                tx_next <= 8'hff;
                mstep <= 2'd0;
            end
        end
    end
endmodule
`default_nettype wire
