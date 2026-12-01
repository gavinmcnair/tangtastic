// Single word access to the 8 MB, 32 bit SDRAM inside the GW2AR-18, at half
// the menu's clock (37.125 MHz): slow on purpose, for timing margin instead of
// speed.  Command sequence after zx81/rtl/sdram32.v of this project (burst
// length 1, CAS latency 2, auto precharge), rewritten for the half rate.
// SPDX-License-Identifier: GPL-2.0-or-later
//
// sd_clk is an ordinary register that toggles every clock.  Everything the
// memory samples changes where sd_clk falls, 13.5 ns before the rise that takes
// it; read data are taken 13.5 ns and more after the memory drives them and at
// the edge of the rise after which it may change them.  No PLL phase, no clock
// that depends on routing.
//
// One request at a time: hold "req" (with we, addr, wdata) until "ack", which
// is high for one clock.  A read answers later with one clock of "rvalid".
// An access takes 16 clocks; refresh is done inside.
module sdram_slow #(
    parameter integer INIT_CLOCKS = 7425,     // of the memory's: 200 us
    parameter integer REFRESH_CLOCKS = 278    // ... 7.5 us
) (
    input  wire        clk,
    input  wire        reset,

    output reg         sd_clk,
    output wire        sd_cke,
    output wire        sd_cs_n,
    output wire        sd_ras_n,
    output wire        sd_cas_n,
    output wire        sd_wen_n,
    output reg  [10:0] sd_addr,
    output reg  [1:0]  sd_ba,
    output wire [3:0]  sd_dqm,
    inout  wire [31:0] sd_dq,

    input  wire        req,
    input  wire        we,
    input  wire [20:0] addr,        // {bank 2, row 11, column 8}
    input  wire [31:0] wdata,
    output reg         ack,
    output reg  [31:0] rdata,
    output reg         rvalid,
    output reg         ready        // the memory is initialised
);
    //                            ras cas we
    localparam [2:0] NOP       = 3'b111, ACTIVE  = 3'b011, READ    = 3'b101,
                     WRITE     = 3'b100, PRECHG  = 3'b010, REFRESH = 3'b001,
                     LOADMODE  = 3'b000;
    localparam [2:0] S_WAIT = 3'd0, S_INIT = 3'd1, S_IDLE = 3'd2, S_ACCESS = 3'd3,
                     S_REFRESH = 3'd4;

    reg [2:0] cmd;
    assign sd_cke = 1'b1;
    assign sd_cs_n = 1'b0;
    assign sd_dqm = 4'b0000;
    assign {sd_ras_n, sd_cas_n, sd_wen_n} = cmd;

    reg        dq_oe;
    reg [31:0] dq_out;
    assign sd_dq = dq_oe ? dq_out : 32'bz;
    reg [31:0] dq_in;
    always @(posedge clk) dq_in <= sd_dq;

    // "step" is true on the clock whose edge makes sd_clk fall
    wire step = sd_clk;
    always @(posedge clk) sd_clk <= reset ? 1'b0 : !sd_clk;

    reg [2:0]  state;
    reg [13:0] count;
    reg [3:0]  phase;                // clocks of the memory within a command
    reg [3:0]  refreshes;            // during initialisation
    reg [8:0]  refresh_count;
    reg        refresh_due;
    reg        is_write;
    reg [7:0]  column;

    always @(posedge clk) begin
        ack <= 1'b0;
        rvalid <= 1'b0;
        if (reset) begin
            state <= S_WAIT;
            cmd <= NOP;
            count <= 14'd0;
            phase <= 4'd0;
            refreshes <= 4'd0;
            refresh_count <= 9'd0;
            refresh_due <= 1'b0;
            dq_oe <= 1'b0;
            sd_addr <= 11'd0;
            sd_ba <= 2'd0;
            dq_out <= 32'd0;
            rdata <= 32'd0;
            is_write <= 1'b0;
            column <= 8'd0;
            ready <= 1'b0;
        end else if (step) begin
            cmd <= NOP;
            dq_oe <= 1'b0;
            phase <= phase + 4'd1;
            if (refresh_count == REFRESH_CLOCKS - 1) begin
                refresh_count <= 9'd0;
                refresh_due <= 1'b1;
            end else
                refresh_count <= refresh_count + 9'd1;

            case (state)
                S_WAIT: begin
                    count <= count + 14'd1;
                    if (count == INIT_CLOCKS) begin
                        cmd <= PRECHG;
                        sd_addr <= 11'b10000000000;     // all banks
                        phase <= 4'd0;
                        state <= S_INIT;
                    end
                end
                // eight refreshes, then the mode register
                S_INIT: if (phase == 4'd7) begin
                    phase <= 4'd0;
                    refreshes <= refreshes + 4'd1;
                    if (refreshes < 4'd8)
                        cmd <= REFRESH;
                    else if (refreshes == 4'd8) begin
                        cmd <= LOADMODE;
                        sd_addr <= 11'b000_0_010_0_000; // CL 2, burst 1
                        sd_ba <= 2'd0;
                    end else begin
                        ready <= 1'b1;
                        state <= S_IDLE;
                    end
                end
                S_IDLE: begin
                    phase <= 4'd0;
                    if (refresh_due) begin
                        refresh_due <= 1'b0;
                        cmd <= REFRESH;
                        state <= S_REFRESH;
                    end else if (req) begin
                        ack <= 1'b1;
                        cmd <= ACTIVE;
                        sd_ba <= addr[20:19];
                        sd_addr <= addr[18:8];
                        column <= addr[7:0];
                        is_write <= we;
                        dq_out <= wdata;
                        state <= S_ACCESS;
                    end
                end
                S_ACCESS: begin
                    // ACTIVE at 0, READ or WRITE with auto precharge at 2
                    if (phase == 4'd1) begin
                        cmd <= is_write ? WRITE : READ;
                        sd_addr <= {1'b1, 2'b00, column};
                        dq_oe <= is_write;
                    end
                    // the memory took READ one clock after phase 2 began; its
                    // word is stable at the rise two clocks after that
                    if (phase == 4'd4 && !is_write) begin
                        rdata <= dq_in;
                        rvalid <= 1'b1;
                    end
                    if (phase == 4'd6) state <= S_IDLE;
                end
                S_REFRESH: if (phase == 4'd4) state <= S_IDLE;
                default: state <= S_IDLE;
            endcase
        end
    end
endmodule
