// (This project's bbc/rtl/bbc_rom_loader.v, renamed.) Copies the system ROM
// from the board's configuration flash into the machine's ROM RAM
// before the machine starts. It replaces upstream's bootstrap.vhd, which
// assumes the flash is awake and in its ordinary mode; here the core is loaded
// into a running board, after another core that may have left the flash in a
// continuous read mode or powered down (the sequence that ends both is the one
// loader/rtl/flash.v of this project uses). It only ever reads: no command
// that changes the flash exists here.
//
//   16 clocks with both data lines high, then command AB, a pause, then
//   command 0B (fast read) from FLASH_ADDR, LENGTH bytes, SCK = clk/4.
//
// "ok" needs a plausible reset vector in the operating system ROM (slot 4,
// the last two bytes): erased flash reads as FF everywhere.
`default_nettype none
module vec_flash_loader #(
    parameter [23:0] FLASH_ADDR = 24'h600000,
    parameter [18:0] LENGTH = 19'h40000,          // 16 slots of 16 KB
    parameter [18:0] CHECK_AT = 19'h13ffd,        // MOS reset vector, high byte
    parameter [15:0] RECOVER = 16'd4800           // after waking: 100 us
) (
    input  wire        clk,
    input  wire        reset,
    input  wire        start,         // pulse

    output reg         busy,
    output reg         done,          // a load has finished
    output reg         ok,            // ... and it looked like ROMs

    output reg         cs_n,
    output reg         sck,
    output wire        mosi,          // flash DI / IO0
    inout  wire        miso,          // flash DO / IO1
    output wire        hold_n,
    output wire        wp_n,

    // to the SDRAM, as the core's memory port: one write per byte
    output reg  [18:0] mem_addr,
    output reg  [7:0]  mem_data,
    output reg         mem_stb,       // one clock
    output reg         mem_we_n
);
    localparam IDLE = 4'd0, EXIT = 4'd1, GAP1 = 4'd2, WAKE = 4'd3, GAP2 = 4'd4,
               COMMAND = 4'd5, DATA = 4'd6, STORE = 4'd7, FINISH = 4'd8;

    reg [3:0]  state;
    reg [39:0] out;             // bits to send, MSB first
    reg [5:0]  bits;            // clocks left in this group
    reg [1:0]  phase;           // quarters of an SCK period
    reg [15:0] wait_count;
    reg [7:0]  in;
    reg [18:0] count;
    reg [3:0]  store_step;
    reg        drive_miso;
    reg        pin;
    reg        waking;          // hold and write protect high

    assign mosi = out[39];
    assign miso = drive_miso ? 1'b1 : 1'bz;
    assign hold_n = 1'b1;
    assign wp_n = waking;       // low afterwards: status register locked

    always @(posedge clk) pin <= miso;

    wire sck_on = state == EXIT || state == WAKE || state == COMMAND ||
                    state == DATA;
    // SCK rises entering the third quarter and falls entering the first
    wire rising  = sck_on && phase == 2'd1;
    wire falling = sck_on && phase == 2'd3;

    always @(posedge clk) begin
        mem_stb <= 1'b0;
        if (reset) begin
            state <= IDLE;
            busy <= 1'b0;
            done <= 1'b0;
            ok <= 1'b0;
            cs_n <= 1'b1;
            sck <= 1'b0;
            out <= 40'd0;
            drive_miso <= 1'b0;
            waking <= 1'b0;
            mem_we_n <= 1'b1;
            mem_addr <= 19'd0;
            mem_data <= 8'd0;
        end else begin
            phase <= sck_on ? phase + 2'd1 : 2'd0;
            if (rising) begin
                sck <= 1'b1;
                in <= {in[6:0], pin};
            end
            if (falling) begin
                sck <= 1'b0;
                bits <= bits - 6'd1;
                out <= {out[38:0], 1'b1};
            end

            case (state)
                IDLE: if (start) begin
                    busy <= 1'b1;
                    done <= 1'b0;
                    ok <= 1'b0;
                    waking <= 1'b1;
                    drive_miso <= 1'b1;
                    out <= {40{1'b1}};
                    bits <= 6'd16;
                    cs_n <= 1'b0;
                    state <= EXIT;
                end
                EXIT: if (falling && bits == 6'd1) begin
                    cs_n <= 1'b1;
                    drive_miso <= 1'b0;
                    wait_count <= 16'd16;
                    state <= GAP1;
                end
                GAP1: if (wait_count != 16'd0)
                    wait_count <= wait_count - 16'd1;
                else begin
                    cs_n <= 1'b0;
                    out <= {8'hab, 32'hffffffff};     // release from power down
                    bits <= 6'd8;
                    state <= WAKE;
                end
                WAKE: if (falling && bits == 6'd1) begin
                    cs_n <= 1'b1;
                    wait_count <= RECOVER;
                    state <= GAP2;
                end
                GAP2: if (wait_count != 16'd0)
                    wait_count <= wait_count - 16'd1;
                else begin
                    cs_n <= 1'b0;
                    waking <= 1'b0;
                    out <= {8'h0b, FLASH_ADDR, 8'hff};    // read, with a dummy
                    bits <= 6'd40;
                    count <= 19'd0;
                    state <= COMMAND;
                end
                COMMAND: if (falling && bits == 6'd1) begin
                    bits <= 6'd8;
                    state <= DATA;
                end
                DATA: if (falling && bits == 6'd1) begin
                    // a byte is in; SCK stands while it is stored
                    mem_addr <= count;
                    mem_data <= in;
                    mem_we_n <= 1'b0;
                    store_step <= 4'd0;
                    if (count == CHECK_AT)
                        ok <= in >= 8'hc0 && in != 8'hff;
                    state <= STORE;
                end
                STORE: begin
                    store_step <= store_step + 4'd1;
                    if (store_step == 4'd1) mem_stb <= 1'b1;
                    if (store_step == 4'd9) mem_we_n <= 1'b1;
                    if (store_step == 4'd11) begin
                        count <= count + 19'd1;
                        if (count == LENGTH - 19'd1) begin
                            cs_n <= 1'b1;
                            state <= FINISH;
                        end else begin
                            bits <= 6'd8;
                            state <= DATA;
                        end
                    end
                end
                FINISH: begin
                    busy <= 1'b0;
                    done <= 1'b1;
                    state <= IDLE;
                end
                default: state <= IDLE;
            endcase
        end
    end
endmodule
`default_nettype wire
