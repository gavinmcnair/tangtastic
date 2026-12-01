//============================================================================
//  The ZX81 / ZX80 machine.
//
//  Derived from ZX81.sv of MiSTer-devel/ZX81_MiSTer (commit 9b24af6):
//    Port to MiSTer.  Copyright (C) 2018,2019 Sorgelig
//    ZX80-ZX81 replica for MiST.  Copyright (C) 2018 Szombathelyi Gyorgy
//  Changes for the Tang Nano 20K and the MiSTle FPGA Companion, 2026.
//
//  This program is free software; you can redistribute it and/or modify it
//  under the terms of the GNU General Public License as published by the Free
//  Software Foundation; either version 2 of the License, or (at your option)
//  any later version.
//
//  This program is distributed in the hope that it will be useful, but WITHOUT
//  ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or
//  FITNESS FOR A PARTICULAR PURPOSE.  See the GNU General Public License for
//  more details.
//============================================================================
//
// What differs from ZX81.sv (patches/zx_machine.diff is the full comparison):
//  - the MiSTer framework (hps_io, scandoubler, ADC tape input) is gone; the
//    settings come in as ports
//  - clock enables are made on the rising edge (same relative timing)
//  - memory is block RAM in zx_memory.v; the CHROMA81 colour RAM shares the
//    top 16K bank, which the processor cannot see while CHROMA81 is on
//  - the tape is not buffered: while the patched LOAD routine runs, the file
//    is streamed from the SD card straight into memory (zx_files.v), and the
//    routine is told to finish when the last byte has arrived. Reset does not
//    eject the tape.

module zx_machine #(
    parameter ROM_FILE = "gen/zx8x.hex",
    // clocks of reset after a change of model or memory size
    parameter integer CHANGE_RESET = 1000000,
    // Simulation only: 4 runs every clock enable four times as often, all in
    // the same relation to one another, to shorten long runs. 1 when built.
    parameter [4:0]   CE_STEP = 5'd1
) (
    input             clk_sys,          // 52 MHz
    input             reset_in,         // any reset request

    // settings
    input             cfg_zx80,         // 0 ZX81, 1 ZX80
    input       [1:0] cfg_mem,          // 0 16K, 1 32K, 2 48K, 3 1K
    input             cfg_lowram,       // 8K of RAM at 2000h
    input       [1:0] cfg_chr128,       // 0 128 chars, 1 64 chars, 2 disabled
    input             cfg_qs_off,       // QS character board disabled
    input             cfg_chroma,       // CHROMA81 fitted
    input             cfg_ntsc,         // 0 50 Hz, 1 60 Hz
    input             cfg_inverse,
    input             cfg_black_border,
    input       [1:0] cfg_slow_speed,   // 0 original, 1 no wait, 2 x2, 3 x8
    input       [1:0] cfg_joystick,     // 0 cursor, 1 Sinclair, 2 ZX81

    input       [4:0] joy,              // {fire, up, down, left, right}
    input             qs_toggle,        // one clock: F1

    // keyboard: the row address goes out, the five column lines come back
    output     [15:0] cpu_addr,
    input       [4:0] key_data,         // active low

    // tape and companion files (zx_files.v)
    input             tape_present,
    output reg        tape_start = 0,   // one clock: LOAD has reached the tape
    output reg        tapeloader = 0,   // the patched loader is running
    input             tape_done,        // pulse: the whole tape is in memory
    input             file_wr,
    input       [1:0] file_target,      // 0 tape, 1 .col, 2 .chr, 3 ROM
    input      [15:0] file_addr,        // offset in the file
    input       [7:0] file_data,

    // video, 6.5 MHz pixels
    output            ce_pix,
    output      [3:0] video_irgb,
    output reg        hblank = 0,
    output reg        vblank = 0,

    // sound (ZON X-81 compatible AY)
    output      [9:0] audio_l,
    output      [9:0] audio_r,

    // for the automatic LOAD and for tests
    output            m1_fetch,         // one clock: an opcode fetch began
    output            machine_reset,
    output            is_zx81
);

localparam TG_TAPE = 2'd0, TG_COL = 2'd1, TG_CHR = 2'd2, TG_ROM = 2'd3;

////////////////////   CLOCKS   ///////////////////

reg  ce_cpu_p = 0;
reg  ce_cpu_n = 0;
reg  ce_6m5 = 0, ce_3m25 = 0, ce_psg = 0;

reg [4:0] counter = 0;
reg [1:0] turbo = 0;
reg       slow_mode = 0;

always @(posedge clk_sys) begin
    counter <= counter + CE_STEP;
    if (~slow_mode) turbo <= cfg_slow_speed;

    if (slow_mode & turbo[1]) begin
        ce_cpu_p <= (counter[2:0] == 3'd0) | turbo[0];
        ce_cpu_n <= (counter[2:0] == 3'd4) | turbo[0];
    end else begin
        ce_cpu_p <= counter[3:0] == 4'd0;
        ce_cpu_n <= counter[3:0] == 4'd8;
    end
    ce_3m25 <= counter[3:0] == 4'd0;
    ce_6m5  <= counter[2:0] == 3'd0;
    ce_psg  <= counter[4:0] == 5'd0;
end

///////////////////   RESET   ///////////////////

reg       reset = 1'b1;
reg       zx81 = 1'b1;
reg [1:0] mem_size = 2'd1;      // 0 - 1k, 1 - 16k, 2 - 32k, 3 - 48k
reg [20:0] timeout = 0;
wire [1:0] want_size = cfg_mem + 2'd1;

always @(posedge clk_sys) begin
    reset <= reset_in | (|timeout);
    if (reset) begin
        zx81 <= ~cfg_zx80;
        mem_size <= want_size;
    end

    if (timeout != 0) timeout <= timeout - 1'd1;
    if (!reset && (zx81 != ~cfg_zx80 || mem_size != want_size))
        timeout <= CHANGE_RESET;
end
assign machine_reset = reset;
assign is_zx81 = zx81;

wire hz50 = ~cfg_ntsc;

///////////////////   CPU   ///////////////////
wire [15:0] addr;
wire  [7:0] cpu_din;
wire  [7:0] cpu_dout;
wire        nM1;
wire        nMREQ;
wire        nIORQ;
wire        nRD;
wire        nWR;
wire        nRFSH;
wire        nHALT;
wire        nINT = addr[6];
wire        nWAIT;
wire        nNMI;

// the netlist used in simulation has no unused ports
T80pa cpu
(
    .RESET_n(~reset),
    .CLK(clk_sys),
    .CEN_p(ce_cpu_p),
    .CEN_n(ce_cpu_n),
    .WAIT_n(nWAIT),
    .INT_n(nINT),
    .NMI_n(nNMI),
    .BUSRQ_n(1'b1),
    .M1_n(nM1),
    .MREQ_n(nMREQ),
    .IORQ_n(nIORQ),
    .RD_n(nRD),
    .WR_n(nWR),
    .RFSH_n(nRFSH),
    .HALT_n(nHALT),
    .BUSAK_n(),
    .OUT0(1'b0),
    .A(addr),
    .DI(cpu_din),
    .DO(cpu_dout),
    .REG(),
    .DIRSet(1'b0),
    .DIR(212'd0)
);
assign cpu_addr = addr;

wire [7:0] mem_out;
wire [7:0] io_dout;
wire       nopgen;

assign cpu_din = ({nMREQ, ~nM1 | nIORQ | nRD} == 2'b01) ? ((~nM1 & nopgen) ? 8'h00 : mem_out) :
                 ({nMREQ, ~nM1 | nIORQ | nRD} == 2'b10) ? io_dout : 8'hFF;

reg old_m1_f = 1'b1;
always @(posedge clk_sys) old_m1_f <= nM1;
assign m1_fetch = ~nM1 & old_m1_f & ~reset;

//////////////////   MEMORY   //////////////////
wire low16k_e = ~addr[15] | ~mem_size[1];
wire ramLo_e  = ~addr[14] & addr[13] & low16k_e;
wire ramHi_e  = addr[15] & mem_size[1] & (~addr[14] | (nM1 & mem_size[0]));
wire ram_e    = addr[14] | ramHi_e | (ramLo_e & cfg_lowram);

// Registers that ZX81.sv leaves to power up as zero are given that value here,
// so that the simulation and Gowin start as the Altera build does.
reg [7:0] ram_data_latch = 0;
reg [2:0] row_counter = 0;

wire [12:0] rom_a = nRFSH ? addr[12:0] :
    { addr[12:9] + {3'd0, (addr[13] & ram_data_latch[7] & addr[8] & ~cfg_chr128[0])},
      ram_data_latch[5:0], row_counter };
wire        rom_e = ~addr[14] & ~addr[13] & (~addr[12] | zx81) & low16k_e;

reg [15:0] ram_a;
always @* begin
    if (ramLo_e)
        ram_a = {3'b001, ~cfg_chr128[1] ? rom_a : addr[12:0]};      // 8K at 2000h
    else case (mem_size)
        2'b00: ram_a = {6'b010000, addr[9:0]};                      // 1K
        2'b01: ram_a = {2'b01, addr[13:0]};                         // 16K
        default:
            casez ({mem_size[0], addr[15:14]})
                3'b?0?: ram_a = {2'b01, addr[13:0]};                // main 16K
                3'b?10: ram_a = {2'b10, addr[13:0]};                // data 16K
                3'b011: ram_a = {2'b01, addr[13:0]};                // 32K: mirrored main 16K
                // 48K: last 16K on non-M1 cycles, mirrored main 16K on M1
                default: ram_a = {nM1, 1'b1, addr[13:0]};
            endcase
    endcase
end

//////////////////// CHROMA81 ////////////////////
// mapped at C000 and accessible only in non-M1 cycles
wire ch81_e   = cfg_chroma & ~nMREQ & nM1 & &addr[15:14];
wire ch81_sel = ~nIORQ & (addr == 16'h7FEF) & cfg_chroma;
reg  [7:0] ch81_dat = 0;

//////////////////// QS CHRS /////////////////////
reg  qs = 0;
wire qs_e = nRFSH ? (addr[15:10] == 6'b100001) : (qs & (addr[15:9] == 7'b0001111)); // 8400-87FF / 1E00-1F00

// file writes (zx_files.v)
wire fw_tape = file_wr && file_target == TG_TAPE && tapeloader;
wire fw_col  = file_wr && file_target == TG_COL;
wire fw_chr  = file_wr && file_target == TG_CHR && file_addr < 16'd1024;
wire fw_rom  = file_wr && file_target == TG_ROM && file_addr < 16'd12288;

// where a tape byte goes: a .p file starts at 4009h, a .o file at 4000h
wire [16:0] tape_off = {1'b0, file_addr} + (zx81 ? 17'd9 : 17'd0);
wire [16:0] tape_lin = 17'h4000 + tape_off;
wire [15:0] tape_phys = mem_size[1] ? tape_lin[15:0] : {2'b01, tape_off[13:0]};
// beyond the end of memory (or into a colour RAM) nothing is written
wire tape_fits = !mem_size[1] ||
                 (!tape_lin[16] && !(tape_lin[15:14] == 2'b11 && (cfg_chroma || !mem_size[0])));

wire [7:0] ram_out, rom_out, qs_out, ch81_out;

zx_memory #(.ROM_FILE(ROM_FILE)) memory
(
    .clk(clk_sys),

    // main RAM, processor side
    .ram_addr((fw_tape) ? tape_phys :
              (fw_col)  ? {2'b11, 4'b0000, file_addr[9:0]} :
              (ch81_e & ~nWR) ? {2'b11, addr[13:0]} : ram_a),
    .ram_we((~nWR & ~nMREQ & ram_e & ~ch81_e) |
            (~nWR & ch81_e) |
            (fw_tape & tape_fits) |
            (fw_col & cfg_chroma & (file_addr < 16'd1024))),
    .ram_d(fw_tape | fw_col ? file_data : cpu_dout),
    .ram_q(ram_out),

    // colour RAM read (the top bank)
    .col_addr(nRFSH ? addr[13:0] : {4'b0000, ram_data_latch[7], rom_a[8:0]}),
    .col_q(ch81_out),

    .rom_addr({(zx81 ? {1'b0, rom_a[12]} : 2'b10), rom_a[11:0]}),
    .rom_q(rom_out),
    .rom_we(fw_rom),
    .rom_waddr(file_addr[13:0]),
    .rom_d(file_data),

    .qs_addr(nRFSH ? addr[9:0] : {ram_data_latch[7], rom_a[8:0]}),
    .qs_we(fw_chr | (~nWR & ~nMREQ & qs_e)),
    .qs_waddr(fw_chr ? file_addr[9:0] : addr[9:0]),
    .qs_d(fw_chr ? file_data : cpu_dout),
    .qs_q(qs_out)
);

////////////////////  TAPE  //////////////////////
// patch the load ROM routines to loop until the memory is filled from
// $4000 (.o file) or $4009 (.p file):
//   xor a; loop: nop or scf, jr nc loop, jp h0207 (jp h0203 - ZX80)
reg tape_finished = 0;

wire [15:0] patch_off = addr - (zx81 ? 16'h0347 : 16'h0207);
reg  [7:0] patch_q;
always @* begin
    case (patch_off[2:0])
        3'd0: patch_q = 8'hAF;
        3'd1: patch_q = tape_finished ? 8'h37 : 8'h00;
        3'd2: patch_q = 8'h30;
        3'd3: patch_q = 8'hFD;
        3'd4: patch_q = 8'hC3;
        3'd5: patch_q = zx81 ? 8'h07 : 8'h03;
        3'd6: patch_q = 8'h02;
        default: patch_q = 8'h00;
    endcase
end

reg old_nM1 = 1'b1;
always @(posedge clk_sys) begin
    old_nM1 <= nM1;
    tape_start <= 0;

    if (reset) begin
        tapeloader <= 0;
        tape_finished <= 0;
    end else begin
        if (tape_done & tapeloader) tape_finished <= 1;

        if (~nM1 & old_nM1) begin
            if (tapeloader) begin
                if (zx81 ? (addr >= 16'h03C3 || addr < 16'h0347)
                         : (addr >= 16'h024D || addr < 16'h0207))
                    tapeloader <= 0;
            end else if (tape_present && addr == (zx81 ? 16'h0347 : 16'h0207)) begin
                tapeloader <= 1;
                tape_finished <= 0;
                tape_start <= 1;
            end
        end
    end
end

assign mem_out = tapeloader                  ? patch_q  :
                 (~cfg_qs_off & qs_e)        ? qs_out   :
                 ch81_e                      ? ch81_out :
                 rom_e                       ? rom_out  :
                 ram_e                       ? ram_out  : 8'hFF;

////////////////////  VIDEO //////////////////////
// Based on the schematic:
// http://searle.hostei.com/grant/zx80/zx80.html

// character generation
assign    nopgen = addr[15] & ~mem_out[6] & nHALT;
wire      data_latch_enable = nRFSH & ce_cpu_p & ~nMREQ;
reg       nopgen_store = 0;
reg       NMIlatch = 0;
reg       shifter_en = 0;
wire      shifter_start = nMREQ & nopgen_store & ce_cpu_p & shifter_en & ~NMIlatch;
reg [7:0] shifter_reg = 0;
reg       inverse = 0;
wire      video_out = (~cfg_inverse ^ shifter_reg[7] ^ inverse);
reg [7:0] paper_reg = 0;
wire      border = ~paper_reg[7];
reg [7:0] attr = 0, attr_latch = 0;
reg       hsync = 0;
reg       vsync = 0;    // cleaned version
reg       vs = 0;       // momentary version, sometimes used for row_counter reset trick

reg old_hsync_v = 0, old_hblank_v = 0;
reg old_shifter_start = 0;

always @(posedge clk_sys) begin
    if (ce_6m5) begin
        old_hsync_v <= hsync;

        if (data_latch_enable) begin
            ram_data_latch <= mem_out;
            nopgen_store <= nopgen;
            attr_latch <= ch81_out;
        end

        if (nMREQ & ce_cpu_p) inverse <= 0;

        old_shifter_start <= shifter_start;
        shifter_reg <= { shifter_reg[6:0], 1'b0 };
        paper_reg   <= { paper_reg[6:0], 1'b0 };

        if (~old_shifter_start & shifter_start) begin
            shifter_reg <= (~nM1 & nopgen) ? 8'h0 : mem_out;
            inverse <= ram_data_latch[7];
            paper_reg <= 8'hFF;
            attr <= ch81_dat[4] ? attr_latch : ch81_out;
        end

        if (~old_hsync_v & hsync) row_counter <= row_counter + 1'd1;
        if (vs) row_counter <= 0;

        // extended suppress to reduce garbage
        old_hblank_v <= hblank;
        if (~old_hblank_v & hblank) shifter_en <= 0;
        if (old_hblank_v & ~hblank) shifter_en <= ~NMIlatch;
    end
end

wire kbd_n = nIORQ | nRD | addr[0];

// vsync generator
always @(posedge clk_sys) begin
    if (~nIORQ & ~nWR & ~NMIlatch) vs <= 0;
    if (~kbd_n & ~NMIlatch)        vs <= 1;
    if (!hsync) vsync <= vs;
end

// ZX81 upgrade
// http://searle.hostei.com/grant/zx80/zx80nmi.html
assign nWAIT = ~nHALT | nNMI | (slow_mode & |cfg_slow_speed);
assign nNMI = ~NMIlatch | ~hsync;

reg [6:0] fcnt = 0;
reg old_halt = 0, old_latch = 0;
always @(posedge clk_sys) begin
    old_latch <= NMIlatch;
    old_halt  <= nHALT;

    // Time out to enable turbo modes after reset,
    // otherwise ZX81 FW won't enter slow mode!
    if (~old_latch & NMIlatch) begin
        if (&fcnt) slow_mode <= 1;
        else fcnt <= fcnt + 1'd1;
    end
    if (old_halt & ~nHALT) slow_mode <= 0;

    if (reset) {fcnt, slow_mode} <= 0;
end

reg [7:0] sync_counter = 0;
always @(posedge clk_sys) begin
    if (ce_3m25) begin
        sync_counter <= sync_counter + 1'd1;
        if (sync_counter == 206) sync_counter <= 0;
        if (sync_counter == 15)  hsync <= 1;
        if (sync_counter == 31)  hsync <= 0;
    end

    if (~nM1 & ~nIORQ) {hsync, sync_counter} <= 0;

    if (zx81) begin
        if (~nIORQ & ~nWR & (addr[0] ^ addr[1])) NMIlatch <= addr[1];
    end else begin
        NMIlatch <= 0;
    end
end

// re-sync
reg [8:0] cnt = 0;
reg [4:0] vreg = 0;
reg       old_hsync_r = 0;
always @(posedge clk_sys) begin
    if (ce_6m5) begin
        cnt <= cnt + 1'd1;
        if (cnt == 413) cnt <= 0;

        if (cnt == 400) hblank <= 1;
        if (cnt == 72)  hblank <= 0;

        old_hsync_r <= hsync;
        if (~old_hsync_r & hsync) begin
            vreg <= {vreg[3:0], vsync};
            vblank <= |{vreg, vsync};
            if (&vreg[3:2]) cnt <= 0;
        end
    end
end

reg [3:0] irgb;
always @* begin
    if (cfg_black_border & border)     irgb = 4'd0;
    else if (~ch81_dat[5])             irgb = {4{video_out}};
    else if (border)                   irgb = ch81_dat[3:0];
    else                               irgb = video_out ? attr[7:4] : attr[3:0];
end
assign video_irgb = irgb;
assign ce_pix = ce_6m5;

// CHROMA81 control register, colour file flags
reg set_m0 = 0;
reg old_tapeloader_c = 0;
always @(posedge clk_sys) begin
    if (reset | ~cfg_chroma) {set_m0, ch81_dat} <= 0;
    else if (ch81_sel & ~nWR) ch81_dat <= cpu_dout;

    if (tape_start) set_m0 <= 0;
    if (fw_col && cfg_chroma) begin
        set_m0 <= 1;
        if (file_addr == 16'd1024) ch81_dat[3:0] <= file_data[3:0];
    end

    old_tapeloader_c <= tapeloader;
    if (old_tapeloader_c & ~tapeloader & set_m0 & cfg_chroma & ~reset) ch81_dat[5:4] <= 2'b10;
end

reg qs_set = 0;
reg old_tapeloader_q = 0;
always @(posedge clk_sys) begin
    if (qs_toggle) qs <= ~qs;

    if (tape_start) qs_set <= 0;
    if (fw_chr) qs_set <= 1;

    old_tapeloader_q <= tapeloader;
    if (old_tapeloader_q & ~tapeloader & qs_set) qs <= 1;

    if (reset) {qs_set, qs} <= 0;
end

////////////////////  SOUND //////////////////////
wire [7:0] psg_out;
wire       psg_sel = ~nIORQ & &addr[3:0]; // xF
wire [7:0] psg_ch_a, psg_ch_b, psg_ch_c;

ym2149 psg
(
    .CLK(clk_sys),
    .CE(ce_psg),
    .RESET(reset),
    .BDIR(psg_sel & ~nWR),
    .BC(psg_sel & (&addr[7:6] ^ nWR)),
    .DI(cpu_dout),
    .DO(psg_out),
    .CHANNEL_A(psg_ch_a),
    .CHANNEL_B(psg_ch_b),
    .CHANNEL_C(psg_ch_c),
    .SEL(1'b0),
    .MODE(1'b0),
    .ACTIVE(),
    .IOA_in(8'hFF),
    .IOA_out(),
    .IOB_in(8'hFF),
    .IOB_out()
);

assign audio_l = { 1'b0, psg_ch_a, 1'b0 } + { 2'b00, psg_ch_b };
assign audio_r = { 1'b0, psg_ch_c, 1'b0 } + { 2'b00, psg_ch_b };

////////////////////   HID   /////////////////////
wire [1:0] jsel = cfg_joystick;

// ZX81 67890
wire [4:0] joyzx = ({5{jsel[1]}} & {joy[2], joy[3], joy[0], joy[1], joy[4]});

// Sinclair 1 67890
wire [4:0] joys1 = ({5{jsel[0]}} & {joy[1:0], joy[2], joy[3], joy[4]});

// Cursor 56780
wire [4:0] joyc1 = {5{!jsel}} & {joy[2], joy[3], joy[0], 1'b0, joy[4]};
wire [4:0] joyc2 = {5{!jsel}} & {joy[1], 4'b0000};

// map to keyboard
reg [7:0] zxp_out = 8'hFF;
reg       zxp_use = 0;
wire      zxp_sel = ~nIORQ & (addr == 16'hE007);

wire [4:0] joy_kbd = {5{zxp_use}} | (({5{addr[12]}} | ~(joys1 | joyc1 | joyzx)) & ({5{addr[11]}} | ~joyc2));

always @(posedge clk_sys) begin
    if (reset) {zxp_use, zxp_out} <= 9'h0FF;
    else if (zxp_sel & ~nWR) begin
        zxp_out <= 8'hFF;
        if (cpu_dout == 8'hAA) zxp_out <= 8'hF0;
        if (cpu_dout == 8'h55) zxp_out <= 8'h0F;
        if (cpu_dout == 8'hA0) {zxp_use, zxp_out} <= {1'b1, ~joy[3:0], ~joy[4], 3'b000};
    end
end

wire tape_in = 1'b0;    // no cassette input on this board

assign io_dout = ~kbd_n    ? { tape_in, hz50, 1'b0, key_data[4:0] & joy_kbd } :
                 zxp_sel   ? zxp_out :
                 ch81_sel  ? 8'hDF :
                 psg_sel   ? psg_out : 8'hFF;

endmodule
