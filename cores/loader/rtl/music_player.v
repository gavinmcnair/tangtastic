// The menu's music: plays .qoa files from the SD card by itself.
// SPDX-License-Identifier: GPL-3.0-or-later
//
//   card (sd_card_audio.v) -> ring of 4 MB in the SDRAM -> qoa_decoder.v
//   -> 48 kHz to the HDMI encoder
//
// The system software says once which files there are and where they lie on the
// card (a table written into the SDRAM, SPI target 4); the menu program picks
// tracks (registers).  Neither is involved in reading or playing.
//
// SDRAM (32 bit words)
//   0x000000  the table: 64 words an entry, at most 512 entries
//     words 0..23   name, 96 bytes, ending in a zero
//     word  24      size of the file in bytes
//     word  25      number of extents, 1..19
//     words 26..63  extents: first sector on the card, number of sectors
//     (numbers little endian: the bytes as the software has them)
//   0x100000  the ring: 2^RING_LOG2 sectors of 128 words, the file's first
//             byte in bits 31:24
//
// SPI target 4, after the target byte (the reply to a command byte comes with
// the following byte, as in the earlier sound path):
//   0x20 STATUS  replies: 0xA5, 'Q', flags {playing, held and idle, table in
//                use, memory ready}, count high, count low, generation, state,
//                track number (low byte)
//   0x21 TABLE   word address high, low; then words of 4 bytes
//   0x22 COMMIT  count high, low: the table is in use with that many entries
//   0x23 HOLD    stop, give the card up, forget the table (before the software
//                replaces or removes a track file).  Wait for "held and idle".
//
// Menu program's registers (reg_addr: word number)
//   0 STATUS  r  2:0 state: 0 nothing, 1 reading the entry, 2 buffering,
//                3 playing, 4 paused or sound off, 5 ended, 6 failed
//                3 table in use, 4 table read busy, 5 next track set,
//                6 memory ready, 7 still leaving a track (after PLAY or at an
//                end with a next: the rest is not yet about the new one),
//                11:8 why it failed: 1 not a QOA file, 2 wrong format, 3 broken
//                frame, 4 card, 5 bad entry, 6 file too short
//   1 CONTROL rw 0 sound on, 1 pause, 2 send HDMI (with sound) rather than DVI
//   2 PLAY    w  track number: start it now (one that does not exist: stop)
//             r  the track playing
//   3 NEXT    w  track number to start when this one ends
//             r  31 set, 8:0 number
//   4 TABLE   r  31 in use, 23:16 generation, 15:0 count
//   5 ADDRESS w  table word to read
//   6 DATA    r  that word, when STATUS bit 4 is clear
//   7 BUFFER  r  31:16 times the sound ran dry, 15:0 sectors buffered
module music_player #(
    parameter integer PIXEL_HZ  = 74250000,
    parameter integer RING_LOG2 = 13,           // 8192 sectors: 4 MB, 108 s
    parameter integer PREFILL   = 64,           // sectors before it starts
    parameter integer LOW       = 512,          // below this, read without pause
    parameter integer BURST     = 32,           // then this many sectors ...
    parameter integer SHORT_GAP = 1500,         // clocks between sectors: 20 us
    parameter integer LONG_GAP  = 14850000      // ... between bursts: 200 ms
) (
    input  wire        clk,
    input  wire        reset,

    input  wire        data_in_strobe,
    input  wire        data_in_start,
    input  wire [7:0]  data_in,
    output reg  [7:0]  data_out,

    input  wire        reg_we,
    input  wire [2:0]  reg_addr,
    input  wire [31:0] reg_wdata,
    output reg  [31:0] reg_rdata,

    output reg         a_start,
    output wire [31:0] a_sector,
    input  wire        a_taken,
    input  wire        a_done,
    input  wire        a_error,
    input  wire        a_outen,
    input  wire [8:0]  a_outaddr,
    input  wire [7:0]  a_outbyte,

    output reg         mem_req,
    output reg         mem_we,
    output reg  [20:0] mem_addr,
    output reg  [31:0] mem_wdata,
    input  wire        mem_ack,
    input  wire [31:0] mem_rdata,
    input  wire        mem_rvalid,
    input  wire        mem_ready,

    output reg         clk_audio,
    output reg  [15:0] left,
    output reg  [15:0] right,
    output reg         hdmi_on
);
    localparam [RING_LOG2:0] RING_FULL = {1'b1, {RING_LOG2{1'b0}}};

    // ------------------------------------------------------------ registers --
    reg        table_ok, held;
    reg [9:0]  count;
    reg [7:0]  generation;
    reg        sound_on, paused;
    reg [8:0]  track, next_track;
    reg        next_set;
    reg        change, change_play;     // a new track (or none) is wanted

    // ------------------------------------------------------------- stream ---
    localparam [3:0] ST_IDLE = 4'd0, ST_SIZE = 4'd1, ST_COUNT = 4'd2,
                     ST_FIRST = 4'd3, ST_LENGTH = 4'd4, ST_NEXT = 4'd5,
                     ST_GAP = 4'd6, ST_ASK = 4'd7, ST_READ = 4'd8,
                     ST_DRAIN = 4'd9, ST_ALL = 4'd10;
    reg [3:0]  st;
    reg        ended, failed;
    reg [3:0]  why;
    reg [22:0] sectors_left;            // of the file, not yet committed
    reg [4:0]  extents_left;
    reg [5:0]  pair;                    // next word of the entry
    reg [31:0] extent_sector, extent_left;
    reg [RING_LOG2:0] wr_sect;
    reg [RING_LOG2+7:0] rd_word;        // {sector, word within it}
    wire [RING_LOG2:0] level = wr_sect - rd_word[RING_LOG2+7:7];
    reg [23:0] gap;
    reg [7:0]  burst;
    reg [3:0]  tries;
    reg        bad_read;
    assign a_sector = extent_sector;

    wire active = st != ST_IDLE;
    wire reading_card = st == ST_ASK || st == ST_READ || st == ST_DRAIN;

    // card bytes into words, and a small queue of them for the memory
    reg [23:0] gather;
    reg [52:0] queue [0:3];             // {ring word, data}
    reg [2:0]  q_in, q_out;
    reg        q_lost;
    wire       q_empty = q_in == q_out;
    wire       q_full = q_in == {!q_out[2], q_out[1:0]};
    wire [20:0] ring_at_write =
        21'h100000 | {{(14-RING_LOG2){1'b0}}, wr_sect[RING_LOG2-1:0], a_outaddr[8:2]};
    wire [52:0] q_head = queue[q_out[1:0]];
    wire       word_in = a_outen && a_outaddr[1:0] == 2'd3 && reading_card;
    always @(posedge clk)
        if (word_in) queue[q_in[1:0]] <= {ring_at_write, gather, a_outbyte};

    // --------------------------------------------------------- the memory ---
    localparam [2:0] M_CARD = 3'd0, M_TABLE = 3'd1, M_DECODE = 3'd2,
                     M_ENTRY = 3'd3, M_CPU = 3'd4;
    reg        mem_busy;                // asked, and not yet finished
    reg [2:0]  owner;

    reg        table_pending;           // a word from the software to store
    reg [14:0] table_at;
    reg [31:0] table_word;
    reg        want_entry;
    reg [20:0] entry_at;
    reg        cpu_pending, cpu_busy;
    reg [14:0] cpu_at;
    reg [31:0] cpu_data;

    // ------------------------------------------------------------ decoder ---
    reg        dec_reset;
    reg [31:0] dec_word;
    reg        dec_valid;
    wire       dec_ready, dec_out_valid, dec_done;
    wire [15:0] dec_left, dec_right;
    wire [2:0] dec_error;
    reg        dec_take;
    qoa_decoder decoder (
        .clk(clk), .reset(dec_reset),
        .in_data(dec_word), .in_valid(dec_valid), .in_ready(dec_ready),
        .out_valid(dec_out_valid), .left(dec_left), .right(dec_right),
        .out_take(dec_take), .done(dec_done), .error(dec_error)
    );

    wire want_decode = !dec_reset && !dec_valid && level != 0 && !change;
    wire [20:0] ring_at_read =
        21'h100000 | {{(14-RING_LOG2){1'b0}}, rd_word[RING_LOG2+6:0]};
    // the moment nothing is under way that belongs to the track being left
    wire quiet = !reading_card && q_empty && !want_entry &&
                 !(mem_busy && (owner == M_DECODE || owner == M_ENTRY || owner == M_CARD));

    // -------------------------------------------------------------- sound ---
    reg playing;
    reg [15:0] underruns;
    reg [27:0] acc;
    wire toggle = acc >= PIXEL_HZ - 96000;
    wire sample = toggle && clk_audio;          // the falling edge
    always @(posedge clk) begin
        if (reset) begin
            acc <= 28'd0;
            clk_audio <= 1'b0;
        end else if (toggle) begin
            acc <= acc - (PIXEL_HZ - 96000);
            clk_audio <= !clk_audio;
        end else
            acc <= acc + 28'd96000;
    end
    // towards silence without a click: a 32nd less each frame
    function [15:0] fade(input [15:0] v);
        if ($signed(v) < 16'sd32 && $signed(v) > -16'sd32) fade = 16'd0;
        else fade = $signed(v) - ($signed(v) >>> 5);
    endfunction

    wire file_read = st == ST_ALL;
    wire buffered = file_read || level >= PREFILL[RING_LOG2:0];
    wire running = sound_on && !paused && active && !change && !failed;

    always @(posedge clk) begin
        dec_take <= 1'b0;
        if (reset) begin
            left <= 16'd0; right <= 16'd0;
            playing <= 1'b0; underruns <= 16'd0;
        end else begin
            if (sample) begin
                if (playing && running && dec_out_valid) begin
                    left <= dec_left;
                    right <= dec_right;
                    dec_take <= 1'b1;
                end else begin
                    left <= fade(left);
                    right <= fade(right);
                    if (playing && running && !dec_done && !ended) begin
                        playing <= 1'b0;
                        underruns <= underruns + 16'd1;
                    end
                end
            end
            if (!running || ended)
                playing <= 1'b0;
            else if (!playing && buffered && dec_out_valid && !sample)
                playing <= 1'b1;
        end
    end

    // --------------------------------------------------- the whole control ---
    // the software's commands
    reg [7:0] command;
    reg [2:0] part;
    reg [23:0] spi_gather;
    wire [2:0] state_code =
        failed ? 3'd6 : ended ? 3'd5 : !active ? 3'd0 :
        (st == ST_SIZE || st == ST_COUNT || (st == ST_FIRST || st == ST_LENGTH) && wr_sect == 0) ? 3'd1 :
        (!sound_on || paused) ? 3'd4 : playing ? 3'd3 : 3'd2;
    wire idle_held = held && !active && !reading_card;

    wire [8:0] wanted = reg_wdata[8:0];
    wire exists = table_ok && reg_wdata[31:9] == 23'd0 && {1'b0, wanted} < count;

    task fail(input [3:0] code);
        begin
            failed <= 1'b1;
            why <= code;
        end
    endtask

    always @(posedge clk) begin
        if (reset) begin
            table_ok <= 1'b0; held <= 1'b0; count <= 10'd0; generation <= 8'd0;
            sound_on <= 1'b0; paused <= 1'b0; hdmi_on <= 1'b0;
            track <= 9'd0; next_track <= 9'd0; next_set <= 1'b0;
            change <= 1'b0; change_play <= 1'b0;
            st <= ST_IDLE; ended <= 1'b0; failed <= 1'b0; why <= 4'd0;
            wr_sect <= 0; rd_word <= 0; gap <= 24'd0; burst <= 8'd0;
            tries <= 4'd0; bad_read <= 1'b0; a_start <= 1'b0;
            q_in <= 3'd0; q_out <= 3'd0; q_lost <= 1'b0;
            mem_req <= 1'b0; mem_busy <= 1'b0; owner <= M_CARD;
            mem_we <= 1'b0; mem_addr <= 21'd0; mem_wdata <= 32'd0;
            table_pending <= 1'b0; want_entry <= 1'b0;
            cpu_pending <= 1'b0; cpu_busy <= 1'b0; cpu_data <= 32'd0;
            dec_reset <= 1'b1; dec_valid <= 1'b0;
            command <= 8'hff; part <= 3'd0; data_out <= 8'd0;
            sectors_left <= 23'd0; extents_left <= 5'd0; extent_left <= 32'd0;
            extent_sector <= 32'd0;
        end else begin
            // ---- card bytes ----
            if (a_outen) gather <= {gather[15:0], a_outbyte};
            if (word_in) begin
                if (q_full) q_lost <= 1'b1;     // cannot happen: see the test
                else q_in <= q_in + 3'd1;
            end

            // ---- the memory: one request at a time ----
            if (mem_req && mem_ack) begin
                mem_req <= 1'b0;
                if (mem_we) begin
                    mem_busy <= 1'b0;
                    if (owner == M_CARD) q_out <= q_out + 3'd1;
                end
            end
            if (mem_rvalid) begin
                mem_busy <= 1'b0;
                case (owner)
                    M_DECODE: begin
                        dec_word <= mem_rdata;
                        dec_valid <= 1'b1;
                        rd_word <= rd_word + 1'd1;
                    end
                    M_CPU: begin
                        cpu_data <= mem_rdata;
                        cpu_busy <= 1'b0;
                    end
                    default: ;                  // M_ENTRY: below
                endcase
            end
            if (!mem_busy && mem_ready) begin
                if (!q_empty) begin
                    mem_req <= 1'b1; mem_busy <= 1'b1; owner <= M_CARD; mem_we <= 1'b1;
                    mem_addr <= q_head[52:32]; mem_wdata <= q_head[31:0];
                end else if (table_pending) begin
                    mem_req <= 1'b1; mem_busy <= 1'b1; owner <= M_TABLE; mem_we <= 1'b1;
                    mem_addr <= {6'd0, table_at}; mem_wdata <= table_word;
                    table_pending <= 1'b0;
                end else if (want_decode) begin
                    mem_req <= 1'b1; mem_busy <= 1'b1; owner <= M_DECODE; mem_we <= 1'b0;
                    mem_addr <= ring_at_read;
                end else if (want_entry) begin
                    mem_req <= 1'b1; mem_busy <= 1'b1; owner <= M_ENTRY; mem_we <= 1'b0;
                    mem_addr <= entry_at;
                    want_entry <= 1'b0;
                end else if (cpu_pending) begin
                    mem_req <= 1'b1; mem_busy <= 1'b1; owner <= M_CPU; mem_we <= 1'b0;
                    mem_addr <= {6'd0, cpu_at};
                    cpu_pending <= 1'b0;
                end
            end

            if (dec_valid && dec_ready && !dec_reset) dec_valid <= 1'b0;

            // ---- from the card into the ring ----
            if (gap != 24'd0) gap <= gap - 24'd1;
            case (st)
                // the entry: size, number of extents, then pairs as needed
                ST_SIZE: if (mem_rvalid && owner == M_ENTRY) begin
                    sectors_left <= mem_rdata[31:9] + {22'd0, mem_rdata[8:0] != 9'd0};
                    if (mem_rdata < 32'd16) begin fail(4'd5); st <= ST_ALL; end
                    else begin
                        entry_at <= entry_at + 21'd1;
                        want_entry <= 1'b1;
                        st <= ST_COUNT;
                    end
                end
                ST_COUNT: if (mem_rvalid && owner == M_ENTRY) begin
                    if (mem_rdata == 32'd0 || mem_rdata > 32'd19) begin fail(4'd5); st <= ST_ALL; end
                    else begin
                        extents_left <= mem_rdata[4:0];
                        pair <= 6'd26;
                        st <= ST_NEXT;
                    end
                end
                ST_NEXT: if (!change) begin
                    if (extents_left == 5'd0) begin fail(4'd5); st <= ST_ALL; end
                    else begin
                        entry_at <= {6'd0, track, pair};
                        want_entry <= 1'b1;
                        st <= ST_FIRST;
                    end
                end
                ST_FIRST: if (mem_rvalid && owner == M_ENTRY) begin
                    extent_sector <= mem_rdata;
                    entry_at <= entry_at + 21'd1;
                    want_entry <= 1'b1;
                    st <= ST_LENGTH;
                end
                ST_LENGTH: if (mem_rvalid && owner == M_ENTRY) begin
                    extent_left <= mem_rdata;
                    extents_left <= extents_left - 5'd1;
                    pair <= pair + 6'd2;
                    if (mem_rdata == 32'd0) begin fail(4'd5); st <= ST_ALL; end
                    else st <= ST_GAP;
                end
                ST_GAP: if (gap == 24'd0 && !change && !failed && level != RING_FULL) begin
                    a_start <= 1'b1;
                    st <= ST_ASK;
                end
                ST_ASK: if (a_taken) begin
                    a_start <= 1'b0;
                    st <= ST_READ;
                end
                ST_READ: if (a_done) begin
                    bad_read <= a_error;
                    st <= ST_DRAIN;
                end
                ST_DRAIN: if (q_empty && !(mem_busy && owner == M_CARD)) begin
                    if (bad_read) begin
                        // the same sector again; given up after eight
                        tries <= tries + 4'd1;
                        gap <= SHORT_GAP[23:0];
                        if (tries == 4'd7) begin fail(4'd4); st <= ST_ALL; end
                        else st <= ST_GAP;
                    end else begin
                        tries <= 4'd0;
                        wr_sect <= wr_sect + 1'd1;
                        sectors_left <= sectors_left - 23'd1;
                        extent_sector <= extent_sector + 32'd1;
                        extent_left <= extent_left - 32'd1;
                        // while little is buffered read on; later in bursts, so
                        // that the software's card writes are broken into less
                        if (level < LOW[RING_LOG2:0] || burst != 8'd0) begin
                            gap <= SHORT_GAP[23:0];
                            if (burst != 8'd0) burst <= burst - 8'd1;
                        end else begin
                            gap <= LONG_GAP[23:0];
                            burst <= BURST[7:0] - 8'd1;
                        end
                        if (sectors_left == 23'd1) st <= ST_ALL;
                        else if (extent_left == 32'd1) st <= ST_NEXT;
                        else st <= ST_GAP;
                    end
                end
                default: ;                      // ST_IDLE, ST_ALL
            endcase

            // ---- how a track ends ----
            if (active && !change) begin
                // not in reset: for a clock after a change the decoder still
                // shows the error of the track just left
                if (dec_error != 3'd0 && !failed && !dec_reset) fail({1'b0, dec_error});
                if (file_read && !failed && level == 0 && dec_ready && !dec_valid &&
                    !(mem_busy && owner == M_DECODE) && dec_error == 3'd0 && !dec_reset)
                    fail(4'd6);
                if (dec_done && !ended && !dec_reset) begin
                    ended <= 1'b1;
                    if (next_set) begin
                        track <= next_track;
                        next_set <= 1'b0;
                        change <= 1'b1;
                        change_play <= 1'b1;
                    end
                end
            end

            // ---- leaving a track, starting one ----
            if (change && quiet) begin
                change <= 1'b0;
                a_start <= 1'b0;
                ended <= 1'b0; failed <= 1'b0; why <= 4'd0;
                wr_sect <= 0; rd_word <= 0; tries <= 4'd0; gap <= 24'd0;
                burst <= BURST[7:0];
                dec_reset <= 1'b1; dec_valid <= 1'b0;
                if (change_play) begin
                    entry_at <= {6'd0, track, 6'd24};
                    want_entry <= 1'b1;
                    st <= ST_SIZE;
                end else
                    st <= ST_IDLE;
            end else if (dec_reset && (st == ST_GAP) && !change)
                dec_reset <= 1'b0;

            // ---- the menu program ----
            if (reg_we) case (reg_addr)
                3'd1: {hdmi_on, paused, sound_on} <= reg_wdata[2:0];
                3'd2: begin
                    if (exists) track <= wanted;
                    next_set <= 1'b0;
                    change <= 1'b1;
                    change_play <= exists;
                end
                3'd3: if (exists) begin
                    next_track <= wanted;
                    next_set <= 1'b1;
                end else
                    next_set <= 1'b0;
                3'd5: begin
                    cpu_at <= reg_wdata[14:0];
                    cpu_pending <= 1'b1;
                    cpu_busy <= 1'b1;
                end
                default: ;
            endcase

            // ---- the system software ----
            if (data_in_strobe) begin
                if (data_in_start) begin
                    command <= data_in;
                    part <= 3'd0;
                    data_out <= data_in == 8'h20 ? 8'ha5 : 8'h00;
                    if (data_in == 8'h23) begin
                        held <= 1'b1;
                        table_ok <= 1'b0;
                        next_set <= 1'b0;
                        change <= 1'b1;
                        change_play <= 1'b0;
                    end
                end else case (command)
                    8'h20: begin
                        if (part != 3'd7) part <= part + 3'd1;
                        case (part)
                            3'd0: data_out <= 8'h51;
                            3'd1: data_out <= {4'd0, playing, idle_held, table_ok, mem_ready};
                            3'd2: data_out <= {6'd0, count[9:8]};
                            3'd3: data_out <= count[7:0];
                            3'd4: data_out <= generation;
                            3'd5: data_out <= {5'd0, state_code};
                            3'd6: data_out <= track[7:0];
                            default: data_out <= 8'd0;
                        endcase
                    end
                    8'h21: case (part)
                        3'd0: begin table_at[14:8] <= data_in[6:0]; part <= 3'd1; end
                        // one before: stepped on as each word is complete
                        3'd1: begin table_at <= {table_at[14:8], data_in} - 15'd1; part <= 3'd2; end
                        3'd2: begin spi_gather[7:0]   <= data_in; part <= 3'd3; end
                        3'd3: begin spi_gather[15:8]  <= data_in; part <= 3'd4; end
                        3'd4: begin spi_gather[23:16] <= data_in; part <= 3'd5; end
                        default: begin
                            table_word <= {data_in, spi_gather};
                            table_at <= table_at + 15'd1;
                            table_pending <= 1'b1;
                            part <= 3'd2;
                        end
                    endcase
                    8'h22: if (part == 3'd0) begin
                        count[9:8] <= data_in[1:0];
                        part <= 3'd1;
                    end else if (part == 3'd1) begin
                        count[7:0] <= data_in;
                        table_ok <= {count[9:8], data_in} != 10'd0 &&
                                    {count[9:8], data_in} <= 10'd512;
                        generation <= generation + 8'd1;
                        held <= 1'b0;
                        part <= 3'd2;
                    end
                    default: ;
                endcase
            end
        end
    end

    always @(posedge clk)
        case (reg_addr)
            3'd0:    reg_rdata <= {20'd0, why, change, mem_ready, next_set,
                                   cpu_busy, table_ok, state_code};
            3'd1:    reg_rdata <= {29'd0, hdmi_on, paused, sound_on};
            3'd2:    reg_rdata <= {23'd0, track};
            3'd3:    reg_rdata <= {next_set, 22'd0, next_track};
            3'd4:    reg_rdata <= {table_ok, 7'd0, generation, 6'd0, count};
            3'd6:    reg_rdata <= cpu_data;
            3'd7:    reg_rdata <= {underruns, {(15-RING_LOG2){1'b0}}, level};
            default: reg_rdata <= 32'd0;
        endcase
endmodule
