// SPDX-License-Identifier: GPL-2.0-or-later
// The files the Companion mounts, and their way into the machine.
//
//   slot 0  tape      .p (ZX81) or .o (ZX80)   read when LOAD reaches the tape
//   slot 1  colours   .col (CHROMA81)          read just before the tape
//   slot 2  chars     .chr (QS character board) read just before the tape
//   slot 3  ROM       replaces the built in ROM, read at once
//
// All reading is done by porting/rtl/companion_rom_loader.v (one sector at a
// time, flow controlled, copes with a mount in mid transfer); this module says
// which file it is to read.
module zx_files #(
    parameter integer SETTLE_BITS = 16
) (
    input  wire        clk,
    input  wire        reset,           // power-on reset only

    // sd_card.v
    input  wire [7:0]  image_mounted,
    input  wire [63:0] image_size,
    output wire [7:0]  sd_rstart,
    output wire [31:0] sd_rsector,
    input  wire        sd_rbusy,
    input  wire        sd_rdone,
    input  wire        sd_outen,
    input  wire [8:0]  sd_outaddr,
    input  wire [7:0]  sd_outbyte,

    // the machine
    input  wire        machine_reset,
    input  wire        tape_start,      // pulse: LOAD wants the tape
    input  wire        chroma,          // CHROMA81 fitted
    output wire        tape_present,
    output reg         tape_new,        // pulse: a tape file was mounted
    output reg         tape_done,       // pulse: all of it has been delivered
    output wire        file_wr,
    output reg  [1:0]  file_target,
    output wire [15:0] file_addr,
    output wire [7:0]  file_data,
    output wire        rom_busy,        // hold the machine in reset
    output wire        busy
);
    localparam [1:0] TG_TAPE = 2'd0, TG_COL = 2'd1, TG_CHR = 2'd2, TG_ROM = 2'd3;
    // largest files taken: a tape must fit between 4000h and FFFFh
    localparam [31:0] MAX_TAPE = 32'd49143, MAX_COL = 32'd65536,
                      MAX_CHR  = 32'd65536, MAX_ROM = 32'd16384;

    reg [16:0] size [0:3];
    reg [3:0]  present;

    wire [31:0] new_size = image_size[31:0];
    wire        huge = image_size[63:32] != 32'd0;

    function fits(input [1:0] slot, input [31:0] n);
        case (slot)
            2'd0: fits = n != 0 && n <= MAX_TAPE;
            2'd1: fits = n != 0 && n <= MAX_COL;
            2'd2: fits = n != 0 && n <= MAX_CHR;
            default: fits = n != 0 && n <= MAX_ROM;
        endcase
    endfunction

    assign tape_present = present[0];

    // -----------------------------------------------------------------
    localparam [1:0] IDLE = 2'd0, START = 2'd1, RUN = 2'd2;
    reg [1:0] state;
    reg [1:0] slot;             // the file being read
    reg       rom_pending;
    reg       tape_pending;     // a tape load is wanted or running
    reg       col_wanted, chr_wanted;
    reg       go;               // pulse into the loader

    wire        loading, loaded, loader_valid, loader_start;
    wire [31:0] loader_size;
    wire        loader_rstart;
    wire [7:0]  loader_data;

    assign busy = state != IDLE;
    assign rom_busy = rom_pending || (state != IDLE && slot == 2'd3);

    companion_rom_loader #(
        .MAX_BYTES(32'd131072), .SETTLE_BITS(SETTLE_BITS), .TAIL_CLOCKS(8'd8)
    ) loader (
        .clk(clk), .reset(reset),
        .mounted(go), .image_size({47'd0, size[slot]}),
        .sd_rstart(loader_rstart), .sd_rsector(sd_rsector),
        .sd_rbusy(sd_rbusy), .sd_rdone(sd_rdone), .sd_outen(sd_outen),
        .sd_outaddr(sd_outaddr), .sd_outbyte(sd_outbyte), .sd_active(),
        .loading(loading), .loaded(loaded), .start(loader_start),
        .size(loader_size), .rejected(),
        .data(loader_data), .valid(loader_valid), .ready(1'b1)
    );

    assign sd_rstart = (state == RUN && loader_rstart) ? (8'd1 << slot) : 8'd0;

    // the byte's place in the file
    reg [16:0] offset;
    always @(posedge clk) begin
        if (reset || go || loader_start) offset <= 17'd0;
        else if (loader_valid) offset <= offset + 17'd1;
    end
    // every clock with `valid` takes one byte, since ready is always high
    assign file_wr = state == RUN && loader_valid && !offset[16];
    assign file_addr = offset[15:0];
    assign file_data = loader_data;

    integer i;
    always @(posedge clk) begin
        if (reset) begin
            state <= IDLE;
            slot <= 2'd0;
            present <= 4'd0;
            for (i = 0; i < 4; i = i + 1) size[i] <= 17'd0;
            rom_pending <= 1'b0;
            tape_pending <= 1'b0;
            col_wanted <= 1'b0;
            chr_wanted <= 1'b0;
            go <= 1'b0;
            tape_new <= 1'b0;
            tape_done <= 1'b0;
            file_target <= TG_TAPE;
        end else begin
            go <= 1'b0;
            tape_new <= 1'b0;
            tape_done <= 1'b0;

            if (tape_start) begin
                tape_pending <= 1'b1;
                col_wanted <= present[1] && chroma;
                chr_wanted <= present[2];
            end

            case (state)
                IDLE:
                    if (rom_pending) begin
                        rom_pending <= 1'b0;
                        slot <= 2'd3;
                        file_target <= TG_ROM;
                        state <= START;
                    end else if (tape_pending && !tape_start) begin
                        if (col_wanted && present[1]) begin
                            slot <= 2'd1;
                            file_target <= TG_COL;
                            state <= START;
                        end else if (chr_wanted && present[2]) begin
                            slot <= 2'd2;
                            file_target <= TG_CHR;
                            state <= START;
                        end else if (present[0]) begin
                            slot <= 2'd0;
                            file_target <= TG_TAPE;
                            state <= START;
                        end
                    end
                START: begin
                    go <= 1'b1;
                    state <= RUN;
                end
                RUN:
                    // `loading` rises the clock after `go`
                    if (!go && !loading && loaded) begin
                        state <= IDLE;
                        case (slot)
                            2'd0: begin tape_pending <= 1'b0; tape_done <= 1'b1; end
                            2'd1: col_wanted <= 1'b0;
                            2'd2: chr_wanted <= 1'b0;
                            default: ;
                        endcase
                    end
                default: state <= IDLE;
            endcase

            // a reset machine has given up its tape load
            if (machine_reset && !tape_start) begin
                tape_pending <= 1'b0;
                if (state != IDLE && slot != 2'd3) begin
                    state <= IDLE;
                    go <= 1'b0;
                end
            end

            // mounts and ejects (these win over everything above)
            for (i = 0; i < 4; i = i + 1)
                if (image_mounted[i]) begin
                    if (!huge && fits(i[1:0], new_size)) begin
                        present[i] <= 1'b1;
                        size[i] <= new_size[16:0];
                    end else begin
                        present[i] <= 1'b0;
                        size[i] <= 17'd0;
                    end
                    // the file being read changed under us: start again
                    if (state != IDLE && slot == i[1:0]) begin
                        state <= IDLE;
                        go <= 1'b0;
                    end
                end
            if (image_mounted[0] && !huge && fits(2'd0, new_size)) tape_new <= 1'b1;
            if (image_mounted[3] && !huge && fits(2'd3, new_size)) rom_pending <= 1'b1;
        end
    end
endmodule
