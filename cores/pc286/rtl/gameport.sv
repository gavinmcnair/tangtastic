// The PC's game port (201h), fed by up to two gamepads: a write starts the four
// one-shot timers; a read shows which still run (bits 0-3: x and y of stick 1, then of
// stick 2) and the buttons, low when pressed (bits 4-7: A and B of stick 1, then of
// stick 2). A direction pad gives the two ends and the middle of a stick's travel.
// With one pad only, its X and Y buttons are those of the second stick.
// A stick with no pad reads as a port with nothing plugged in: its timers never end.
//
// Copyright (C) 2026. GPL-3.0-or-later.
`timescale 1ns/1ps
module gameport #(parameter int CLK_HZ = 24_300_000) (
    input  logic       clk,
    input  logic       reset,
    input  logic       on,
    input  logic       wr,
    output logic [7:0] rdata,
    input  logic [1:0] seen,
    input  logic [7:0] joy0, joy1            // bit 0 right, 1 left, 2 down, 3 up, 4 A, 5 B, 6 X, 7 Y
);
    // a real stick takes about 24 us + 11 us per kilo-ohm (0 to 100): count in 4.4 us steps
    localparam int STEP = CLK_HZ / 227_000;
    localparam logic [8:0] LOW = 9'd6, MID = 9'd128, HIGH = 9'd250;
    logic [7:0] div_q;
    logic [8:0] t_q;
    logic       running_q;                   // not yet past the longest time
    function automatic logic [8:0] length(input logic low, input logic high);
        return low ? LOW : high ? HIGH : MID;
    endfunction
    wire [8:0] x0 = length(joy0[1], joy0[0]), y0 = length(joy0[3], joy0[2]);
    wire [8:0] x1 = length(joy1[1], joy1[0]), y1 = length(joy1[3], joy1[2]);
    always_ff @(posedge clk) begin
        if (running_q) begin
            if (div_q == 8'(STEP - 1)) begin
                div_q <= '0;
                t_q <= t_q + 9'd1;
                if (t_q == HIGH) running_q <= 1'b0;
            end else div_q <= div_q + 8'd1;
        end
        if (wr) begin div_q <= '0; t_q <= '0; running_q <= 1'b1; end
        if (reset) begin running_q <= 1'b0; t_q <= 9'h1FF; div_q <= '0; end
    end
    wire two = seen[1];
    always_comb begin
        rdata[0] = !seen[0] || (running_q && t_q < x0);
        rdata[1] = !seen[0] || (running_q && t_q < y0);
        rdata[2] = !two || (running_q && t_q < x1);
        rdata[3] = !two || (running_q && t_q < y1);
        rdata[4] = !(seen[0] && joy0[4]);
        rdata[5] = !(seen[0] && joy0[5]);
        rdata[6] = !(two ? joy1[4] : seen[0] && joy0[6]);
        rdata[7] = !(two ? joy1[5] : seen[0] && joy0[7]);
        if (!on) rdata = 8'hFF;
    end
endmodule
