#!/usr/bin/env python3
"""Makes the patched copies of upstream files in rtl/ (and patches/*.diff).
Every replacement must match exactly once, else this fails loudly.
Upstream (RetroSilicon/MSXnano standalone 38eb7cd) stays unchanged in upstream/."""
import difflib, pathlib, sys
sys.dont_write_bytecode = True
import sdram_cmd
root = pathlib.Path(__file__).resolve().parent.parent
up = root / "upstream" / "fpga"

def patch(src, dst, edits, pre=None):
    t = (up / src).read_text()
    if pre: t = pre(t)
    for old, new in edits:
        if t.count(old) != 1:
            sys.exit(f"{src}: expected exactly one match ({t.count(old)}) for:\n{old[:120]}")
        t = t.replace(old, new)
    (root / "rtl" / dst).write_text(t)
    d = difflib.unified_diff((up / src).read_text().splitlines(True), t.splitlines(True), f"a/{src}", f"b/{dst}")
    (root / "patches" / (dst + ".diff")).write_text("".join(d))

# ---------------------------------------------------------------- VDP + HDMI
patch("tn_vdp_v3_v9958/src/v9958_top.v", "v9958_top.v", [
 ("    output VideoDHClk,\n    output VideoDLClk\n",
  "    output VideoDHClk,\n    output VideoDLClk,\n\n"
  "    // the Companion's overlay bytes (same clock as clk)\n"
  "    input        osd_strobe,\n    input        osd_start,\n    input  [7:0] osd_data,\n    output       osd_status\n"),
 ("    assign dvi_r = (scanlin && cy[0]) ? { 1'b0, VideoR,   1'b0 } : {VideoR,   2'b0 };\n"
  "    assign dvi_g = (scanlin && cy[0]) ? { 1'b0, VideoG,   1'b0 } : {VideoG,   2'b0 };\n"
  "    assign dvi_b = (scanlin && cy[0]) ? { 1'b0, VideoB,   1'b0 } : {VideoB,   2'b0 };\n",
  """    // The overlay centres itself on the two sync pulses it is given: they are
    // placed so that its window lands in the middle of the 720 x 480 (576)
    // picture (frame 858 x 525, PAL 864 x 625; the picture starts at cx = cy = 0).
    wire [10:0] osd_fw = pal_mode ? 11'd864 : 11'd858;
    wire [9:0]  osd_fh = pal_mode ? 10'd625 : 10'd525;
    wire [10:0] osd_hs0 = (osd_fw >> 1) + 11'd360;
    wire [9:0]  osd_vs0 = (osd_fh >> 1) + (pal_mode ? 10'd288 : 10'd240);
    wire osd_hs = (cx >= osd_hs0) && (cx < osd_hs0 + 11'd40);
    wire osd_vs = !((cy >= osd_vs0) && (cy < osd_vs0 + 10'd5));
    wire [5:0] osd_r, osd_g, osd_b;
    osd_u8g2 osd (
        .clk(clk_w), .reset(reset_w),
        .data_in_strobe(osd_strobe), .data_in_start(osd_start), .data_in(osd_data),
        .hs(osd_hs), .vs(osd_vs),
        .r_in(VideoR), .g_in(VideoG), .b_in(VideoB),
        .r_out(osd_r), .g_out(osd_g), .b_out(osd_b), .osd_status(osd_status)
    );
    assign dvi_r = (scanlin && cy[0]) ? { 1'b0, osd_r,   1'b0 } : {osd_r,   2'b0 };
    assign dvi_g = (scanlin && cy[0]) ? { 1'b0, osd_g,   1'b0 } : {osd_g,   2'b0 };
    assign dvi_b = (scanlin && cy[0]) ? { 1'b0, osd_b,   1'b0 } : {osd_b,   2'b0 };
"""),
 # audio crossing: the word that the HDMI logic takes at the rising edge of the audio
 # clock now changes only at its falling edge, half a sample period earlier
 ("""    wire clk_audio;
    CLOCK_DIV #(
""", """    wire clk_audio;
    wire clk_audio_fall;
    CLOCK_DIV #(
"""),
 ("""        .clk_src(clk_w),
        .clk_div(clk_audio)
    );
""", """        .clk_src(clk_w),
        .clk_div(clk_audio),
        .clk_fall(clk_audio_fall)
    );
"""),
 ("""    always @(posedge clk_w) begin       // crossing clock domain
        audio_sample_word0[0] <= sample_w;
        audio_sample_word[0] <= audio_sample_word0[0];
        audio_sample_word0[1] <= sample_w;
        audio_sample_word[1] <= audio_sample_word0[1];
    end
""", """    always @(posedge clk_w) begin       // crossing clock domain
        audio_sample_word0[0] <= sample_w;
        audio_sample_word0[1] <= sample_w;
        if (clk_audio_fall) begin       // msx port: held still around the rising edge (msx.sdc)
            audio_sample_word[0] <= audio_sample_word0[0];
            audio_sample_word[1] <= audio_sample_word0[1];
        end
    end
"""),
 # the serialisers' reset: only the pixel PLL's lock. Upstream also reset them with the
 # machine reset and with s1_n (a register that is constant after the first clock), timed
 # paths into the 135 MHz serialisers' asynchronous reset that failed by up to 2.6 ns.
 # Neither is needed there: the HDMI encoder keeps the machine reset, and the PLL cannot
 # be locked before s1_n has released its reset.
 ("serializer(.clk_pixel(clk_w), .clk_pixel_x5(clk_135_w), .reset(reset_w),",
  "serializer(.clk_pixel(clk_w), .clk_pixel_x5(clk_135_w), .reset(~clk_135_lock_w),"),
])

# ---------------------------------------------------------------- audio clock divider
# The divided clock leaves through its own register: upstream's toggle flip-flop fed both
# its own D input and the audio clock net, so the timing analyser saw the clock used as
# data (the one hold violation left in the third build).
patch("tn_vdp_v3_v9958/src/clockdiv.v", "clockdiv.v", [
 ("""    input clk_src,
    output clk_div
""", """    input clk_src,
    output clk_div,
    output clk_fall          // msx port: high for one clk_src cycle just before clk_div falls
"""),
 ("""logic clkd;

always_ff@(posedge clk_src)
begin
""", """logic clkd;
logic clk_out;               // msx port: the register that drives the clock leaving here
logic fall_r;

always_ff@(posedge clk_src)
begin
    clk_out <= clkd;
    fall_r <= 1'b0;
"""),
 ("clkd <= ~clkd;", "clkd <= ~clkd;\n            fall_r <= clkd;"),
 ("""assign clk_div = clkd;
""", """assign clk_div = clk_out;
assign clk_fall = fall_r;
"""),
])

# ---------------------------------------------------------------- PSG envelope
# Upstream loads the envelope asynchronously with a value that depends on register 13.
# Gowin builds that with combinational loops (AG0100) that cannot be timed. env_reset and
# register 13 are registers on the same clock, so the load is made synchronous: the same
# values, up to one 37 ns cycle later.
patch("PSG_YM2149/YM2149.vhdl", "YM2149.vhdl", [
 ("  p_envelope_shape       : process(env_reset, CLK, reg)\n",
  "  p_envelope_shape       : process(CLK)\n"),
 ("""    if (env_reset = '1') then
      -- load initial state""", """    if rising_edge(CLK) then            -- msx port: synchronous load (was asynchronous)
    if (env_reset = '1') then
      -- load initial state"""),
 ("""      env_hold <= '0';

    elsif rising_edge(CLK) then
""", """      env_hold <= '0';

    else
"""),
 ("""    end if;
  end process;

  p_chan_mixer""", """    end if;
    end if;
  end process;

  p_chan_mixer"""),
])

# ---------------------------------------------------------------- SDRAM
# The pin side rebuilt as ../pce does it: chip clock = memory clock inverted through the
# pin's output DDR cell, every command, address, mask, data and output enable register
# alone behind its pad (so that Gowin puts it in the I/O cell), and one registered read
# sample. The command sequence and the edge at which the CPU and the VDP get their data
# are unchanged.
def pre_mem(t):
    # the data register and the two read latches are replaced as whole blocks
    a = t.index("    always @ ( posedge clk_108m ) begin\n        if( ff_sdr_seq == 3'b010 ) begin\n")
    b = t.index("    //-- Data read latch for CPU")
    t = t[:a] + open(root / "tools" / "sdram_dq_out.v").read() + t[b:]
    a = t.index("    //-- Data read latch for CPU")
    mid = t.index("    reg ff_sdr_seq_5;", a)
    keep_a = t.index("    always @ ( posedge clk_108m ) begin\n        if( ff_sdr_seq_5 == 1 || ff_sdr_seq_6 == 1 ) begin", mid)
    b = t.index("    //SDRAM controller state")
    t = t[:keep_a] + open(root / "tools" / "sdram_dq_in.v").read() + t[b:]
    return sdram_cmd.rewrite(t, one)

def one(t, old, new):
    if t.count(old) != 1:
        sys.exit(f"src/memory.v: expected exactly one match ({t.count(old)}) for:\n{old[:120]}")
    return t.replace(old, new)

patch("src/memory.v", "memory.v", [
 ("""    assign O_sdram_clk = clk_108m;
""", """    // msx port: the chip's clock is clk_108m inverted (D0 goes out while the clock is
    // high, D1 while it is low): the chip samples half a cycle after the edge that
    // launches command, address and data, which leave through the same kind of cell.
    ODDR sdram_clk_oddr (
        .Q0  (O_sdram_clk),
        .Q1  (),
        .D0  (1'b0),
        .D1  (1'b1),
        .TX  (1'b0),
        .CLK (clk_108m)
    );
    // one output and one enable register per data pin (kept apart, so that each sits in
    // its I/O cell); dq_oen = 1 means not driving. dq_in: the only read sample.
    reg [31:0] dq_out /* synthesis syn_preserve = 1 */;
    reg [31:0] dq_oen /* synthesis syn_preserve = 1 */;
    reg [31:0] dq_in  /* synthesis syn_preserve = 1 */;
    always @ (posedge clk_108m) dq_in <= IO_sdram_dq;
"""),
 ("""    assign IO_sdram_dq = SdrDat;
""", """    genvar dqi;
    generate
        for (dqi = 0; dqi < 32; dqi = dqi + 1) begin : dq_pad
            assign IO_sdram_dq[dqi] = dq_oen[dqi] ? 1'bz : dq_out[dqi];
        end
    endgenerate
"""),
 ("""    reg  [31:0] SdrDat;
""", ""),
], pre=pre_mem)


# ---------------------------------------------------------------- top
HEADER = open(root / "tools" / "top_header.v").read()
def pre_top(t):
    a = t.index("module top"); b = t.index("initial begin")
    t = t[:a] + HEADER + t[b:]
    # --- the SD reader becomes the Companion's mounted image
    a = t.index("    sd_reader #(")
    b = t.index("assign sd_dat3 = 1;")
    b = t.index("\n", b) + 1
    t = t[:a] + open(root / "tools" / "sd_adapter.v").read() + t[b:]
    # --- the Companion
    a = t.index("wire [127:0] keyboard;\nfpga_companion fpga_companion_inst")
    b = t.index("usb_keyboard_msx usb_keyboard_msx")
    t = t[:a] + open(root / "tools" / "companion_inst.v").read() + "\n" + open(root / "tools" / "cart_inst.v").read() + t[b:]
    return t

COMPANION_OLD_A = t_a = None
patch("top.v", "msx_top.v", [
 # EX3638: these were used before their declaration (Gowin makes a 1 bit net first):
 # the declarations moved to the header (VrmDbi2 and megaram_addr are vectors)
 ("    wire ex_bus_clk_3m6;\n", ""),
 ("    wire clk_27m;\n", ""),
 ("    wire clock_locked;\n", ""),
 ("    wire ex_bus_reset_n;\n", ""),
 ("    wire vdp_int;\n", ""),
 ("reg [15:0] VrmDbi2;\n", ""),
 ("    wire megaram_req;\n    wire megaram_wrt;\n    wire [20:0] megaram_addr;\n", ""),
 ("    reg config_update;\n    wire config_enable_scanlines;\n", "    reg config_update;\n"),
 ("    reg flash_wait_n;\n", ""),
 # reset: the button and the Companion's R
 ("assign ex_bus_reset_n = ~s1 && clock_locked;",
  "// registered: a timed, single-clock reset (the unregistered form was timed as a path from a\n"
  "    // falling 'clock' ex_bus_reset_n into the HDMI logic and failed by 6.6 ns)\n"
  "    reg ex_bus_reset_ff = 1'b0;\n    reg s1_ff = 1'b0;\n"
  "    always @(posedge clk_27m) begin s1_ff <= s1; ex_bus_reset_ff <= ~s1_ff && clock_locked && ~cfg_machine_reset; end\n"
  "    assign ex_bus_reset_n = ex_bus_reset_ff;"),
 # leds
 ("    assign led[5:0] = keyboard_data[5:0];\n", "    assign led = ~{4'b0000, comp_leds};\n"),
 # no debug UART
 ("   msx2p_debug debug (", "   /* msx2p_debug removed (uart_tx pin not used) \n   msx2p_debug debug ("),
 ("       .boot_ok( )\n   );\n", "       .boot_ok( )\n   ); */\n"),
 ("        .pulse_in(s2),", "        .pulse_in(1'b0),"),
 # volume
 ("        .audio_sample   (audio_sample),", "        .audio_sample   (audio_vol),"),
 # vdp overlay
 ("        .VideoDLClk(VideoDLClk),\n\n        .tmds_clk_p",
  "        .VideoDLClk(VideoDLClk),\n\n        .osd_strobe(osd_strobe), .osd_start(osd_start), .osd_data(osd_data), .osd_status(osd_status),\n\n        .tmds_clk_p"),
 # joystick on the PSG's port A (reg 14), selected by reg 15 bit 6
 ("wire psg_req_r;\nassign psg_req_r = (bus_addr[7:0] == 8'hA2 && bus_iorq_n == 0 && bus_m1_n == 1 && bus_rd_n == 0) ? 1 : 0;\n",
  open(root / "tools" / "psg_joy.v").read()),
 ("                (psg_req_r == 1) ? 8'b11111111 :", "                (psg_req_r == 1) ? psg_joy_data :"),
 # settings come from the Companion, not from the program inside the MSX
 ("""    always @ (posedge clk_27m) begin
        if (config_update == 1) begin
            config1_ff <= config1_temp_ff;
            config2_ff <= config2_temp_ff;
        end
        if (ocm_update == 1) begin
            config1_ff[7:6] <= 2'b10;
            config1_ff[1] <= 1;
            ocm_slot2_prev <= { iSlt2_linear, Slot2Mode };
        end
    end
""",
  """    // bits of config1: 0 mapper, 1 MegaRAM, 2 no ghost SCC when 1, 3 scanlines,
    // 5:4 mapper slot, 7:6 MegaRAM slot (3 = slot 3-0, 1, 2)
    // with a cartridge the MegaRAM is its ROM, in slot 1, and the mapper RAM may not be there
    wire [1:0] cfg_mapper_slot  = (cfg_mapper == 2'd0 || (cart_present && cfg_mapper == 2'd1)) ? 2'b11 : cfg_mapper;
    wire [1:0] cfg_mega_slot    = cart_present ? 2'b01 : (cfg_mega == 2'd0) ? 2'b11 : cfg_mega;
    always @ (posedge clk_27m) begin
        config1_ff <= { cfg_mega_slot, cfg_mapper_slot, cfg_scan, 1'b0, 1'b1, 1'b1 };
        config2_ff <= 8'h07;
        ocm_slot2_prev <= { iSlt2_linear, Slot2Mode };
    end
"""),
 # the processor's read data: the selections that came straight from RD and IORQ (which
 # change at the falling edge of clk_54m) went through eight levels of logic in the half
 # cycle left, the build's thinnest path (0.1 ns) and with the cartridge logic added not met.
 # They are now registered first; the data register follows one clk_54m cycle (18.5 ns) later
 # than upstream's, long before the processor takes it (its read cycles are some hundred ns).
 ("""    always @ (posedge clk_54m) begin
        cpu_din <= 
                (mapper_port_read==1) ? mapper_read_data :
                (psg_req_r == 1) ? psg_joy_data :
                (ppi_portb_req_r == 1) ? keyboard_data :
                `ifdef ENABLE_V9958
                     ( vdp_csr_n == 0) ? vdp_dout :
                `endif
                `ifdef ENABLE_MAPPER
                     ( mapper_read == 1) ? mapper_dout :
                `endif
""", """    reg sel_mapper_port, sel_psg, sel_keys, sel_vdp, sel_mapper, sel_sd, sel_sram, sel_megaram;
    reg sel_config, sel_swio, sel_rtc, sel_ppi;
    always @ (posedge clk_54m) begin
        sel_mapper_port <= mapper_port_read;
        sel_psg <= psg_req_r;
        sel_keys <= ppi_portb_req_r;
        sel_vdp <= ~vdp_csr_n;
        sel_mapper <= mapper_read;
        sel_sd <= sd_busreq_w;
        sel_sram <= sram_busreq_w;
        sel_megaram <= megaram_req;
        sel_config <= config_req == 1 && config_ok == 1;
        sel_swio <= config_req == 1 && config_ok == 0;
        sel_rtc <= rtc_req_r;
        sel_ppi <= ppi_req_r;
    end
    always @ (posedge clk_54m) begin
        cpu_din <= 
                (sel_mapper_port) ? mapper_read_data :
                (sel_psg) ? psg_joy_data :
                (sel_keys) ? keyboard_data :
                `ifdef ENABLE_V9958
                     ( sel_vdp ) ? vdp_dout :
                `endif
                `ifdef ENABLE_MAPPER
                     ( sel_mapper ) ? mapper_dout :
                `endif
"""),
 ("""                     ( sd_busreq_w == 1) ? sd_cd_w :
                     ( sram_busreq_w == 1) ? sram_cd_w :""", """                     ( sel_sd ) ? sd_cd_w :
                     ( sel_sram ) ? sram_cd_w :"""),
 ("""                     ( megaram_req == 1 ) ? megaram_dout:""", """                     ( sel_megaram ) ? megaram_dout:"""),
 ("""                     ( config_req == 1 && config_ok == 1) ? config_dout :
                     ( config_req == 1 && config_ok == 0) ? swio_dout :""", """                     ( sel_config ) ? config_dout :
                     ( sel_swio ) ? swio_dout :"""),
 ("""                     ( rtc_req_r == 1 ) ? rtc_dout :""", """                     ( sel_rtc ) ? rtc_dout :"""),
 ("""                     ( ppi_req_r == 1 ) ? ppi_port_a :""", """                     ( sel_ppi ) ? ppi_port_a :"""),
 # the disk: with no image nothing would ever answer a sector request, and the Nextor driver
 # then waits for many seconds, again and again: such a command is dropped (and one that is
 # waiting is dropped when the disk is ejected)
 ("            if (sd_done_w) begin\n                ff_sd_rstart <= '0;",
  "            if (sd_done_w || !sd_mounted_w) begin\n                ff_sd_rstart <= '0;"),
 ("                            ff_sd_rstart <= ff_sd_rstart | cpu_dout[0];\n"
  "                            ff_sd_wstart <= ff_sd_wstart | cpu_dout[1];\n",
  "                            ff_sd_rstart <= ff_sd_rstart | (cpu_dout[0] & sd_mounted_w);\n"
  "                            ff_sd_wstart <= ff_sd_wstart | (cpu_dout[1] & sd_mounted_w);\n"),
 # disk writes: sd_card (unlike upstream's sd_reader) does not raise outen while it writes,
 # it only moves the address of a clocked RAM: read the buffer for as long as the write runs
 ("        .rden_b(ff_sd_wstart && sd_outen_w),", "        .rden_b(ff_sd_wstart),"),
 # Nextor ROM in flash at 0x500000 (not 0x100000: that is the Atari ST TOS)
 ("megarom_addr = { 8'b00001000, megarom_page, bus_addr[13:0] };",
  "megarom_addr = { 8'b00101000, megarom_page, bus_addr[13:0] };"),
 ("ff_flash_addr <= 24'h100000;", "ff_flash_addr <= 24'h500000;"),
 # the slot settings were latches gated by the reset (Gowin then treats the reset net as a
 # clock); now flip-flops that follow while the machine is in reset
 ("""    always_latch begin
        if (~bus_reset_n) begin
""", """    always @ (posedge clk_27m) begin     // msx port: was always_latch
        if (~bus_reset_n || ld_busy) begin  // and while a cartridge is loading
"""),
 # a cartridge takes the disk system's place: no disk ROM and no disk registers
 ("            config_enable_sdcard <= config2_ff[0];\n",
  "            config_enable_sdcard <= config2_ff[0] && !cart_present;\n"),
 # ---------------- the cartridge
 # the processor starts when the loader has finished
 (".RESET_n   (bus_reset_n & reset3_n),", ".RESET_n   (bus_reset_n & reset3_n & ~ld_busy),"),
 # the loader writes through the MegaRAM's memory port and asks for refresh
 ("""    .mapper_din(cpu_dout),
""", """    .mapper_din(ld_busy ? ld_data : cpu_dout),
"""),
 ("""    .megaram_req(megaram_req),
    .megaram_write(megaram_wrt),
""", """    .megaram_req(megaram_req | ld_wr),
    .megaram_write(megaram_wrt | ld_wr),
"""),
 ("""    .megaram_addr(megaram_addr),
    .vram_din(VrmDbo),
""", """    .megaram_addr(ld_busy ? ld_addr : megaram_addr),
    .vram_din(VrmDbo),
"""),
 ("""    .bus_rfsh_n(bus_rfsh_n),

    .mapper_dout(mapper_dout),""", """    .bus_rfsh_n(bus_rfsh_n & ~ld_rfsh),

    .mapper_dout(mapper_dout),"""),
 # mapper of the cartridge in place of the one the MSX program may set
 ("    assign map_sel = Slot2Mode;\n    assign map_linear = iSlt2_linear;\n",
  "    assign map_sel = !cart_present ? Slot2Mode : (cart_kind == 3'd3) ? 2'b01 : (cart_kind == 3'd4) ? 2'b11 : 2'b00;\n"
  "    assign map_linear = cart_present ? 1'b0 : iSlt2_linear;\n"),
 ("""    megaram_scc megaram1 (
        .clk_27m (clk_54m),
        .bus_reset_n (bus_reset_n),
""", """    megaram_scc megaram1 (
        .clk_27m (clk_54m),
        .bus_reset_n (bus_reset_n & ~ld_busy),
        .cart (cart_present),
        .kind (cart_kind),
        .mask (cart_mask),
        .bus_mreq_n (bus_mreq_n),
"""),
 # no sound chip behind a cartridge that has none
 ("config_enable_megaram12 == 1 && scc_sound_disable == 0 && scc_enable == 1",
  "config_enable_megaram12 == 1 && scc_sound_disable == 0 && !cart_no_scc && scc_enable == 1"),
 # the disk buffer is lent to the loader
 ("        .rden_a(bus_clk_3m6_27 && sram_cs_w && ~bus_rd_n),\n        .address_a(bus_addr[8:0]),",
  "        .rden_a(ld_busy || (bus_clk_3m6_27 && sram_cs_w && ~bus_rd_n)),\n        .address_a(ld_busy ? ld_baddr : bus_addr[8:0]),"),
 ("        .wren_b(ff_sd_rstart && sd_outen_w),", "        .wren_b((ff_sd_rstart || ld_sd_rd) && sd_outen_w),"),
], pre=pre_top)


# ---------------------------------------------------------------- MegaRAM: cartridge mappers
# With a cartridge loaded (cart = 1) upstream's MegaRAM is its ROM: never writable (the mode
# registers cannot be set), bank numbers cut to the file's size, upstream's Konami SCC,
# ASCII 8 and ASCII 16 decoders, and three more: plain Konami, none, and Irem's Super Lode
# Runner. Without a cartridge it behaves as upstream's. The SCC enable is now a flag set
# with bank register 2 (it compared that register with 3Fh, which a bank mask would defeat).
patch("src/megaram.v", "megaram.v", [
 ("""    input wire map_linear,
""", """    input wire map_linear,
    input wire cart,                 // msx port: a cartridge file is loaded
    input wire [2:0] kind,           // 1 Konami, 2 Konami SCC, 3 ASCII8, 4 ASCII16,
                                     // 5 Super Lode Runner, 6 none (rtl/cart_loader.v)
    input wire [7:0] mask,           // bank number mask, FFh without a cartridge
    input wire bus_mreq_n,
"""),
 ("""	//`default_nettype none
""", """	//`default_nettype none

    reg [7:0] megaram_reg0;
    reg [7:0] megaram_reg1;
    reg [7:0] megaram_reg2;
    reg [7:0] megaram_reg3;
    reg megaram_reg_H;
    reg megaram_reg_L;
    reg [7:0] megaram_mode_a;
    reg [7:0] megaram_mode_b;
    reg scc_on;                      // bank register 2 was last written with 3Fh
"""),
 ("megaram_reg2[5:0] == 6'b111111  ) ? 1 : 0;", "scc_on == 1  ) ? 1 : 0;"),
 # Super Lode Runner answers at 8000h only: its banks begin with a header, which the BIOS
 # would also find at 4000h, and the game then never starts (tried in MAME)
 ("assign megaram_req = ( megaram_sel_memory == 1 ) ? scc_req : 0;",
  "assign megaram_req = ( megaram_sel_memory == 1 && !(cart && kind == 3'd5 && bus_addr[15:14] != 2'b10) ) ? scc_req : 0;"),
 # the registers declared before their first use (upstream declares them further down)
 ("""    reg [7:0] megaram_reg0;
    reg [7:0] megaram_reg1;
    reg [7:0] megaram_reg2;
    reg [7:0] megaram_reg3;
    reg megaram_reg_H;
    reg megaram_reg_L;
    reg [7:0] megaram_mode_a;
    reg [7:0] megaram_mode_b;

    always @( posedge clk_27m ) begin
""", """    wire is_konami = cart && kind == 3'd1;
    wire is_none   = cart && (kind == 3'd5 || kind == 3'd6 || kind == 3'd0);
    wire is_ascii8 = cart && kind == 3'd3;
    wire is_ascii16 = cart && kind == 3'd4;
    wire is_slr    = cart && kind == 3'd5;
    wire [7:0] bank = cpu_dout & mask;
    wire [7:0] bank16 = (cart ? { cpu_dout[6:0], 1'b0 } : { cpu_dout[7], cpu_dout[5:0], 1'b0 }) & mask;
    wire [7:0] bank16h = (cart ? { cpu_dout[6:0], 1'b1 } : { cpu_dout[7], cpu_dout[5:0], 1'b1 }) & mask;
    // the registers at reset, as each cartridge type starts
    wire [7:0] init0 = is_slr ? (8'd2 & mask) : 8'd0;
    wire [7:0] init1 = (is_ascii8 ? 8'd0 : is_slr ? 8'd3 : 8'd1) & mask;
    wire [7:0] init2 = ((is_ascii8 || is_ascii16 || is_slr) ? 8'd0 : 8'd2) & mask;
    wire [7:0] init3 = (is_ascii8 ? 8'd0 : (is_ascii16 || is_slr) ? 8'd1 : 8'd3) & mask;
    // Super Lode Runner: a write to address 0, in whatever slot, selects 16 KB at 8000h
    reg slr_zero;
    always @( posedge clk_27m ) slr_zero <= is_slr && bus_addr == 16'h0000;
    wire slr_wr = slr_zero && bus_mreq_n == 0 && bus_wr_n == 0;

    always @( posedge clk_27m ) begin
"""),
 ("""            megaram_reg0	<= 8'h00;
            megaram_reg1	<= 8'h01;
            megaram_reg2	<= 8'h02;
            megaram_reg3	<= 8'h03;
""", """            megaram_reg0	<= init0;
            megaram_reg1	<= init1;
            megaram_reg2	<= init2;
            megaram_reg3	<= init3;
            scc_on          <= 1'b0;
"""),
 ("""        else if (scc_wrt == 1) begin
            if (map_sel[0] == 0) begin
""", """        else if (slr_wr == 1) begin
            megaram_reg2 <= bank16;
            megaram_reg3 <= bank16h;
        end
        else if (scc_wrt == 1) begin
            if (is_konami) begin
                case (bus_addr[15:13])
                    3'b011: megaram_reg1 <= bank;
                    3'b100: megaram_reg2 <= bank;
                    3'b101: megaram_reg3 <= bank;
                    default: ;
                endcase
            end
            else if (is_none) begin
            end
            else if (map_sel[0] == 0) begin
"""),
 ("""                            megaram_reg0 <= cpu_dout;
                        end
                    end
                    //Mapped I/O port access on 7000-77FFh ... Bank register write
                    5'b01110: begin""", """                            megaram_reg0 <= bank;
                        end
                    end
                    //Mapped I/O port access on 7000-77FFh ... Bank register write
                    5'b01110: begin"""),
 ("""                            megaram_reg1 <= cpu_dout;
                        end
                    end
                    //Mapped I/O port access on 9000-97FFh""", """                            megaram_reg1 <= bank;
                        end
                    end
                    //Mapped I/O port access on 9000-97FFh"""),
 ("""                        if (megaram_mode_b[4] == 0 ) begin
                            megaram_reg2 <= cpu_dout;
""", """                        if (megaram_mode_b[4] == 0 ) begin
                            megaram_reg2 <= bank;
                            scc_on <= cpu_dout[5:0] == 6'h3f;
"""),
 ("""                            megaram_reg3 <= cpu_dout;
                        end
                    end
                    //Mapped I/O port access on 7FFE-7FFFh""", """                            megaram_reg3 <= bank;
                        end
                    end
                    //Mapped I/O port access on 7FFE-7FFFh"""),
 ("if ( megaram_3fe == 1 && megaram_mode_b[5:4] == 2'b00 ) begin", "if ( !cart && megaram_3fe == 1 && megaram_mode_b[5:4] == 2'b00 ) begin"),
 ("if ( megaram_3fe == 1 && megaram_mode_a[6] == 0 && megaram_mode_a[4] == 0 ) begin", "if ( !cart && megaram_3fe == 1 && megaram_mode_a[6] == 0 && megaram_mode_a[4] == 0 ) begin"),
 ("""                            megaram_reg0 <= cpu_dout;
                        end
                        //ASC8K / 6800-6FFFh""", """                            megaram_reg0 <= bank;
                        end
                        //ASC8K / 6800-6FFFh"""),
 ("""                            megaram_reg1 <= cpu_dout;
                        end
                        //ASC16K / 6000-67FFh""", """                            megaram_reg1 <= bank;
                        end
                        //ASC16K / 6000-67FFh"""),
 ("""                            megaram_reg0 <= { cpu_dout[7], cpu_dout[5:0], 1'b0 };
                            megaram_reg1 <= { cpu_dout[7], cpu_dout[5:0], 1'b1 };""", """                            megaram_reg0 <= bank16;
                            megaram_reg1 <= bank16h;"""),
 ("""                            megaram_reg2 <= cpu_dout;
                        end
                        //ASC8K / 7800-7FFFh""", """                            megaram_reg2 <= bank;
                        end
                        //ASC8K / 7800-7FFFh"""),
 ("""                            megaram_reg3 <= cpu_dout;
                        end
                        //ASC16K / 7000-77FFh""", """                            megaram_reg3 <= bank;
                        end
                        //ASC16K / 7000-77FFh"""),
 ("""                            megaram_reg2 <= { cpu_dout[7], cpu_dout[5:0], 1'b0 };
                            megaram_reg3 <= { cpu_dout[7], cpu_dout[5:0], 1'b1 };""", """                            megaram_reg2 <= bank16;
                            megaram_reg3 <= bank16h;"""),
])

# ---------------------------------------------------------------- keyboard: GRAPH, CODE, right Ctrl
patch("src/usb/usb_keyboard_msx.vhd", "usb_keyboard_msx.vhd", [
 ("""            IF keyboard(104) = '1' THEN
                -- CTRL -> row 6, bit1
                keys(6)(1) <= '0';
            END IF;
""", """            IF keyboard(104) = '1' OR keyboard(108) = '1' THEN
                -- CTRL -> row 6, bit1 (left or right Ctrl, E0 / E4)
                keys(6)(1) <= '0';
            END IF;

            -- added for this port: upstream had no GRAPH and CODE keys at all
            IF keyboard(106) = '1' THEN
                -- left Alt (E2) -> GRAPH, row 6, bit2
                keys(6)(2) <= '0';
            END IF;
            IF keyboard(110) = '1' THEN
                -- right Alt (E6) -> CODE, row 6, bit4
                keys(6)(4) <= '0';
            END IF;
"""),
])
