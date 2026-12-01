// A 6522 VIA as the Vectrex uses it: both ports, timer 1 (one shot and free
// run, PB7 output), timer 2 (one shot), the shift register's output modes,
// CA1, CA2/CB2 manual outputs, interrupt flags and enables. Not implemented:
// handshake modes, latching of the ports, pulse counting on PB6, shift in
// modes (they read back as a register that does nothing). Written for this
// project from the 6522 data sheet; no code of another VIA was copied.
// SPDX-License-Identifier: GPL-3.0-only
//
// All timing is in bus cycles: `cyc` is one clock enable per 6809 bus cycle
// (the clock edge where E falls); register accesses are made at that same
// edge, with `cs` and `rw` and `rs` describing the cycle that ends there.
module vec_via (
    input  wire       clk,
    input  wire       reset,
    input  wire       cyc,
    input  wire       cs,
    input  wire       rw,          // 1 read
    input  wire [3:0] rs,
    input  wire [7:0] din,
    output reg  [7:0] dout,        // combinational: valid whenever cs is
    output wire       irq,

    input  wire [7:0] pa_in,       // the pins
    input  wire [7:0] pb_in,
    input  wire       ca1_in,
    output wire [7:0] pa_out,      // register values, pa_oe says which are driven
    output wire [7:0] pa_oe,
    output wire [7:0] pb_out,
    output wire [7:0] pb_oe,
    output wire       ca2_out,
    output wire       cb2_out
);
    reg [7:0]  orb, ora, ddrb, ddra;
    reg [7:0]  acr, pcr, ier;
    reg [6:0]  ifr;
    reg [15:0] t1c, t1l, t2c;
    reg [7:0]  t2l;
    reg        t1_run, t2_run, pb7_t1;
    reg [7:0]  sr;
    reg [3:0]  sr_count;
    reg        sr_run;
    reg        cb2_sr;
    reg [8:0]  sr_div;
    reg        sr_half;       // the shift clock's other half (one bit = two ticks)
    reg        ca1_d;

    wire [2:0] sr_mode = acr[4:2];
    wire       sr_out_mode = sr_mode[2];              // 100 101 110 111
    wire       sr_en = sr_mode != 3'd0;

    // the pins as seen from the bus
    wire [7:0] pb_pins = (pb_out & pb_oe) | (pb_in & ~pb_oe);
    assign pa_out = ora;
    assign pa_oe  = ddra;
    // PB7 belongs to timer 1 when ACR7 is set (and the pin is an output)
    assign pb_out = {acr[7] ? pb7_t1 : orb[7], orb[6:0]};
    assign pb_oe  = ddrb;
    assign ca2_out = pcr[3:1] == 3'b110 ? 1'b0 : 1'b1;
    assign cb2_out = sr_en ? cb2_sr : (pcr[7:5] == 3'b110 ? 1'b0 : 1'b1);
    assign irq = |(ifr & ier[6:0]);

    always @* begin
        case (rs)
            4'h0: dout = (pb_out & pb_oe) | (pb_in & ~pb_oe);
            4'h1, 4'hf: dout = (ora & ddra) | (pa_in & ~ddra);
            4'h2: dout = ddrb;
            4'h3: dout = ddra;
            4'h4: dout = t1c[7:0];
            4'h5: dout = t1c[15:8];
            4'h6: dout = t1l[7:0];
            4'h7: dout = t1l[15:8];
            4'h8: dout = t2c[7:0];
            4'h9: dout = t2c[15:8];
            4'ha: dout = sr;
            4'hb: dout = acr;
            4'hc: dout = pcr;
            4'hd: dout = {irq, ifr};
            4'he: dout = {1'b1, ier[6:0]};
        endcase
    end

    wire acc = cyc && cs;
    wire wr = acc && !rw;
    wire rd = acc && rw;

    // the shift register's clock: it changes every cycle (110) or at timer 2's
    // rate (100, 101); one bit is shifted per full period, that is every second
    // change, so a byte takes 16 cycles under the system clock
    wire sr_tick = sr_mode == 3'd6 ? 1'b1 :
                   (sr_mode == 3'd4 || sr_mode == 3'd5) ? (sr_div == 9'd0) : 1'b0;

    always @(posedge clk) begin
        ca1_d <= ca1_in;
        if (cyc) begin
            // ---- timers ----
            if (t1c == 16'd0) begin
                if (t1_run) begin
                    ifr[6] <= 1'b1;
                    if (acr[7]) pb7_t1 <= acr[6] ? !pb7_t1 : 1'b1;
                    if (!acr[6]) t1_run <= 1'b0;
                end
                t1c <= acr[6] ? t1l : 16'hffff;
            end else
                t1c <= t1c - 16'd1;
            if (t2c == 16'd0) begin
                if (t2_run) begin ifr[5] <= 1'b1; t2_run <= 1'b0; end
                t2c <= 16'hffff;
            end else
                t2c <= t2c - 16'd1;

            // ---- shift register, output modes ----
            if (sr_div == 9'd0) sr_div <= {1'b0, t2l} + 9'd1;
            else sr_div <= sr_div - 9'd1;
            if (sr_run && sr_out_mode && sr_tick) sr_half <= !sr_half;
            if (sr_run && sr_out_mode && sr_tick && sr_half) begin
                cb2_sr <= sr[7];
                sr <= {sr[6:0], sr[7]};
                sr_count <= sr_count + 4'd1;
                if (sr_count == 4'd7 && sr_mode != 3'd4) begin
                    sr_run <= 1'b0;
                    ifr[2] <= 1'b1;
                end
            end
        end

        // CA1 edge (PCR bit 0: 1 = rising)
        if (pcr[0] ? (ca1_in && !ca1_d) : (!ca1_in && ca1_d)) ifr[1] <= 1'b1;

        if (rd) begin
            case (rs)
                4'h0: ifr[4:3] <= 2'b00;
                4'h1: ifr[1:0] <= 2'b00;
                4'h4: ifr[6] <= 1'b0;
                4'h8: ifr[5] <= 1'b0;
                4'ha: begin
                    ifr[2] <= 1'b0; sr_run <= sr_en; sr_count <= 4'd0; sr_half <= 1'b0;
                end
                default: ;
            endcase
        end
        if (wr) begin
            case (rs)
                4'h0: begin orb <= din; ifr[4:3] <= 2'b00; end
                4'h1: begin ora <= din; ifr[1:0] <= 2'b00; end
                4'hf: ora <= din;
                4'h2: ddrb <= din;
                4'h3: ddra <= din;
                4'h4, 4'h6: t1l[7:0] <= din;
                4'h5: begin
                    t1l[15:8] <= din;
                    t1c <= {din, t1l[7:0]};
                    ifr[6] <= 1'b0;
                    t1_run <= 1'b1;
                    if (acr[7]) pb7_t1 <= 1'b0;
                end
                4'h7: begin t1l[15:8] <= din; ifr[6] <= 1'b0; end
                4'h8: t2l <= din;
                4'h9: begin
                    t2c <= {din, t2l};
                    ifr[5] <= 1'b0;
                    t2_run <= 1'b1;
                end
                4'ha: begin
                    sr <= din; sr_count <= 4'd0; ifr[2] <= 1'b0;
                    sr_run <= sr_out_mode; sr_half <= 1'b0;
                end
                4'hb: begin
                    acr <= din;
                    if (!din[7]) pb7_t1 <= 1'b1;
                end
                4'hc: pcr <= din;
                4'hd: ifr <= ifr & ~din[6:0];
                4'he: ier <= din[7] ? (ier | {1'b0, din[6:0]}) : (ier & ~{1'b0, din[6:0]});
                default: ;
            endcase
        end

        if (reset) begin
            orb <= 8'd0; ora <= 8'd0; ddrb <= 8'd0; ddra <= 8'd0;
            acr <= 8'd0; pcr <= 8'd0; ier <= 8'd0; ifr <= 7'd0;
            t1c <= 16'hffff; t1l <= 16'hffff; t2c <= 16'hffff; t2l <= 8'hff;
            t1_run <= 1'b0; t2_run <= 1'b0; pb7_t1 <= 1'b1;
            sr <= 8'd0; sr_count <= 4'd0; sr_run <= 1'b0; cb2_sr <= 1'b1;
            sr_div <= 9'd0; sr_half <= 1'b0; ca1_d <= 1'b1;
        end
    end
endmodule
