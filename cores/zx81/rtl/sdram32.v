// SPDX-License-Identifier: GPL-2.0-or-later
// Single word access to the 8 MB of 32 bit SDRAM inside the GW2AR-18, for the
// picture buffers. Burst length 1, CAS latency 2, every access closes its row.
//
// The SDRAM clock is the inverse of clk, so commands and write data reach it
// half a clock after they are launched, and read data is captured on the
// falling edge of clk, two and a half clocks after the command left. That
// timing is for clk around 52 MHz.
module sdram32 #(
    parameter integer CLK_HZ  = 52000000,
    parameter integer INIT_US = 200
) (
    input  wire        clk,
    input  wire        reset,

    output wire        sd_clk,
    output wire        sd_cke,
    output wire        sd_cs_n,
    output wire        sd_ras_n,
    output wire        sd_cas_n,
    output wire        sd_wen_n,
    output reg  [10:0] sd_addr,
    output reg  [1:0]  sd_ba,
    output reg  [3:0]  sd_dqm,
    inout  wire [31:0] sd_dq,

    // one request at a time: hold `req` until `ack`
    input  wire        req,
    input  wire        we,
    input  wire [18:0] addr,        // word address: row 11 bits, column 8 bits
    input  wire [31:0] wdata,
    output reg         ack,         // one clock: the request is taken
    output reg  [31:0] rdata,
    output reg         rvalid,      // one clock: rdata is the word read
    output wire        ready
);
    //                            ras cas we
    localparam [2:0] NOP       = 3'b111, ACTIVE  = 3'b011, READ    = 3'b101,
                     WRITE     = 3'b100, PRECHG  = 3'b010, REFRESH = 3'b001,
                     LOADMODE  = 3'b000;
    localparam integer INIT_CLOCKS = (CLK_HZ / 1000000) * INIT_US;
    // 4096 refreshes in 64 ms covers either row count of this part
    localparam integer REFRESH_CLOCKS = (CLK_HZ / 1000000) * 15;

    assign sd_clk = ~clk;
    assign sd_cke = 1'b1;

    reg [2:0] cmd;
    assign sd_cs_n = 1'b0;
    assign {sd_ras_n, sd_cas_n, sd_wen_n} = cmd;

    reg        dq_oe;
    reg [31:0] dq_out;
    assign sd_dq = dq_oe ? dq_out : 32'bz;

    reg [31:0] dq_in;
    always @(negedge clk) dq_in <= sd_dq;

    reg [15:0] init_cnt;
    reg [9:0]  refresh_cnt;
    reg        refresh_due;
    reg [3:0]  step;
    reg [4:0]  state;
    localparam [4:0] S_WAIT = 0, S_PRE = 1, S_REF1 = 2, S_REF2 = 3, S_MODE = 4,
                     S_IDLE = 5, S_ACCESS = 6, S_REFRESH = 7;
    reg        is_write;
    reg [7:0]  column;

    assign ready = state == S_IDLE || state == S_ACCESS || state == S_REFRESH;

    always @(posedge clk) begin
        if (reset) begin
            state <= S_WAIT;
            cmd <= NOP;
            init_cnt <= 16'd0;
            refresh_cnt <= 10'd0;
            refresh_due <= 1'b0;
            step <= 4'd0;
            ack <= 1'b0;
            rvalid <= 1'b0;
            dq_oe <= 1'b0;
            sd_dqm <= 4'b1111;
            sd_addr <= 11'd0;
            sd_ba <= 2'd0;
            dq_out <= 32'd0;
            rdata <= 32'd0;
            is_write <= 1'b0;
            column <= 8'd0;
        end else begin
            cmd <= NOP;
            ack <= 1'b0;
            rvalid <= 1'b0;
            dq_oe <= 1'b0;

            if (refresh_cnt == REFRESH_CLOCKS - 1) begin
                refresh_cnt <= 10'd0;
                refresh_due <= 1'b1;
            end else
                refresh_cnt <= refresh_cnt + 10'd1;

            step <= step + 4'd1;
            case (state)
                S_WAIT: begin
                    init_cnt <= init_cnt + 16'd1;
                    if (init_cnt == INIT_CLOCKS) begin
                        cmd <= PRECHG;
                        sd_addr <= 11'b10000000000;     // all banks
                        state <= S_PRE;
                        step <= 4'd0;
                    end
                end
                S_PRE: if (step == 4'd3) begin
                    cmd <= REFRESH; state <= S_REF1; step <= 4'd0;
                end
                S_REF1: if (step == 4'd7) begin
                    cmd <= REFRESH; state <= S_REF2; step <= 4'd0;
                end
                S_REF2: if (step == 4'd7) begin
                    cmd <= LOADMODE;
                    sd_addr <= 11'b000_0_010_0_000;     // CL 2, burst 1
                    sd_ba <= 2'd0;
                    state <= S_MODE; step <= 4'd0;
                end
                S_MODE: if (step == 4'd3) begin
                    state <= S_IDLE; sd_dqm <= 4'b0000;
                end
                S_IDLE: begin
                    step <= 4'd0;
                    if (refresh_due) begin
                        refresh_due <= 1'b0;
                        cmd <= REFRESH;
                        state <= S_REFRESH;
                    end else if (req) begin
                        ack <= 1'b1;
                        cmd <= ACTIVE;
                        sd_addr <= addr[18:8];
                        sd_ba <= 2'd0;
                        column <= addr[7:0];
                        is_write <= we;
                        dq_out <= wdata;
                        state <= S_ACCESS;
                    end
                end
                S_ACCESS: begin
                    // clock 0 ACTIVE, 2 READ or WRITE with auto precharge
                    if (step == 4'd1) begin
                        cmd <= is_write ? WRITE : READ;
                        sd_addr <= {1'b1, 2'b00, column};
                        dq_oe <= is_write;
                    end
                    // the word is on dq_in from the falling edge in clock 5
                    if (step == 4'd4 && !is_write) begin
                        rdata <= dq_in;
                        rvalid <= 1'b1;
                    end
                    if (step == 4'd6) state <= S_IDLE;
                end
                S_REFRESH: if (step == 4'd5) state <= S_IDLE;
                default: state <= S_IDLE;
            endcase
        end
    end
endmodule
