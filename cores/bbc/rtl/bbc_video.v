// From the core's scan doubled picture to the HDMI encoder: 720x576 at 50 Hz,
// with the Companion's overlay on top.
//
// The frame timing (window, sync positions, aspect flag) is that of the HDMI
// block inside upstream src/common/bbc_micro_core.vhd (Mike Stirling, David
// Banks), which this replaces: the core is built with its VGA output instead of
// its HDMI output, so that the overlay can be mixed in without changing it.
//
// Added here:
//   - while the machine produces no sync (held in reset, ROMs missing, screen
//     controller not programmed) the same timing runs by itself, so the monitor
//     stays locked and the overlay can be seen; the background says why
//   - the overlay: 128x64 pixels in the u8g2 tile layout, shown twice the size
//     (SPI target 2: command 1 enable, command 2 tile offset and data)
`default_nettype none
module bbc_video (
    // overlay writes, in the system clock
    input  wire       clk_sys,
    input  wire       reset,
    input  wire       data_in_strobe,
    input  wire       data_in_start,
    input  wire [7:0] data_in,
    output reg        osd_enabled,

    // settings, quasi static, from the system clock
    input  wire [1:0] mode,       // 0 auto, 1 4:3, 2 16:9, 3 DVI (no audio)
    input  wire [1:0] status,     // background without sync: 0 black, 1 blue
                                  // (loading ROMs), 2 red (no ROMs)

    // the core, in the pixel clock
    input  wire       clk,
    input  wire [3:0] core_r, core_g, core_b,
    input  wire       core_hs,    // as the core's vga_hsync/vsync
    input  wire       core_vs,
    input  wire       core_mhz12, // teletext pixel clock in use

    // to the HDMI encoder
    output reg  [7:0] r, g, b,
    output reg        blank,
    output reg        hsync,
    output reg        vsync,
    output reg        aspect_169,
    output wire       audio_enable
);
    // ---- overlay memory --------------------------------------------------
    reg [7:0] osd_mem [0:1023];
    reg [7:0] command;
    reg       first;
    reg [9:0] waddr;

    wire osd_we = data_in_strobe && !data_in_start && command == 8'd2 && !first;
    always @(posedge clk_sys) begin
        if (osd_we) osd_mem[waddr] <= data_in;
        if (reset) begin
            command <= 8'hff;
            first <= 1'b0;
            waddr <= 10'd0;
            osd_enabled <= 1'b0;
        end else if (data_in_strobe) begin
            if (data_in_start) begin
                command <= data_in;
                first <= 1'b1;
                waddr <= 10'd0;
            end else begin
                first <= 1'b0;
                if (command == 8'd1 && first) osd_enabled <= data_in[0];
                if (command == 8'd2) begin
                    if (first) waddr <= {data_in[6:0], 3'b000};
                    else waddr <= waddr + 10'd1;
                end
            end
        end
    end

    // ---- settings into the pixel clock ------------------------------------
    reg [1:0] mode_a = 0, mode_s = 0, status_a = 0, status_s = 0;
    reg       show_a = 0, show = 0;
    always @(posedge clk) begin
        mode_a <= mode;       mode_s <= mode_a;
        status_a <= status;   status_s <= status_a;
        show_a <= osd_enabled; show <= show_a;
    end

    wire dvi = mode_s == 2'd3;
    assign audio_enable = !dvi;
    wire [9:0] voffset = dvi ? 10'd55 : 10'd39;
    wire [9:0] vsize   = dvi ? 10'd540 : 10'd576;

    // ---- frame position ---------------------------------------------------
    reg        hsync1 = 1'b0;
    reg [10:0] hcnt = 11'd0;
    reg [9:0]  vcnt = 10'd0;
    reg        mode0to6 = 1'b0;

    wire line_start = hsync1 && !core_hs;     // the core's sync, trailing edge

    // is the core's sync there?
    reg [11:0] h_quiet = 12'hfff;             // clocks since the last line
    reg [20:0] v_quiet = 21'h1fffff;          // clocks since the last frame
    reg        core_vs_line = 1'b0;           // vsync as seen at the last line
    wire core_frame = line_start && core_vs_line && !core_vs;
    wire lost = h_quiet >= 12'd2000 || v_quiet >= 21'd691_200;   // 800 lines

    always @(posedge clk) begin
        hsync1 <= core_hs;
        if (line_start) begin
            h_quiet <= 12'd0;
            core_vs_line <= core_vs;
        end else if (h_quiet != 12'hfff)
            h_quiet <= h_quiet + 12'd1;
        if (core_frame) v_quiet <= 21'd0;
        else if (v_quiet != 21'h1fffff) v_quiet <= v_quiet + 21'd1;

        mode0to6 <= mode0to6 | !core_mhz12;

        // follow the core's lines; a start of frame is taken even while still
        // running free, so that the first frame found is the first one used
        if (line_start && (!lost || core_frame)) begin
            hcnt <= 11'd0;
            if (core_frame) vcnt <= 10'd0;
            else vcnt <= vcnt + 10'd1;
        end else if (lost && hcnt >= 11'd863) begin
            hcnt <= 11'd0;
            vcnt <= vcnt >= 10'd624 ? 10'd0 : vcnt + 10'd1;
        end else if (hcnt != 11'h7ff)
            hcnt <= hcnt + 11'd1;

        // once per frame: the shape the picture should be shown in
        if (core_frame) begin
            aspect_169 <= mode_s == 2'd1 ? 1'b0 :
                          mode_s == 2'd2 ? 1'b1 : !mode0to6;
            mode0to6 <= 1'b0;
        end
    end

    // ---- stage 1: the picture as upstream makes it, and where we are in the
    // overlay ---------------------------------------------------------------
    wire active = hcnt >= 11'd68 && hcnt < 11'd788 &&
                  vcnt >= voffset && vcnt < voffset + vsize;

    // 256x128 in the middle of the window, with a border of 8
    wire [10:0] ox = hcnt - 11'd300;                       // 68 + 360 - 128
    wire [9:0]  oy = vcnt - (voffset + (vsize >> 1) - 10'd64);
    wire in_text = hcnt >= 11'd300 && hcnt < 11'd556 && oy < 10'd128;
    wire in_box  = hcnt >= 11'd292 && hcnt < 11'd564 &&
                   (oy < 10'd136 || oy >= 10'd1016);       // -8 .. 135

    reg [7:0] osd_byte;
    always @(posedge clk) osd_byte <= osd_mem[{oy[6:4], ox[7:1]}];

    reg [3:0] r1, g1, b1;
    reg       blank1 = 1'b1, hs1 = 1'b1, vs1 = 1'b1, text1 = 0, box1 = 0;
    reg [2:0] row1;
    always @(posedge clk) begin
        blank1 <= !active;
        if (!active)
            {r1, g1, b1} <= 12'h000;
        else if (lost)
            {r1, g1, b1} <= status_s == 2'd1 ? 12'h006 :
                            status_s == 2'd2 ? 12'h800 : 12'h000;
        else
            {r1, g1, b1} <= {core_r, core_g, core_b};
        text1 <= in_text;
        box1 <= in_box;
        row1 <= oy[3:1];
        if (hcnt >= 11'd800) begin
            hs1 <= 1'b0;
            vs1 <= vcnt < 10'd620;
        end else
            hs1 <= 1'b1;
    end

    // ---- stage 2: mix -------------------------------------------------------
    wire [7:0] pr = {r1, r1}, pg = {g1, g1}, pb = {b1, b1};
    wire       lit = text1 && osd_byte[row1];
    always @(posedge clk) begin
        blank <= blank1;
        hsync <= hs1;
        vsync <= vs1;
        if (show && box1 && !blank1) begin
            r <= lit ? 8'hff : {3'b000, pr[7:3]};
            g <= lit ? 8'hff : {3'b000, pg[7:3]} + 8'h20;
            b <= lit ? 8'hff : {3'b000, pb[7:3]} + 8'h50;
        end else begin
            r <= pr;
            g <= pg;
            b <= pb;
        end
    end
endmodule
`default_nettype wire
