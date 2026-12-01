// ROM files chosen in the menu, put over the ROMs from flash.
//
// The Companion mounts a file in a card slot (2 to 7) as it does a disc. Each
// slot stands for one ROM position of the machine. A load of the ROMs is then
//
//   1. the whole flash image, as ever (bbc_rom_loader);
//   2. for every slot that holds a file, that file over its 16 KB.
//
// A slot without a file therefore keeps what the flash put there, and with no
// file anywhere this module adds nothing: a few clocks and no SDRAM, card or
// refresh activity of its own.
//
//   card slot  2      3      4      5      6               7
//   ROM        D      C      B      A      F (BASIC)       operating system
//   SDRAM      34000  30000  2C000  28000  3C000           10000
//
// A file is 1 byte to 16 KB. A file of 8 KB or less appears twice, as an 8 KB
// chip does in a Beeb's socket; the rest of a shorter file reads FF. A bigger
// file is not a ROM and counts as no file. No sector at or beyond the end of
// the file is ever asked for (the Companion would map it somewhere else).
//
// Putting a file in or taking one out asks for the ROMs to be loaded again
// ("reload", which holds the machine until the load is over). The files are
// read once no ROM slot has changed for QUIET_CLOCKS: the Companion empties a
// slot before it fills it, and tells the card where the file lies afterwards.
//
// The load waits as long as the card takes: it never times out on a sector. A
// change while files are being read abandons the pass and asks for another.
//
// The SDRAM is only refreshed by this core when it is used or when told to, so
// "refresh" is on while this module waits and off, with a clear run, before it
// writes.
`default_nettype none
module bbc_rom_files #(
    parameter [23:0] QUIET_CLOCKS = 24'd4_800_000,    // 100 ms at 48 MHz
    parameter [23:0] COOL_CLOCKS = 24'd4_800_000,     // after dropping a request
    parameter [18:0] BASE_D = 19'h34000, BASE_C = 19'h30000,
    parameter [18:0] BASE_B = 19'h2c000, BASE_A = 19'h28000,
    parameter [18:0] BASE_F = 19'h3c000, BASE_OS = 19'h10000
) (
    input  wire        clk,
    input  wire        reset,

    // sd_card: card slots 2 (bit 0) to 7 (bit 5)
    input  wire [5:0]  image_mounted,
    input  wire [63:0] image_size,

    // bbc_control: it sees this module and the flash loader as one loader
    input  wire        start,         // pulse, also given to the flash loader
    output wire        busy,          // or'ed with the flash loader's
    output wire        done,
    output reg         reload,        // pulse: load the ROMs again

    // the flash loader
    input  wire        flash_busy,
    input  wire        flash_done,
    input  wire        flash_ok,
    input  wire [18:0] flash_addr,
    input  wire [7:0]  flash_data,
    input  wire        flash_stb,
    input  wire        flash_we_n,

    // to the SDRAM, as the core's memory port
    output wire [18:0] mem_addr,
    output wire [7:0]  mem_data,
    output wire        mem_stb,
    output wire        mem_we_n,
    output reg         refresh,

    // sd_card's core port, shared with bbc_mmc
    output wire        card_want,     // keep the other user from starting
    input  wire        card_idle,     // it has nothing in hand
    output wire [5:0]  sd_rstart,
    output wire [31:0] sd_rsector,
    input  wire        sd_rbusy,
    input  wire        sd_rdone,
    input  wire        sd_outen,
    input  wire [8:0]  sd_outaddr,
    input  wire [7:0]  sd_outbyte
);
    localparam SLOTS = 3'd6;
    localparam [3:0] IDLE = 4'd0, FLASH = 4'd1, QUIET = 4'd2, SLOT = 4'd3,
                     GRANT = 4'd4, REQUEST = 4'd5, TRANSFER = 4'd6,
                     SETTLE = 4'd7, STORE = 4'd8, COOL = 4'd9, FINISH = 4'd10;

    reg [3:0]  state;

    // ---- the files in the slots -------------------------------------------
    reg [14:0] size [0:5];            // bytes; 0 = no file
    wire usable = image_size != 64'd0 && image_size <= 64'd16384;
    wire [14:0] new_size = usable ? image_size[14:0] : 15'd0;

    // does this mount pulse change anything? (An empty slot being emptied, or
    // given a file that is too big, does not.)
    wire [5:0] has_file = {size[5] != 15'd0, size[4] != 15'd0,
                           size[3] != 15'd0, size[2] != 15'd0,
                           size[1] != 15'd0, size[0] != 15'd0};
    wire change = (image_mounted & (has_file | {6{new_size != 15'd0}})) != 6'd0;
    integer i;

    reg [23:0] quiet;                 // since the last change
    reg        dirty;                 // a change no load has taken in yet
    reg        asked;                 // reload given, no start seen yet

    // ---- one pass -----------------------------------------------------------
    reg [2:0]  slot;
    reg [14:0] length;                // of the file in hand
    reg [5:0]  sector;
    reg        from_card;             // this sector was read from the file
    reg [8:0]  offset;                // byte of the sector
    reg        mirror;                // storing the second copy
    reg [3:0]  step;
    reg [23:0] count;

    wire       small_ = length <= 15'd8192;
    wire [5:0] sectors = small_ ? 6'd16 : 6'd32;
    wire [14:0] sector_start = {sector, 9'd0};
    wire [14:0] file_pos = {sector, offset};

    reg [18:0] base;
    always @* case (slot)
        3'd0: base = BASE_D;
        3'd1: base = BASE_C;
        3'd2: base = BASE_B;
        3'd3: base = BASE_A;
        3'd4: base = BASE_F;
        default: base = BASE_OS;
    endcase

    wire       filing = state != IDLE && state != FLASH;
    assign busy = state != IDLE;
    assign done = flash_done && state == IDLE;

    assign card_want = state == GRANT || state == REQUEST ||
                       state == TRANSFER || state == SETTLE ||
                       state == STORE || state == COOL;
    assign sd_rstart = state == REQUEST ? 6'd1 << slot : 6'd0;
    assign sd_rsector = {26'd0, sector};

    // ---- the sector buffer ---------------------------------------------------
    wire [7:0] buffer_q;
    sector_dpram buffer (
        // card side
        .clka(clk), .reseta(1'b0), .cea(1'b1), .ocea(1'b1),
        .ada(sd_outaddr), .wrea(sd_outen && state == TRANSFER),
        .dina(sd_outbyte), .douta(),
        // our side
        .clkb(clk), .resetb(1'b0), .ceb(1'b1), .oceb(1'b1),
        .adb(offset), .wreb(1'b0), .dinb(8'h00), .doutb(buffer_q)
    );

    // ---- writing, with the timing bbc_rom_loader uses -------------------------
    reg [18:0] w_addr;
    reg [7:0]  w_data;
    reg        w_stb, w_we_n;
    assign mem_addr = filing ? w_addr : flash_addr;
    assign mem_data = filing ? w_data : flash_data;
    assign mem_stb  = filing ? w_stb  : flash_stb;
    assign mem_we_n = filing ? w_we_n : flash_we_n;

    always @(posedge clk) begin
        reload <= 1'b0;
        w_stb <= 1'b0;
        if (reset) begin
            state <= IDLE;
            quiet <= 24'd0;
            dirty <= 1'b0;
            asked <= 1'b0;
            refresh <= 1'b0;
            w_we_n <= 1'b1;
            w_addr <= 19'd0;
            w_data <= 8'd0;
            slot <= 3'd0;
            length <= 15'd0;
            sector <= 6'd0;
            from_card <= 1'b0;
            offset <= 9'd0;
            mirror <= 1'b0;
            step <= 4'd0;
            count <= 24'd0;
            for (i = 0; i < 6; i = i + 1) size[i] <= 15'd0;
        end else begin
            if (quiet != 24'd0) quiet <= quiet - 24'd1;

            case (state)
                IDLE: begin
                    refresh <= 1'b0;
                    if (start) begin
                        state <= FLASH;
                        asked <= 1'b0;
                    end else if (dirty && !asked) begin
                        reload <= 1'b1;
                        asked <= 1'b1;
                    end
                end
                // flash_done fell on the clock after "start"
                FLASH: if (flash_done && !flash_busy) begin
                    if (flash_ok) state <= QUIET;
                    else begin
                        // no ROMs in flash: nothing to put files over
                        dirty <= 1'b0;
                        state <= FINISH;
                    end
                end
                QUIET: if (quiet != 24'd0)
                    refresh <= 1'b1;
                else begin
                    // from here a change means another pass
                    dirty <= 1'b0;
                    slot <= 3'd0;
                    state <= SLOT;
                end
                SLOT: if (dirty || slot == SLOTS)
                    state <= FINISH;
                else if (size[slot] == 15'd0)
                    slot <= slot + 3'd1;
                else begin
                    length <= size[slot];
                    sector <= 6'd0;
                    state <= GRANT;
                end
                // the next sector: from the card, or all FF beyond the file
                GRANT: if (dirty)
                    state <= FINISH;
                else if (sector_start >= length) begin
                    from_card <= 1'b0;
                    count <= 24'd31;
                    state <= SETTLE;
                end else begin
                    // (the other user of the card may keep us waiting)
                    refresh <= 1'b1;
                    if (card_idle) state <= REQUEST;
                end
                REQUEST: if (sd_rbusy)
                    state <= TRANSFER;
                else if (dirty) begin
                    // not started: drop it, and give the Companion time to
                    // finish with it before anyone else asks for a sector
                    count <= COOL_CLOCKS;
                    state <= COOL;
                end
                TRANSFER: if (sd_rdone) begin
                    from_card <= 1'b1;
                    count <= 24'd31;
                    state <= dirty ? FINISH : SETTLE;
                end
                // refresh off, and a clear run up to the first write
                SETTLE: begin
                    refresh <= 1'b0;
                    offset <= 9'd0;
                    mirror <= 1'b0;
                    step <= 4'd0;
                    if (count != 24'd0) count <= count - 24'd1;
                    else state <= STORE;
                end
                STORE: begin
                    step <= step + 4'd1;
                    if (step == 4'd1) begin
                        // buffer_q holds the byte at "offset" by now
                        w_addr <= base + {5'd0, mirror ? 1'b1 : file_pos[13],
                                          file_pos[12:0]};
                        w_data <= from_card && file_pos < length ? buffer_q
                                                                 : 8'hff;
                        w_we_n <= 1'b0;
                    end
                    if (step == 4'd3) w_stb <= 1'b1;
                    if (step == 4'd11) w_we_n <= 1'b1;
                    if (step == 4'd13) begin
                        step <= 4'd0;
                        if (small_ && !mirror)
                            mirror <= 1'b1;
                        else begin
                            mirror <= 1'b0;
                            offset <= offset + 9'd1;
                            if (offset == 9'd511) begin
                                sector <= sector + 6'd1;
                                if (sector + 6'd1 == sectors) begin
                                    slot <= slot + 3'd1;
                                    state <= SLOT;
                                end else
                                    state <= GRANT;
                            end
                        end
                    end
                end
                COOL: if (count != 24'd0) count <= count - 24'd1;
                      else state <= FINISH;
                FINISH: begin
                    // refresh off before the control logic takes over
                    refresh <= 1'b0;
                    state <= IDLE;
                end
                default: state <= IDLE;
            endcase

            // a file was put in or taken out; last, so that it wins over the
            // clearing of "dirty" above
            for (i = 0; i < 6; i = i + 1)
                if (image_mounted[i]) size[i] <= new_size;
            if (change) begin
                dirty <= 1'b1;
                quiet <= QUIET_CLOCKS;
            end
        end
    end
endmodule
`default_nettype wire
