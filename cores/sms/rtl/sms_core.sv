// The console itself: SMS_MiSTer's system (as converted to Verilog for
// SMSTang), its raster counter and its 8 KB work RAM. Written for this
// project following the Nano 20K SMSTang fork's sms_nano_core.sv.
//
// pad bits: 0 right, 1 left, 2 down, 3 up, 4 button 1, 5 button 2,
//           6 pause (Master System) / start (Game Gear)
module sms_core (
    input  wire        clk,
    input  wire        run,            // low: in reset
    input  wire        ce_cpu,
    input  wire        ce_vdp,
    input  wire        ce_pix,
    input  wire        ce_sp,

    input  wire        gg,
    input  wire        japan,
    input  wire        fm,
    input  wire [6:0]  pad1,
    input  wire [6:0]  pad2,

    output wire        rom_rd,
    output wire [21:0] rom_addr,
    input  wire [7:0]  rom_data,
    output wire        save_rd,
    output wire        save_we,
    output wire [14:0] save_addr,
    output wire [7:0]  save_din,
    input  wire [7:0]  save_dout,
    input  wire        cpu_wait_n,

    output wire [8:0]  x,
    output wire [8:0]  y,
    output wire [8:0]  height,         // visible lines: 144, 192, 224 or 240
    output wire [7:0]  gg_top,         // first Game Gear line
    output wire [11:0] color,          // {blue, green, red}
    output wire [15:0] audio_l,
    output wire [15:0] audio_r
);
    wire [13:0] ram_addr;
    wire [7:0]  ram_data, ram_q;
    wire        ram_we, th1, th2, mask_column, smode_m1, smode_m3;

    assign gg_top = smode_m1 ? 8'd40 : 8'd24;
    assign height = gg ? 9'd144 : smode_m1 ? 9'd224 : smode_m3 ? 9'd240 : 9'd192;

    sms_nano_raster raster (
        .clk(clk), .resetn(run), .ce_pix(ce_pix), .pal(1'b0),
        .border(1'b0), .ggres(1'b0), .mask_column(mask_column), .cut_mask(1'b0),
        .smode_M1(smode_m1), .smode_M3(smode_m3), .x(x), .y(y),
        .hsync(), .vsync(), .hblank(), .vblank()
    );

    // the console's 8 KB of work RAM
    spram #(.widthad_a(13)) work_ram (
        .clock(clk), .address(ram_addr[12:0]), .wren(ram_we),
        .data(ram_data), .q(ram_q)
    );

    system #(.MAX_SPPL(7), .SMS_ONLY(1)) sms (
        .clk_sys(clk), .ce_cpu(ce_cpu), .ce_vdp(ce_vdp), .ce_pix(ce_pix),
        .ce_sp(ce_sp), .turbo(1'b0), .gg(gg), .ggres(gg), .systeme(1'b0),
        .bios_en(1'b0),
        .GG_EN(1'b0), .GG_CODE(129'b0), .GG_RESET(!run), .GG_AVAIL(),
        .RESET_n(run), .cart_wait_n(cpu_wait_n), .nvram_rd(save_rd),
        .debug_wait_stall(), .debug_wait_t2_sample(), .debug_wait_m1(),
        .debug_wait_mem(), .debug_wait_io(), .debug_MCycle(), .debug_TState(),
        .debug_M1_n(),
        .rom_rd(rom_rd), .rom_a(rom_addr), .rom_do(rom_data),
        .j1_up(!pad1[3]), .j1_down(!pad1[2]),
        .j1_left(!pad1[1]), .j1_right(!pad1[0]),
        .j1_tl(!pad1[4]), .j1_tr(!pad1[5]), .j1_th(th1),
        .j1_start(1'b1), .j1_coin(1'b1), .j1_a3(1'b1),
        .j2_up(!pad2[3]), .j2_down(!pad2[2]),
        .j2_left(!pad2[1]), .j2_right(!pad2[0]),
        .j2_tl(!pad2[4]), .j2_tr(!pad2[5]), .j2_th(th2),
        .j2_start(1'b1), .j2_coin(1'b1), .j2_a3(1'b1),
        // Pause (NMI) on the Master System, the Start button on the Game Gear
        .pause(!(pad1[6] || (!gg && pad2[6]))),
        .j1_tr_out(), .j1_th_out(th1), .j2_tr_out(), .j2_th_out(th2),
        .E0Type(2'b0), .E1Use(1'b0), .E2Use(1'b0),
        .E0(8'hff), .F2(8'hff), .F3(8'hff),
        .has_paddle(1'b0), .has_pedal(1'b0),
        .paddle(8'b0), .paddle2(8'b0), .pedal(8'b0),
        .x(x), .y(y), .color(color), .palettemode(1'b0),
        .mask_column(mask_column), .black_column(1'b0),
        .smode_M1(smode_m1), .smode_M2(), .smode_M3(smode_m3), .ysj_quirk(1'b0),
        .pal(1'b0), .region(japan), .mapper_lock(1'b0),
        .vdp_enables(2'b0), .psg_enables(2'b0),
        .audioL(audio_l), .audioR(audio_r), .fm_ena(fm && !gg),
        .dbr(1'b0), .sp64(1'b0),
        .ram_a(ram_addr), .ram_d(ram_data), .ram_we(ram_we), .ram_q(ram_q),
        .nvram_a(save_addr), .nvram_d(save_din), .nvram_we(save_we),
        .nvram_q(save_dout),
        .encrypt(2'b0), .key_a(), .key_d(8'b0),
        .ROMCL(clk), .ROMAD(25'b0), .ROMDT(8'b0), .ROMEN(1'b0)
    );
endmodule
