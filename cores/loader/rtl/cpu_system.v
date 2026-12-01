// PicoRV32 with 64 KB of memory holding the menu program, and its registers.
// fw/main.c is the software side of this map.
//
//   0x0000_0000  memory (program, data, stack)
//   0x1000_0000  text screen, write only: 36 rows of 80 cell bytes
//   0x3000_0000  sector buffer, 512 bytes, one in the low byte of each word
//   0x2000_0000  bar row       5:0 row 0..35, 63 = none; 8 slide there
//   0x2000_0004  background    24-bit RGB
//   0x2000_0008  buttons       read: {show, off/on, pause, next, previous}
//                              (V and the music's, held), {keys, numbers, capitals, back,
//                              select, up, down, left, right}
//   0x2000_000c  frame count   read: increments 60 times a second
//   0x2000_0010  status        read: bit 0 config read by the Pico,
//                              1 drive A holds a file, 2 sector busy,
//                              15:8 count of mounts
//   0x2000_0014  LEDs          [2:0]
//   0x2000_0018  sector        position in that file, in sectors
//   0x2000_001c  sector go     write 1 read, 2 write, 0 give up
//   0x2000_0020  flash address 24 bits (flash.v)
//   0x2000_0024  flash go      write a command; read: bit 0 busy, 1 refused,
//                              2 failed, 15:8 the byte received
//   0x2000_0028  flash data    write: next byte of the page to program
//   0x2000_002c  screen lines  write: bit 0 hold clock low, 1 hold data low;
//                              read: bit 0 clock level, 1 data level
//   0x2000_0030  status row    shaded as the status bar; 63 = none
//   0x2000_0038  clocks        read: counts every clock (the music's shuffle
//                              starts from it)
//   0x4000_0000  music player  eight registers (music_player.v)
//   0x2000_0034  companion     read: frames since the Pico last selected the
//                              core on its SPI bus, stopping at 255
//   0x2000_003c  scroller      see scroller.v
//   0x2000_0040  top scroller  see scroller.v; bit 30 on a write: go to the
//                               pixel in 11:0 (else it stays where it is)
//   0x2000_0048  its speed     signed, 4096ths of a pixel, added each frame
//   0x5000_0000  ball plane    words 0..132, written: see vis_balls.v; read
//                              0x5000_0210: bit 0 not yet taken up
//   0x5000_0220  multiplier    write one factor, 0x5000_0224 the other, read
//                              their product at 0x5000_0228 (core_mul.v)
//   0x2000_0044  visual        brightness of menu and visualisation: text_video.v

module cpu_system #(
    parameter FW0 = "gen/fw0.hex",
    parameter FW1 = "gen/fw1.hex",
    parameter FW2 = "gen/fw2.hex",
    parameter FW3 = "gen/fw3.hex"
) (
    input  wire        clk,
    input  wire        reset,

    input  wire [8:0]  buttons,
    input  wire        frame_tick,
    input  wire        config_read,

    output reg  [5:0]  band_row,
    output reg         band_glide,
    output reg  [5:0]  status_row,
    output reg  [23:0] background,
    output reg  [31:0] banner,       // the scrollers (scroller.v):
    output wire [31:0] topline,      // the bottom one and the top one
    output reg  [31:0] visual,       // text_video.v

    // the ball plane's balls (vis_balls.v); "pending" until they are taken up
    output reg         ball_put,
    output reg  [7:0]  ball_at,
    output reg  [31:0] ball_word,
    input  wire        ball_pending,

    output wire [3:0]  text_we,
    output wire [9:0]  text_addr,   // word address
    output wire [31:0] text_wdata,

    // sd_client.v
    output reg         sd_start_read,
    output reg         sd_start_write,
    output reg         sd_abort,
    output reg  [31:0] sd_sector,
    input  wire        sd_busy,
    input  wire        sd_mounted,
    input  wire [7:0]  sd_mounts,
    output wire        buf_ce,
    output wire        buf_we,
    output wire [8:0]  buf_addr,
    output wire [7:0]  buf_din,
    input  wire [7:0]  buf_dout,

    // flash.v; the written value goes with each strobe
    output wire        flash_address_we,
    output wire        flash_go,
    output wire        flash_data_we,
    output wire [31:0] flash_wdata,
    input  wire        flash_busy,
    input  wire        flash_refused,
    input  wire        flash_failed,
    input  wire [7:0]  flash_data,

    output reg  [1:0]  ddc_pull,    // {data, clock}
    input  wire [1:0]  ddc_level,

    input  wire        pico_select,  // the Pico's SPI chip select, active low

    input  wire [6:0]  music_keys,

    // music_player.v
    output wire        music_we,
    output wire [2:0]  music_addr,
    output wire [31:0] music_wdata,
    input  wire [31:0] music_rdata,

    output reg  [2:0]  leds,
    output wire        trap
);
    wire        mem_valid;
    reg         mem_ready;
    wire [31:0] mem_addr, mem_wdata, mem_rdata;
    wire [3:0]  mem_wstrb;

    picorv32 #(
        .ENABLE_COUNTERS(0),
        .ENABLE_COUNTERS64(0),
        .TWO_CYCLE_COMPARE(1),   // shorter paths, to meet 74.25 MHz
        .TWO_CYCLE_ALU(1),
        .PROGADDR_RESET(32'h0000_0000)
    ) cpu (
        .clk(clk), .resetn(!reset), .trap(trap),
        .mem_valid(mem_valid), .mem_instr(), .mem_ready(mem_ready),
        .mem_addr(mem_addr), .mem_wdata(mem_wdata), .mem_wstrb(mem_wstrb),
        .mem_rdata(mem_rdata),
        .mem_la_read(), .mem_la_write(), .mem_la_addr(), .mem_la_wdata(), .mem_la_wstrb(),
        .pcpi_valid(), .pcpi_insn(), .pcpi_rs1(), .pcpi_rs2(),
        .pcpi_wr(1'b0), .pcpi_rd(32'd0), .pcpi_wait(1'b0), .pcpi_ready(1'b0),
        .irq(32'd0), .eoi(),
        .trace_valid(), .trace_data()
    );

    // every access takes one wait state; "access" marks its single working clock
    wire access = mem_valid && !mem_ready;
    always @(posedge clk)
        mem_ready <= !reset && access;

    wire sel_ram  = mem_addr[31:28] == 4'h0;
    wire sel_text = mem_addr[31:28] == 4'h1;
    wire sel_regs = mem_addr[31:28] == 4'h2;
    wire sel_buf  = mem_addr[31:28] == 4'h3;
    wire sel_music = mem_addr[31:28] == 4'h4;
    assign music_we    = access && sel_music && mem_wstrb != 4'b0000;
    assign music_addr  = mem_addr[4:2];
    assign music_wdata = mem_wdata;

    // the ball plane and the multiplier beside it
    wire sel_balls = mem_addr[31:28] == 4'h5;
    wire balls_write = access && sel_balls && mem_wstrb != 4'b0000;
    wire for_mul = mem_addr[9:4] == 6'b100010;       // words 136..139
    always @(posedge clk) begin
        ball_put <= !reset && balls_write && !for_mul;
        ball_at <= mem_addr[9:2];
        ball_word <= mem_wdata;
    end
    wire [31:0] product;
    core_mul multiplier (.clk(clk), .value(mem_wdata[17:0]),
        .put_a(balls_write && for_mul && mem_addr[3:2] == 2'd0),
        .put_b(balls_write && for_mul && mem_addr[3:2] == 2'd1),
        .product(product));
    reg [31:0] balls_rdata;
    always @(posedge clk)
        balls_rdata <= for_mul ? product : {31'd0, ball_pending};

    wire [31:0] ram_rdata;
    ram_lane #(.ADDR_BITS(14), .INIT(FW0)) ram0 (.clk(clk), .ce(access && sel_ram), .we(mem_wstrb[0]),
        .addr(mem_addr[15:2]), .din(mem_wdata[7:0]),   .dout(ram_rdata[7:0]));
    ram_lane #(.ADDR_BITS(14), .INIT(FW1)) ram1 (.clk(clk), .ce(access && sel_ram), .we(mem_wstrb[1]),
        .addr(mem_addr[15:2]), .din(mem_wdata[15:8]),  .dout(ram_rdata[15:8]));
    ram_lane #(.ADDR_BITS(14), .INIT(FW2)) ram2 (.clk(clk), .ce(access && sel_ram), .we(mem_wstrb[2]),
        .addr(mem_addr[15:2]), .din(mem_wdata[23:16]), .dout(ram_rdata[23:16]));
    ram_lane #(.ADDR_BITS(14), .INIT(FW3)) ram3 (.clk(clk), .ce(access && sel_ram), .we(mem_wstrb[3]),
        .addr(mem_addr[15:2]), .din(mem_wdata[31:24]), .dout(ram_rdata[31:24]));

    assign text_we    = (access && sel_text) ? mem_wstrb : 4'b0000;
    assign text_addr  = mem_addr[11:2];
    assign text_wdata = mem_wdata;

    // The processor always puts out word addresses (the byte is chosen by the
    // strobes, and for reads not at all), so each buffer byte has its own word.
    assign buf_ce   = access && sel_buf;
    assign buf_we   = mem_wstrb[0];
    assign buf_addr = mem_addr[10:2];
    assign buf_din  = mem_wdata[7:0];

    reg [31:0] frames;
    always @(posedge clk)
        if (reset)           frames <= 32'd0;
        else if (frame_tick) frames <= frames + 32'd1;

    // The Pico looks at the loader's file ten times a second, over SPI. Silence
    // means it has stopped, whatever it last wrote.
    reg [2:0] select_seen;           // not ours to clock either
    reg [7:0] quiet;
    always @(posedge clk) begin
        select_seen <= {select_seen[1:0], pico_select};
        if (reset || (select_seen[2] && !select_seen[1]))
            quiet <= 8'd0;
        else if (frame_tick && quiet != 8'd255)
            quiet <= quiet + 8'd1;
    end

    // registers are written as whole words
    // sixteen registers, and three of the picture's beyond them
    wire reg_write = access && sel_regs && mem_wstrb != 4'b0000 && !mem_addr[6];
    wire further = access && sel_regs && mem_wstrb != 4'b0000 && mem_addr[6];
    always @(posedge clk)
        if (reset) begin
            visual <= 32'd16;           // the menu in full
        end else if (further && mem_addr[5:2] == 4'd1)
            visual <= mem_wdata;

    // The top scroller moves here, once a frame, going round at its message's
    // end: moved by the program it stuttered whenever the program was busy.
    reg               top_shown;
    reg        [7:0]  top_count;
    reg signed [25:0] top_at;           // pixels, with 12 bits below the point
    reg signed [17:0] top_speed;
    reg               top_moved;        // "top_at" may be off an end
    wire signed [25:0] top_round = {1'b0, top_count, 17'd0};
    assign topline = {top_shown, 11'd0, top_count, top_at[23:12]};
    always @(posedge clk)
        if (reset) begin
            top_shown <= 1'b0;
            top_count <= 8'd0;
            top_at <= 26'sd0;
            top_speed <= 18'sd0;
            top_moved <= 1'b0;
        end else begin
            top_moved <= frame_tick;
            if (frame_tick)
                top_at <= top_at + top_speed;
            else if (top_moved) begin
                if (top_at < 26'sd0)
                    top_at <= top_at + top_round;
                else if (top_at >= top_round)
                    top_at <= top_at - top_round;
            end
            if (further && mem_addr[5:2] == 4'd0) begin
                top_shown <= mem_wdata[31];
                top_count <= mem_wdata[19:12];
                if (mem_wdata[30])
                    top_at <= {2'd0, mem_wdata[11:0], 12'd0};
            end
            if (further && mem_addr[5:2] == 4'd2)
                top_speed <= mem_wdata[17:0];
        end
    wire sd_go = reg_write && mem_addr[5:2] == 4'd7;
    always @(posedge clk) begin
        sd_start_read  <= !reset && sd_go && mem_wdata[1:0] == 2'd1;
        sd_start_write <= !reset && sd_go && mem_wdata[1:0] == 2'd2;
        sd_abort       <= !reset && sd_go && mem_wdata[1:0] == 2'd0;
        if (reset) begin
            band_row <= 6'd63;
            band_glide <= 1'b0;
            status_row <= 6'd63;
            background <= 24'h000066;      // the Amiga menu's blue
            banner <= 32'd0;
            leds <= 3'd0;
            ddc_pull <= 2'd0;
            sd_sector <= 32'd0;
        end else if (reg_write) begin
            case (mem_addr[5:2])
                4'd0: begin
                    band_row <= mem_wdata[5:0];
                    band_glide <= mem_wdata[8];
                end
                4'd1: background <= mem_wdata[23:0];
                4'd5: leds <= mem_wdata[2:0];
                4'd6: sd_sector <= mem_wdata;
                4'd11: ddc_pull <= mem_wdata[1:0];
                4'd12: status_row <= mem_wdata[5:0];
                4'd15: banner <= mem_wdata;
                default: ;
            endcase
        end
    end

    assign flash_address_we = reg_write && mem_addr[5:2] == 4'd8;
    assign flash_go         = reg_write && mem_addr[5:2] == 4'd9;
    assign flash_data_we    = reg_write && mem_addr[5:2] == 4'd10;
    assign flash_wdata      = mem_wdata;

    // "busy" must already read as set on the clock after the go command
    wire sd_working = sd_busy || sd_start_read || sd_start_write;

    reg [1:0] ddc_first, ddc_seen;  // the lines are not ours to clock
    always @(posedge clk) begin
        ddc_first <= ddc_level;
        ddc_seen <= ddc_first;
    end

    reg [31:0] clocks;
    always @(posedge clk) clocks <= reset ? 32'd0 : clocks + 32'd1;

    reg [31:0] reg_rdata;
    always @(posedge clk)
        case (mem_addr[5:2])
            4'd0:    reg_rdata <= {23'd0, band_glide, 2'd0, band_row};
            4'd1:    reg_rdata <= {8'd0, background};
            4'd2:    reg_rdata <= {16'd0, music_keys, buttons};
            4'd3:    reg_rdata <= frames;
            4'd4:    reg_rdata <= {16'd0, sd_mounts, 5'd0, sd_working,
                                   sd_mounted, config_read};
            4'd5:    reg_rdata <= {29'd0, leds};
            4'd6:    reg_rdata <= sd_sector;
            4'd9:    reg_rdata <= {16'd0, flash_data, 5'd0, flash_failed,
                                   flash_refused, flash_busy};
            4'd11:   reg_rdata <= {30'd0, ddc_seen};
            4'd12:   reg_rdata <= {26'd0, status_row};
            4'd13:   reg_rdata <= {24'd0, quiet};
            4'd14:   reg_rdata <= clocks;
            4'd15:   reg_rdata <= banner;
            default: reg_rdata <= 32'd0;
        endcase

    assign mem_rdata = sel_ram ? ram_rdata :
                       sel_buf ? {24'd0, buf_dout} :
                       sel_regs ? reg_rdata :
                       sel_music ? music_rdata :
                       sel_balls ? balls_rdata : 32'd0;
endmodule
