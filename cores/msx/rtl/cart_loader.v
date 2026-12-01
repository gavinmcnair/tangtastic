// Cartridge loader of the MSX core. Written for this project.
//
// The system mounts every file chosen on the menu as the image of drive 0, a cartridge file
// too. Each time the machine leaves reset this module, with the processor still held, reads the
// first sector of the image. A file that begins "AB" and is no longer than 2 MB is a
// cartridge: all of it is copied into the MegaRAM's part of the memory through the disk's
// 512 byte buffer, the mapper is chosen (the menu's setting, or a guess from the bank writes
// seen in the file) and only then may the processor run. Anything else is left alone: a disk.
// Loading again at every reset costs a second or two and means the memory never has to keep
// the file through a reset.
//
// The guess looks at the "LD (nnnn),A" instructions (32 lo hi) in the file, in this order:
//   32 KB or less                                        plain (no mapper)
//   a BASIC cartridge for page 2 of 128 KB (no INIT)     Super Lode Runner
//   writes to 6800h or 7800h, twice or more              ASCII 8 KB
//   writes to 5000h, 9000h or B000h, three times or more Konami SCC
//   writes to 4000h, 8000h or A000h, twice or more       Konami
//   a write to 6000h, 7000h or 77FFh                     ASCII 16 KB
//   none of these                                        ASCII 8 KB
// The order and thresholds were chosen so that the user's own cartridge files get the mapper
// with which MAME runs them (tools/cart_guess.py is the same rule in Python).
module cart_loader (
    input  wire        clk,            // clk_27m
    input  wire        reset,          // power-on only
    input  wire        run,            // machine out of reset, memory initialised
    input  wire        changed,        // one clock: a file was mounted or ejected in drive 0
    input  wire        inserted,       // the same, when it was a file and not an eject
    input  wire        mounted,        // an image is mounted
    input  wire        too_big,        // longer than 2 MB
    input  wire [21:0] size,           // bytes (when not too_big)
    input  wire [2:0]  sel,            // menu: 0 guess, 1 Konami, 2 Konami SCC, 3 ASCII8,
                                       // 4 ASCII16, 5 Super Lode Runner, 6 plain
    // sector reads, as the machine's own disk driver makes them
    output reg         sd_rd,
    output reg  [12:0] sd_sector,
    input  wire        sd_busy,        // a transfer of the core is waiting or running
    input  wire        sd_done,
    input  wire        sd_strobe,      // a byte of the sector is going into the buffer
    input  wire [8:0]  sd_addr,
    input  wire [7:0]  sd_byte,
    // the sector buffer, read side (clocked: data the cycle after the address)
    output wire [8:0]  buf_addr,
    input  wire [7:0]  buf_q,
    // memory writes
    output reg         wr,
    output reg  [20:0] wr_addr,
    output reg  [7:0]  wr_data,
    output reg         refresh,
    // results
    output reg         busy,           // the processor is held, the buffer and memory are ours
    output reg         cart,           // a cartridge is in the memory
    output reg  [2:0]  kind,           // its mapper, numbered as sel
    output reg  [7:0]  mask            // 8 KB bank number mask (all ones with no cartridge)
);
    localparam [2:0] K_KONAMI = 3'd1, K_SCC = 3'd2, K_ASCII8 = 3'd3, K_ASCII16 = 3'd4,
                     K_SLR = 3'd5, K_PLAIN = 3'd6;
    localparam [2:0] S_WAIT = 3'd0, S_READ = 3'd1, S_HEADER = 3'd2, S_FETCH = 3'd3,
                     S_LATCH = 3'd4, S_WRITE = 3'd5, S_DECIDE = 3'd6, S_DONE = 3'd7;
    // a memory write: the request is held, then released, for these many clocks
    localparam [4:0] WR_ON = 5'd15, WR_OFF = 5'd21;

    reg [2:0] state = S_WAIT;
    reg [7:0] settle = 8'd0;
    reg [8:0] index = 9'd0;
    reg [4:0] count = 5'd0;
    initial busy = 1'b1;
    assign buf_addr = index;

    // 8 KB banks in the file, a last partial one counted: a patched file may be a little
    // longer than a power of two and use what is beyond it
    wire [8:0]  banks = size[21:13] + (size[12:0] != 13'd0 ? 9'd1 : 9'd0);
    wire [12:0] sectors = size[21:9] + (size[8:0] != 9'd0 ? 13'd1 : 13'd0);
    wire [7:0]  top = banks[7:0] - 8'd1;                  // 256 banks give FF
    wire [7:0]  m1 = top | (top >> 1);
    wire [7:0]  m2 = m1 | (m1 >> 2);
    wire [7:0]  m4 = m2 | (m2 >> 4);

    // the header: "AB", INIT (bytes 2, 3), the page of TEXT (byte 9)
    reg got_a, got_b, init_zero, text_page2;
    // the guess
    reg [7:0] prev1, prev2;
    reg [1:0] n_ascii8, n_scc, n_konami;
    reg       n_low;                                      // a write to 6000h, 7000h or 77FFh

    wire slr_like = init_zero && text_page2 && banks == 9'd16;
    wire [2:0] guess = (banks <= 9'd4) ? K_PLAIN :
                       slr_like ? K_SLR :
                       n_ascii8[1] ? K_ASCII8 :
                       (n_scc == 2'd3) ? K_SCC :
                       n_konami[1] ? K_KONAMI :
                       n_low ? K_ASCII16 : K_ASCII8;

    always @(posedge clk) begin
        if (sd_rd && sd_strobe && sd_sector == 13'd0) begin
            case (sd_addr)
                9'd0: got_a <= sd_byte == 8'h41;
                9'd1: got_b <= sd_byte == 8'h42;
                9'd2: init_zero <= sd_byte == 8'h00;
                9'd3: init_zero <= init_zero && sd_byte == 8'h00;
                9'd9: text_page2 <= sd_byte[7:6] == 2'b10;
                default: ;
            endcase
        end
    end

    // Refresh: the processor, which normally asks for it, is not running. The memory
    // controller gives a refresh the processor's share of the memory as well, so a write made
    // while one is asked for is lost (found in simulation). It is therefore asked for only
    // while a sector is awaited, from 16 clocks after the last write: about 75 us in each
    // sector, followed by 0.4 ms of writing, far more often than the memory needs.
    // The first write of a sector likewise waits until 16 clocks after the refresh ends.
    reg [4:0] quiet = 5'd0, calm = 5'd0;
    always @(posedge clk) begin
        if (refresh) calm <= 5'd0;
        else if (!calm[4]) calm <= calm + 5'd1;
        if (state != S_READ || wr) quiet <= 5'd0;
        else if (!quiet[4]) quiet <= quiet + 5'd1;
        refresh <= busy && run && state == S_READ && quiet[4] && !sd_done;
    end

    always @(posedge clk) begin
        if (sd_done) sd_rd <= 1'b0;
        // a request that the card interface has not taken yet may be withdrawn; one that it
        // has taken is left standing until it is done
        if (state == S_WAIT && !sd_busy) sd_rd <= 1'b0;

        if (reset) begin
            state <= S_WAIT; settle <= 8'd0; sd_rd <= 1'b0; wr <= 1'b0; busy <= 1'b1;
            cart <= 1'b0; kind <= 3'd0; mask <= 8'hff;
        // a new file starts the loader again; an eject only if it is still loading (a
        // loaded cartridge stays until the machine is reset)
        end else if (!run || inserted || (changed && busy)) begin
            state <= S_WAIT; settle <= 8'd0; wr <= 1'b0; busy <= 1'b1;
            cart <= 1'b0; kind <= 3'd0; mask <= 8'hff;
        end else begin
            case (state)
                S_WAIT: begin
                    // not at once: a mount is followed by further commands about the image
                    if (settle != 8'hff) settle <= settle + 8'd1;
                    else if (!sd_busy && !sd_rd) begin
                        if (!mounted || too_big) begin state <= S_DONE; busy <= 1'b0; end
                        else begin
                            sd_rd <= 1'b1; sd_sector <= 13'd0; state <= S_READ;
                        end
                    end
                end
                S_READ:
                    if (sd_done) begin
                        index <= 9'd0;
                        state <= (sd_sector == 13'd0) ? S_HEADER : S_FETCH;
                    end
                S_HEADER:
                    if (got_a && got_b) begin
                        cart <= 1'b1;
                        n_ascii8 <= 2'd0; n_scc <= 2'd0; n_konami <= 2'd0; n_low <= 1'b0;
                        prev1 <= 8'h00; prev2 <= 8'h00;
                        state <= S_FETCH;
                    end else begin state <= S_DONE; busy <= 1'b0; end
                S_FETCH: if (calm[4]) state <= S_LATCH; // the buffer takes the address
                S_LATCH: begin
                    wr_data <= buf_q;
                    wr_addr <= { sd_sector[11:0], index };
                    wr <= 1'b1; count <= 5'd0; state <= S_WRITE;
                    prev1 <= buf_q; prev2 <= prev1;
                    if (prev2 == 8'h32) begin           // LD (buf_q:prev1),A
                        if (prev1 == 8'h00) begin
                            if ((buf_q == 8'h68 || buf_q == 8'h78) && !n_ascii8[1]) n_ascii8 <= n_ascii8 + 2'd1;
                            if ((buf_q == 8'h50 || buf_q == 8'h90 || buf_q == 8'hb0) && n_scc != 2'd3) n_scc <= n_scc + 2'd1;
                            if ((buf_q == 8'h40 || buf_q == 8'h80 || buf_q == 8'ha0) && !n_konami[1]) n_konami <= n_konami + 2'd1;
                            if (buf_q == 8'h60 || buf_q == 8'h70) n_low <= 1'b1;
                        end
                        if (prev1 == 8'hff && buf_q == 8'h77) n_low <= 1'b1;
                    end
                end
                S_WRITE: begin
                    count <= count + 5'd1;
                    if (count == WR_ON) wr <= 1'b0;
                    if (count == WR_OFF) begin
                        index <= index + 9'd1;
                        if (index != 9'd511) state <= S_FETCH;
                        else if (sd_sector + 13'd1 == sectors) state <= S_DECIDE;
                        else begin
                            sd_sector <= sd_sector + 13'd1; sd_rd <= 1'b1; state <= S_READ;
                        end
                    end
                end
                S_DECIDE: begin
                    kind <= (sel == 3'd0 || sel == 3'd7) ? guess : sel;
                    mask <= (banks == 9'd0) ? 8'h00 : m4;
                    state <= S_DONE; busy <= 1'b0;
                end
                S_DONE: ;
            endcase
        end
    end
endmodule
