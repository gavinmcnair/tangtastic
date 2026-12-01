// The Vectrex itself: 6809, 1 KB RAM, 8 KB system ROM (written from outside,
// never part of the bitstream), cartridge window, 6522 VIA, AY-3-8912 and the
// vector generator model. Written for this project; the memory map and wiring
// are those of the console (see README.md).
// SPDX-License-Identifier: GPL-3.0-only
//
//   0000-7FFF  cartridge (standard; 64 KB carts bank their halves with PB6)
//   0000-BFFF  cartridge, four 48 KB banks selected by PB6 and the VIA's IRQ
//   C800-CFFF  RAM (1 KB, mirrored); D000-D7FF VIA; E000-FFFF system ROM
//   unmapped   the last value on the bus
//
// Clocks: one system clock (24.3 MHz). The 6809 bus cycle is 16 clocks (1.52
// MHz); the beam model runs every 2nd clock.
module vec_system (
    input  wire        clk,
    input  wire        reset,           // hold the machine
    // with reset: fill the RAM as a console just switched on finds it, with
    // no pattern (the system ROM's random numbers start from what is there)
    input  wire        ram_fill,

    // the system ROM, written while the machine is held
    input  wire        bios_we,
    input  wire [12:0] bios_addr,
    input  wire [7:0]  bios_data,

    // the cartridge: the file's address, wanted while cart_req; cart_data is
    // valid for cart_addr while cart_ack
    input  wire        cart_present,
    input  wire        cart_four48,     // 256 KB four bank flash cart
    input  wire [15:0] cart_mask,       // size - 1, all ones below the top bit
    output wire [17:0] cart_addr,
    output wire        cart_req,
    input  wire [7:0]  cart_data,
    input  wire        cart_ack,

    // controls (1 = pressed); player one only
    input  wire [3:0]  buttons,
    input  wire signed [7:0] pot_x,
    input  wire signed [7:0] pot_y,

    // picture settings
    input  wire        lcd,
    input  wire [1:0]  orient,
    input  wire [1:0]  gain,
    input  wire        thick,

    output wire        px_valid,
    output wire [9:0]  px_row,
    output wire [9:0]  px_col,
    output wire [7:0]  px_val,
    output wire        px_thick,

    output reg  [15:0] audio,           // unsigned, with a constant part

    output wire [15:0] dbg_addr,
    output wire        dbg_e_fall
);
    // ---- clocks and reset ----
    // The 6809 takes its reset on bus cycles, so the cycles never stop: reset is
    // held for a few of them after `reset` falls. While the machine waits for a
    // cartridge byte the whole of it stands still, beam included, so that the
    // lengths the program times with the VIA stay exact.
    reg [1:0] sub = 2'd0;
    reg [1:0] ph = 2'd0;
    reg       ce12 = 1'b0;
    reg       frozen = 1'b0;
    reg [2:0] reset_count = 3'd7;
    wire      sys_reset = reset || reset_count != 3'd0;
    wire      c4 = sub == 2'd3;
    wire      cart_wait;
    // the edge before E falls waits for the cartridge's data
    reg       cart_late = 1'b0;
    always @(posedge clk) cart_late <= cart_wait;
    wire      go = c4 && !(ph == 2'd1 && cart_late && !sys_reset);
    wire      e_fall = go && ph == 2'd2;
    wire      q_fall = go && ph == 2'd3;
    always @(posedge clk) begin
        sub <= sub + 2'd1;
        if (c4) frozen <= !go;
        ce12 <= sub[0] && (c4 ? go : !frozen);
        if (go) ph <= ph + 2'd1;
        if (reset) reset_count <= 3'd7;
        else if (e_fall && reset_count != 3'd0) reset_count <= reset_count - 3'd1;
    end

    // ---- the CPU ----
    // The bus is registered on the way out and on the way in: the CPU's
    // outputs stand for a whole bus cycle (16 clocks) and its input is only
    // used at the end of one, so a clock's delay changes nothing and keeps the
    // processor's logic and the decoding apart for timing.
    wire [15:0] cpu_addr;
    wire [7:0]  cpu_dout;
    wire        cpu_rnw;
    reg  [15:0] addr = 16'hffff;
    reg  [7:0]  cpu_do = 8'd0;
    reg         rnw = 1'b1;
    reg  [7:0]  cpu_di;
    reg  [7:0]  cpu_di_r = 8'd0;
    always @(posedge clk) begin
        addr <= cpu_addr;
        cpu_do <= cpu_dout;
        rnw <= cpu_rnw;
        cpu_di_r <= cpu_di;
    end
    wire        via_irq;
    mc6809i_ce cpu (
        .D(cpu_di_r), .DOut(cpu_dout), .ADDR(cpu_addr), .RnW(cpu_rnw),
        .clk(clk), .e_fall(e_fall), .q_fall(q_fall),
        .BS(), .BA(), .nIRQ(!via_irq), .nFIRQ(1'b1), .nNMI(1'b1),
        .AVMA(), .BUSY(), .LIC(),
        .nHALT(1'b1), .nRESET(!sys_reset), .nDMABREQ(1'b1), .RegData()
    );
    assign dbg_addr = addr;
    assign dbg_e_fall = e_fall;

    // ---- decode ----
    wire in_c_d = addr[15:13] == 3'b110;
    wire ram_cs = in_c_d && addr[11];
    wire via_cs = in_c_d && addr[12];
    wire rom_cs = addr[15:13] == 3'b111;
    wire cart_cs = cart_present && (cart_four48 ? addr[15:14] != 2'b11 : !addr[15]);

    // ---- RAM and system ROM (synchronous reads: the address is stable for
    // 16 clocks before it is used) ----
    reg [7:0] ram [0:1023];
    reg [7:0] ram_q;
    reg [9:0] fill_addr = 10'd0;
    // a free running xorshift generator; the last two bytes (CBFE, the flag
    // that says "warm start" when it holds 7321) are always zero
    reg [15:0] noise = 16'hace1;
    wire [15:0] noise1 = noise ^ (noise << 7);
    wire [15:0] noise2 = noise1 ^ (noise1 >> 9);
    wire      ram_we = ram_fill || (e_fall && ram_cs && !rnw && !sys_reset);
    wire [9:0] ram_wa = ram_fill ? fill_addr : addr[9:0];
    wire [7:0] ram_wd = !ram_fill ? cpu_do : &fill_addr[9:1] ? 8'd0 :
                        noise[7:0] ^ noise[15:8];
    always @(posedge clk) begin
        noise <= noise2 ^ (noise2 << 8);
        fill_addr <= ram_fill ? fill_addr + 10'd1 : 10'd0;
        ram_q <= ram[addr[9:0]];
        if (ram_we) ram[ram_wa] <= ram_wd;
    end
    reg [7:0] rom [0:8191];
    reg [7:0] rom_q;
    always @(posedge clk) begin
        rom_q <= rom[addr[12:0]];
        if (bios_we) rom[bios_addr] <= bios_data;
    end

    // ---- the VIA ----
    wire [7:0] via_do, pa_out, pa_oe, pb_out, pb_oe, pb_in, pa_in, pb_pins;
    wire       ca2, cb2;
    wire [7:0] ay_do;
    wire       compare;
    wire [1:0] pot_sel = pb_pins[2:1];
    // player one only: the second port reads as a stick at rest
    wire signed [7:0] pot = pot_sel[1] ? 8'sd0 : pot_sel[0] ? pot_y : pot_x;
    assign compare = $signed({pot[7], pot}) > $signed({pa_out[7], pa_out});
    // PB5: comparator, PB6: the cartridge's line (pulled up)
    assign pb_in = {1'b1, 1'b1, compare, 5'b11111};
    assign pa_in = (pa_out & pa_oe) | (ay_do & ~pa_oe);
    // pins that nothing drives read high (the RAMP line must be off at reset)
    assign pb_pins = pb_out | ~pb_oe;
    vec_via via (
        .clk(clk), .reset(sys_reset), .cyc(e_fall), .cs(via_cs), .rw(rnw), .rs(addr[3:0]),
        .din(cpu_do), .dout(via_do), .irq(via_irq),
        .pa_in(pa_in), .pb_in(pb_in), .ca1_in(1'b1),
        .pa_out(pa_out), .pa_oe(pa_oe), .pb_out(pb_out), .pb_oe(pb_oe),
        .ca2_out(ca2), .cb2_out(cb2)
    );

    // ---- cartridge address ----
    wire pb6_level = pb_oe[6] ? pb_out[6] : (cart_four48 ? 1'b1 : cart_mask[15]);
    wire [1:0] bank = {!via_irq, pb6_level};
    assign cart_addr = cart_four48 ? {bank, addr[15:0]}
                                   : {2'b00, ({pb6_level, addr[14:0]} & cart_mask)};
    assign cart_req = cart_cs;
    assign cart_wait = cart_cs && !cart_ack;

    // ---- the bus ----
    reg [7:0] hold = 8'd0;
    always @* begin
        if (cart_cs) cpu_di = cart_data;
        else if (ram_cs) cpu_di = ram_q;
        else if (via_cs) cpu_di = via_do;
        else if (rom_cs) cpu_di = rom_q;
        else cpu_di = hold;
    end
    always @(posedge clk) if (e_fall) hold <= rnw ? cpu_di : cpu_do;

    // ---- the sound chip: BDIR PB4, BC1 PB3; the buttons are its port A ----
    wire [7:0] ioa_in = ~{4'b0000, buttons};
    wire [9:0] ay_sound;
    jt49_bus psg (
        .rst_n(!sys_reset), .clk(clk), .clk_en(e_fall),
        .bdir(pb_out[4]), .bc1(pb_out[3]), .din(pa_out),
        .sel(1'b1), .dout(ay_do), .sound(ay_sound), .A(), .B(), .C(), .sample(),
        .IOA_in(ioa_in), .IOA_out(), .IOA_oe(),
        .IOB_in(8'd0), .IOB_out(), .IOB_oe()
    );

    // ---- the beam ----
    wire [7:0] dac_sound;
    vec_beam beam (
        .clk(clk), .ce12(ce12), .reset(sys_reset),
        .pa(pa_in), .pb(pb_pins), .zero_n(ca2), .blank_n(cb2),
        .lcd(lcd), .orient(orient), .gain(gain), .thick(thick),
        .dac_sound(dac_sound),
        .px_valid(px_valid), .px_row(px_row), .px_col(px_col), .px_val(px_val),
        .px_thick(px_thick), .pos_x(), .pos_y()
    );

    // ---- sound out: the PSG plus the DAC's sound path, six times its code
    // over four, as the console's mixer does; a constant added ----
    wire signed [12:0] mix = $signed({3'b000, ay_sound}) +
                             ($signed({dac_sound[7], dac_sound}) * 6) + 13'sd1024;
    always @(posedge clk) audio <= {mix[11:0] >= 12'd0 ? mix[11:0] : 12'd0, 4'd0};
endmodule
