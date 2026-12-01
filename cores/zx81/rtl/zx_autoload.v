// SPDX-License-Identifier: GPL-2.0-or-later
// The automatic LOAD. When the Companion mounts a tape file, the machine is
// restarted, and once BASIC is waiting for a key this types
//
//     ZX81:  LOAD ""      (J, Shift+P, Shift+P, NEWLINE)
//     ZX80:  LOAD         (W, NEWLINE)
//
// as a user would. The ROM's LOAD routine then fetches the file (zx_machine.sv).
//
// "Waiting for a key" is seen from the processor: opcode fetches at an address
// in the ROM's keyboard wait loop.
module zx_autoload #(
    parameter integer CLK_HZ        = 52000000,
    parameter [15:0]  READY_ZX81    = 16'h04CF,  // BIT 0,(HL): the wait for a key
    parameter [15:0]  READY_ZX80    = 16'h013C,
    parameter integer RESET_MS      = 40,
    parameter integer SETTLE_MS     = 250,       // after the first ready fetch
    parameter integer TIMEOUT_MS    = 8000,      // type anyway
    parameter integer PRESS_MS      = 120,
    parameter integer GAP_MS        = 120
) (
    input  wire        clk,
    input  wire        reset,           // power-on reset

    input  wire        enable,          // menu: automatic LOAD on
    input  wire        tape_new,        // pulse: a tape file was mounted
    input  wire        tape_present,
    input  wire        reload,          // pulse: menu "Load tape again"
    input  wire        user_reset,      // menu reset, F11: holds the machine
    input  wire        busy_reset,      // any other reset of the machine

    input  wire        m1_fetch,
    input  wire [15:0] addr,
    input  wire        zx81,

    output reg         reset_req,       // restart the machine
    output reg  [39:0] keys,            // matrix, bit = row*5 + column
    output reg         typing,          // `keys` owns the keyboard
    output wire        active
);
    localparam integer MS = CLK_HZ / 1000;

    localparam [2:0] IDLE = 3'd0, PENDING = 3'd1, RESETTING = 3'd2,
                     BOOT = 3'd3, SETTLE = 3'd4, PRESS = 3'd5, GAP = 3'd6;
    reg [2:0]  state;
    reg [31:0] cycles;      // clocks within the present millisecond
    reg [13:0] ms;          // milliseconds in the present state
    reg [2:0]  step;

    assign active = state != IDLE;

    function [39:0] k(input [2:0] row, input [2:0] col);
        k = 40'd1 << ({3'd0, row} * 6'd5 + {3'd0, col});
    endfunction

    wire [39:0] SHIFT = k(0, 0);
    reg  [39:0] seq_key;
    reg         seq_last;
    always @* begin
        seq_key = 40'd0;
        seq_last = 1'b0;
        if (zx81) begin
            case (step)
                3'd0: seq_key = k(6, 3);                          // J: LOAD
                3'd1: seq_key = SHIFT | k(5, 0);                  // "
                3'd2: seq_key = SHIFT | k(5, 0);                  // "
                default: begin seq_key = k(6, 0); seq_last = 1'b1; end
            endcase
        end else begin
            case (step)
                3'd0: seq_key = k(2, 1);                          // W: LOAD
                default: begin seq_key = k(6, 0); seq_last = 1'b1; end
            endcase
        end
    end

    wire ready_fetch = m1_fetch && addr == (zx81 ? READY_ZX81 : READY_ZX80);

    reg user_reset_d;
    wire start = (tape_new && enable) || (reload && tape_present);

    always @(posedge clk) begin
        if (reset) begin
            state <= IDLE;
            reset_req <= 1'b0;
            keys <= 40'd0;
            typing <= 1'b0;
            cycles <= 32'd0;
            ms <= 14'd0;
            step <= 3'd0;
            user_reset_d <= 1'b1;
        end else begin
            user_reset_d <= user_reset;
            if (cycles == MS - 1) begin
                cycles <= 32'd0;
                if (!(&ms)) ms <= ms + 14'd1;
            end else
                cycles <= cycles + 32'd1;

            if (start) begin
                state <= PENDING;
                reset_req <= 1'b0;
                keys <= 40'd0;
                typing <= 1'b0;
            end else if (!tape_present && state != IDLE) begin
                state <= IDLE;                      // ejected
                reset_req <= 1'b0;
                keys <= 40'd0;
                typing <= 1'b0;
            end else if (user_reset && !user_reset_d && state != PENDING) begin
                state <= IDLE;                      // the user wants BASIC
                reset_req <= 1'b0;
                keys <= 40'd0;
                typing <= 1'b0;
            end else case (state)
                IDLE: ;
                // wait until nothing else holds the machine
                PENDING:
                    if (!user_reset) begin
                        state <= RESETTING;
                        reset_req <= 1'b1;
                        cycles <= 32'd0;
                        ms <= 14'd0;
                    end
                RESETTING:
                    if (ms >= RESET_MS) begin
                        state <= BOOT;
                        reset_req <= 1'b0;
                        cycles <= 32'd0;
                        ms <= 14'd0;
                    end
                BOOT:
                    // another reset (settings changed) starts the wait again
                    if (busy_reset && ms > 1) begin
                        cycles <= 32'd0;
                        ms <= 14'd2;
                    end else if (ready_fetch || ms >= TIMEOUT_MS) begin
                        state <= SETTLE;
                        cycles <= 32'd0;
                        ms <= 14'd0;
                    end
                SETTLE:
                    if (ms >= SETTLE_MS) begin
                        state <= PRESS;
                        typing <= 1'b1;
                        step <= 3'd0;
                        cycles <= 32'd0;
                        ms <= 14'd0;
                    end
                PRESS: begin
                    keys <= seq_key;
                    if (ms >= PRESS_MS) begin
                        keys <= 40'd0;
                        state <= GAP;
                        cycles <= 32'd0;
                        ms <= 14'd0;
                    end
                end
                GAP:
                    if (ms >= GAP_MS) begin
                        cycles <= 32'd0;
                        ms <= 14'd0;
                        if (seq_last) begin
                            state <= IDLE;
                            typing <= 1'b0;
                        end else begin
                            step <= step + 3'd1;
                            state <= PRESS;
                        end
                    end
                default: state <= IDLE;
            endcase
        end
    end
endmodule
