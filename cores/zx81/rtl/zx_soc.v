// SPDX-License-Identifier: GPL-3.0-only
// The whole core except the PLLs, the HDMI transmitter and the output
// buffers, which zx81_top.v adds. Everything here is simulated.
//
// clk is the machine's 52 MHz clock; it also serves the Companion, the SD
// card and the SDRAM. pclk is the 74.25 MHz pixel clock.
module zx_soc #(
    parameter integer CLK_HZ       = 52000000,
    parameter         ROM_FILE     = "gen/zx8x.hex",
    parameter         CONFIG_FILE  = "gen/config.hex",
    parameter [2:0]   SD_CLK_DIV   = 3'd1,       // 13 MHz card clock
    parameter integer SETTLE_BITS  = 16,
    parameter integer SDRAM_INIT_US = 200,
    // the automatic LOAD (milliseconds)
    parameter integer AL_RESET_MS   = 40,
    parameter integer AL_SETTLE_MS  = 250,
    parameter integer AL_TIMEOUT_MS = 8000,
    parameter integer AL_PRESS_MS   = 120,
    parameter integer AL_GAP_MS     = 120,
    parameter integer CHANGE_RESET  = 1000000,
    parameter [4:0]   CE_STEP       = 5'd1,      // see zx_machine.sv
    parameter         SIM_SD        = 0
) (
    input  wire        clk,
    input  wire        reset,          // power on / PLL lock

    // FPGA Companion
    input  wire        spi_csn,
    input  wire        spi_sck,
    input  wire        spi_mosi,
    output wire        spi_miso,
    output wire        spi_irqn,

    // SD card
    output wire        sd_clk,
    inout  wire        sd_cmd,
    inout  wire [3:0]  sd_dat,

    // SDRAM
    output wire        sdram_clk,
    output wire        sdram_cke,
    output wire        sdram_cs_n,
    output wire        sdram_ras_n,
    output wire        sdram_cas_n,
    output wire        sdram_wen_n,
    output wire [10:0] sdram_addr,
    output wire [1:0]  sdram_ba,
    output wire [3:0]  sdram_dqm,
    inout  wire [31:0] sdram_dq,

    // video, pixel clock domain
    input  wire        pclk,
    input  wire [10:0] cx,
    input  wire [9:0]  cy,
    input  wire [10:0] frame_width,
    input  wire [9:0]  frame_height,
    output wire [23:0] rgb,
    output wire        hdmi_50hz,

    // sound, held steady around each rising edge of clk_audio
    input  wire        clk_audio,
    output reg  [15:0] audio_left,
    output reg  [15:0] audio_right,

    output wire [5:0]  leds
);
    // ---------------------------------------------------------- Companion
    wire       mcu_sys_strobe, mcu_hid_strobe, mcu_osd_strobe, mcu_sdc_strobe;
    wire       mcu_start;
    wire [7:0] mcu_data, sys_data, hid_data, sdc_data;

    mcu_spi mcu (
        .clk(clk), .reset(reset),
        .spi_io_ss(spi_csn), .spi_io_clk(spi_sck),
        .spi_io_din(spi_mosi), .spi_io_dout(spi_miso),
        .mcu_sys_strobe(mcu_sys_strobe), .mcu_hid_strobe(mcu_hid_strobe),
        .mcu_osd_strobe(mcu_osd_strobe), .mcu_sdc_strobe(mcu_sdc_strobe),
        .mcu_start(mcu_start), .mcu_dout(mcu_data),
        .mcu_sys_din(sys_data), .mcu_hid_din(hid_data),
        .mcu_osd_din(8'h00), .mcu_sdc_din(sdc_data)
    );

    wire       sdc_int;
    wire [7:0] int_ack;
    wire [1:0] mcu_leds;
    wire       config_read, menu_button;

    wire [1:0] cfg_reset, cfg_screen, cfg_speed, cfg_mem, cfg_chr128, cfg_joystick;
    wire       cfg_zx80, cfg_ntsc, cfg_hdmi50, cfg_inverse, cfg_border;
    wire       cfg_lowram, cfg_qs_off, cfg_chroma, cfg_ghosting, cfg_autoload;
    wire       cfg_mono, reload_tape;

    sysctrl_zx81 #(.CONFIG_FILE(CONFIG_FILE)) sysctrl (
        .clk(clk), .reset(reset),
        .data_in_strobe(mcu_sys_strobe), .data_in_start(mcu_start),
        .data_in(mcu_data), .data_out(sys_data),
        .int_out_n(spi_irqn),
        .int_in({4'b0000, sdc_int, 3'b000}), .int_ack(int_ack),
        .buttons({menu_button, 1'b0}),
        .leds(mcu_leds), .config_read(config_read),
        .cfg_reset(cfg_reset), .cfg_zx80(cfg_zx80), .cfg_ntsc(cfg_ntsc),
        .cfg_hdmi50(cfg_hdmi50), .cfg_screen(cfg_screen),
        .cfg_inverse(cfg_inverse), .cfg_border(cfg_border),
        .cfg_speed(cfg_speed), .cfg_mem(cfg_mem), .cfg_lowram(cfg_lowram),
        .cfg_chr128(cfg_chr128), .cfg_qs_off(cfg_qs_off),
        .cfg_chroma(cfg_chroma), .cfg_joystick(cfg_joystick),
        .cfg_ghosting(cfg_ghosting), .cfg_autoload(cfg_autoload),
        .cfg_mono(cfg_mono), .reload_tape(reload_tape)
    );
    assign hdmi_50hz = cfg_hdmi50;

    wire       key_strobe, key_down;
    wire [7:0] key_code;
    wire [4:0] joy;

    hid_zx81 hid (
        .clk(clk), .reset(reset),
        .data_in_strobe(mcu_hid_strobe), .data_in_start(mcu_start),
        .data_in(mcu_data), .data_out(hid_data),
        .key_strobe(key_strobe), .key_code(key_code), .key_down(key_down),
        .joy(joy), .menu_button(menu_button)
    );

    // ---------------------------------------------------------- SD card
    wire [7:0]  image_mounted;
    wire [63:0] image_size;
    wire [7:0]  sd_rstart;
    wire [31:0] sd_rsector;
    wire        sd_rbusy, sd_rdone, sd_outen;
    wire [8:0]  sd_outaddr;
    wire [7:0]  sd_outbyte;

    sd_card #(.CLK_DIV(SD_CLK_DIV), .SIMULATE(SIM_SD)) card (
        .rstn(!reset), .clk(clk),
        .sdclk(sd_clk), .sdcmd(sd_cmd), .sddat(sd_dat),
        .data_strobe(mcu_sdc_strobe), .data_start(mcu_start),
        .data_in(mcu_data), .data_out(sdc_data),
        .irq(sdc_int), .iack(int_ack[3]),
        .image_size(image_size), .image_mounted(image_mounted),
        .rstart(sd_rstart), .wstart(8'd0), .rsector(sd_rsector),
        .rsrc(), .rbusy(sd_rbusy), .rdone(sd_rdone),
        .inbyte(8'd0), .outen(sd_outen), .outaddr(sd_outaddr),
        .outbyte(sd_outbyte)
    );

    // ---------------------------------------------------------- files
    wire        machine_reset, tape_start, tape_done, tape_present, tape_new;
    wire        file_wr, rom_busy, files_busy, tapeloader;
    wire [1:0]  file_target;
    wire [15:0] file_addr;
    wire [7:0]  file_data;

    zx_files #(.SETTLE_BITS(SETTLE_BITS)) files (
        .clk(clk), .reset(reset),
        .image_mounted(image_mounted), .image_size(image_size),
        .sd_rstart(sd_rstart), .sd_rsector(sd_rsector),
        .sd_rbusy(sd_rbusy), .sd_rdone(sd_rdone), .sd_outen(sd_outen),
        .sd_outaddr(sd_outaddr), .sd_outbyte(sd_outbyte),
        .machine_reset(machine_reset), .tape_start(tape_start),
        .chroma(cfg_chroma), .tape_present(tape_present),
        .tape_new(tape_new), .tape_done(tape_done),
        .file_wr(file_wr), .file_target(file_target),
        .file_addr(file_addr), .file_data(file_data),
        .rom_busy(rom_busy), .busy(files_busy)
    );

    // ---------------------------------------------------------- keyboard
    wire [15:0] cpu_addr;
    wire [4:0]  key_data;
    wire        f1_pulse, reset_combo, typing;
    wire [39:0] auto_keys;

    zx_keyboard keyboard (
        .clk(clk), .reset(reset),
        .key_strobe(key_strobe), .key_code(key_code), .key_down(key_down),
        .extra(auto_keys), .extra_only(typing),
        .ghosting(cfg_ghosting), .addr(cpu_addr), .key_data(key_data),
        .f1_pulse(f1_pulse), .reset_combo(reset_combo)
    );

    // ---------------------------------------------------------- automatic LOAD
    wire user_reset = cfg_reset != 2'd0 || reset_combo;
    wire auto_reset, auto_active, m1_fetch, is_zx81;

    zx_autoload #(
        .CLK_HZ(CLK_HZ), .RESET_MS(AL_RESET_MS), .SETTLE_MS(AL_SETTLE_MS),
        .TIMEOUT_MS(AL_TIMEOUT_MS), .PRESS_MS(AL_PRESS_MS), .GAP_MS(AL_GAP_MS)
    ) autoload (
        .clk(clk), .reset(reset),
        .enable(cfg_autoload), .tape_new(tape_new),
        .tape_present(tape_present), .reload(reload_tape),
        .user_reset(user_reset), .busy_reset(machine_reset),
        .m1_fetch(m1_fetch), .addr(cpu_addr), .zx81(is_zx81),
        .reset_req(auto_reset), .keys(auto_keys), .typing(typing),
        .active(auto_active)
    );

    // ---------------------------------------------------------- the machine
    wire       ce_pix, hblank, vblank;
    wire [3:0] video_irgb;
    wire [9:0] psg_l, psg_r;

    zx_machine #(.ROM_FILE(ROM_FILE), .CHANGE_RESET(CHANGE_RESET),
                 .CE_STEP(CE_STEP)) machine (
        .clk_sys(clk),
        .reset_in(reset | user_reset | auto_reset | rom_busy),
        .cfg_zx80(cfg_zx80), .cfg_mem(cfg_mem), .cfg_lowram(cfg_lowram),
        .cfg_chr128(cfg_chr128), .cfg_qs_off(cfg_qs_off),
        .cfg_chroma(cfg_chroma), .cfg_ntsc(cfg_ntsc),
        .cfg_inverse(cfg_inverse), .cfg_black_border(cfg_border),
        .cfg_slow_speed(cfg_speed), .cfg_joystick(cfg_joystick),
        .joy(joy), .qs_toggle(f1_pulse),
        .cpu_addr(cpu_addr), .key_data(key_data),
        .tape_present(tape_present), .tape_start(tape_start),
        .tapeloader(tapeloader), .tape_done(tape_done),
        .file_wr(file_wr), .file_target(file_target),
        .file_addr(file_addr), .file_data(file_data),
        .ce_pix(ce_pix), .video_irgb(video_irgb),
        .hblank(hblank), .vblank(vblank),
        .audio_l(psg_l), .audio_r(psg_r),
        .m1_fetch(m1_fetch), .machine_reset(machine_reset), .is_zx81(is_zx81)
    );

    // ---------------------------------------------------------- picture
    wire        req_toggle, req_new_frame, line_we;
    wire [8:0]  req_line;
    wire [6:0]  line_waddr;
    wire [31:0] line_wdata;
    wire        mem_req, mem_we, mem_ack, mem_rvalid, mem_ready;
    wire [18:0] mem_addr;
    wire [31:0] mem_wdata, mem_rdata;
    wire        frame_done, overrun, osd_enabled;
    wire [9:0]  frame_lines;

    zx_framebuffer framebuffer (
        .clk(clk), .reset(reset),
        .ce_pix(ce_pix), .irgb(video_irgb), .hblank(hblank), .vblank(vblank),
        .req_toggle(req_toggle), .req_line(req_line),
        .req_new_frame(req_new_frame),
        .line_we(line_we), .line_waddr(line_waddr), .line_wdata(line_wdata),
        .mem_req(mem_req), .mem_we(mem_we), .mem_addr(mem_addr),
        .mem_wdata(mem_wdata), .mem_ack(mem_ack), .mem_rdata(mem_rdata),
        .mem_rvalid(mem_rvalid), .mem_ready(mem_ready),
        .frame_done(frame_done), .frame_lines(frame_lines), .overrun(overrun)
    );

    sdram32 #(.CLK_HZ(CLK_HZ), .INIT_US(SDRAM_INIT_US)) sdram (
        .clk(clk), .reset(reset),
        .sd_clk(sdram_clk), .sd_cke(sdram_cke), .sd_cs_n(sdram_cs_n),
        .sd_ras_n(sdram_ras_n), .sd_cas_n(sdram_cas_n),
        .sd_wen_n(sdram_wen_n), .sd_addr(sdram_addr), .sd_ba(sdram_ba),
        .sd_dqm(sdram_dqm), .sd_dq(sdram_dq),
        .req(mem_req), .we(mem_we), .addr(mem_addr), .wdata(mem_wdata),
        .ack(mem_ack), .rdata(mem_rdata), .rvalid(mem_rvalid),
        .ready(mem_ready)
    );

    zx_video_out video_out (
        .pclk(pclk), .cx(cx), .cy(cy),
        .frame_width(frame_width), .frame_height(frame_height),
        .screen(cfg_screen), .ntsc(cfg_ntsc),
        .req_toggle(req_toggle), .req_line(req_line),
        .req_new_frame(req_new_frame),
        .clk(clk), .line_we(line_we), .line_waddr(line_waddr),
        .line_wdata(line_wdata),
        .reset(reset), .osd_strobe(mcu_osd_strobe), .mcu_start(mcu_start),
        .mcu_data(mcu_data), .osd_enabled(osd_enabled),
        .rgb(rgb)
    );

    // ---------------------------------------------------------- sound
    // The AY's outputs are unsigned; half scale keeps them in the positive
    // half of a signed sample. Changed on the falling edge of the audio clock.
    reg [2:0] aclk_sync;
    wire [10:0] mono = {1'b0, psg_l} + {1'b0, psg_r};
    always @(posedge clk) begin
        aclk_sync <= {aclk_sync[1:0], clk_audio};
        if (aclk_sync[2] && !aclk_sync[1]) begin
            audio_left  <= cfg_mono ? {1'b0, mono, 4'b0000} : {1'b0, psg_l, 5'b00000};
            audio_right <= cfg_mono ? {1'b0, mono, 4'b0000} : {1'b0, psg_r, 5'b00000};
        end
    end

    // ---------------------------------------------------------- LEDs
    reg [25:0] beat = 26'd0;
    always @(posedge clk) beat <= beat + 26'd1;
    // 0 heartbeat, 1 config read by the Companion, 2 tape being read,
    // 3 machine in reset, 4 automatic LOAD, 5 picture word lost
    assign leds = {overrun, auto_active, machine_reset,
                   files_busy | tapeloader, config_read, beat[25]};
endmodule
