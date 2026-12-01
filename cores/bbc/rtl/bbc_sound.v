// The better sound of the F12 setting "Sound" (Clean, Wide, Hollow, Echo,
// Bass), made from the SN76489's registers, 48,000 samples a second.
// "Original" does not pass through here (rtl/bbc_tang_top.vhd chooses).
//
// A small engine runs one program per sample, one multiplier and one adder, its
// variables, tables and delay lines in block RAM.  The program and tables are
// made by tools/sound_ucode.py (which describes the instruction word);
// tools/sound_fixed.cpp is the same machine in C++, and sim/sound_test.sh holds
// this module to it sample for sample: change them together.
//
// Hardware beside the engine: the mean of the noise and sampled sound over the
// chip's 250 kHz ticks, the choice of the bass's note, and the soft limit.
//
// An instruction takes three clocks:
//   st 0  the previous instruction's result is used and written; fetch
//   st 1  memories and inputs are read
//   st 2  multiply
`default_nettype none
module bbc_sound #(
    parameter PROG_FILE = "sound_prog.hex",
    parameter DATA_FILE = "sound_data.hex",
    parameter COEF_FILE = "sound_coef.mem",
    parameter TAB_FILE  = "sound_tab.mem"
) (
    input  wire        clk,            // 48 MHz: 1000 clocks a sample
    // the chip as it stands, and its 250 kHz tick
    input  wire        psg_strobe,
    input  wire [9:0]  per0, per1, per2,
    input  wire [11:0] lvl0, lvl1, lvl2, lvl3,     // levels after the volume table
    input  wire        noise,                      // the noise register's output
    input  wire [2:0]  mode,           // 1 Clean 2 Wide 3 Hollow 4 Echo 5 Bass
    input  wire [9:0]  volume,         // 256 is the default
    output reg  [15:0] left = 16'd0,   // change once a sample and hold
    output reg  [15:0] right = 16'd0
);
    localparam [3:0] OP_END = 4'd0, OP_MAC = 4'd1, OP_MLD = 4'd2, OP_MACX = 4'd3,
                     OP_MLDX = 4'd4, OP_LDA = 4'd5, OP_ADD = 4'd6, OP_SUB = 4'd7,
                     OP_ST = 4'd8, OP_MOV = 4'd9, OP_LDX = 4'd10, OP_LDPH = 4'd11,
                     OP_SETD = 4'd12, OP_OUT = 4'd13;
    localparam [2:0] SRC_DATA = 3'd0, SRC_TAB = 3'd1, SRC_CHOR = 3'd2,
                     SRC_ECHO = 3'd3, SRC_IN = 3'd4;
    localparam [13:0] LINE = 14'd4560;             // 190 ms at 24 kHz

    function flat(input [9:0] p);      // periods 1-5: the chip holds the level
        flat = p != 10'd0 && p <= 10'd5;
    endfunction

    // -------------------------------------------------------- the sample tick
    reg [9:0] tcnt = 10'd0;
    wire      tick = tcnt == 10'd999;
    always @(posedge clk) tcnt <= tick ? 10'd0 : tcnt + 10'd1;

    // ------------------------------------- noise and sampled sound, summed
    wire signed [12:0] nz_term = noise ? $signed({2'b00, lvl3[11:1]})
                                       : -$signed({2'b00, lvl3[11:1]});
    wire signed [12:0] f0 = flat(per0) ? $signed({1'b0, lvl0}) - 13'sd2048 : 13'sd0;
    wire signed [12:0] f1 = flat(per1) ? $signed({1'b0, lvl1}) - 13'sd2048 : 13'sd0;
    wire signed [12:0] f2 = flat(per2) ? $signed({1'b0, lvl2}) - 13'sd2048 : 13'sd0;
    wire signed [17:0] fl_term = $signed({{5{f0[12]}}, f0}) + $signed({{5{f1[12]}}, f1}) +
                                 $signed({{5{f2[12]}}, f2});
    reg signed [17:0] nz_acc = 18'sd0, fl_acc = 18'sd0;
    reg [2:0]         count = 3'd0;

    // the values this sample is made from
    reg [9:0]  p0 = 10'd0, p1 = 10'd0, p2 = 10'd0;
    reg [11:0] l0 = 12'd0, l1 = 12'd0, l2 = 12'd0, l3 = 12'd0;
    reg [2:0]  smode = 3'd0;
    reg [9:0]  svol = 10'd0;
    reg signed [17:0] nzs = 18'sd0, fls = 18'sd0;
    reg        six = 1'b0, odd = 1'b0;
    reg [9:0]  wp = 10'd0;
    reg [12:0] ep = 13'd0;

    always @(posedge clk) begin
        if (tick) begin
            nzs <= nz_acc;
            fls <= fl_acc;
            six <= count >= 3'd6;
        end
        nz_acc <= (tick ? 18'sd0 : nz_acc) +
                  (psg_strobe ? $signed({{5{nz_term[12]}}, nz_term}) : 18'sd0);
        fl_acc <= (tick ? 18'sd0 : fl_acc) + (psg_strobe ? fl_term : 18'sd0);
        count  <= (tick ? 3'd0 : count) + {2'd0, psg_strobe};
        if (tick) begin
            p0 <= per0; p1 <= per1; p2 <= per2;
            l0 <= lvl0; l1 <= lvl1; l2 <= lvl2; l3 <= lvl3;
            smode <= mode;
            svol <= volume;
            odd <= !odd;
            wp <= wp + 10'd1;
            if (odd) ep <= ep == LINE[12:0] - 13'd1 ? 13'd0 : ep + 13'd1;
        end
    end

    // -------------------------------------------------------- the bass's note
    // one channel a clock after the tick; each channel's history goes round
    reg [10:0] nlast0 = 11'd0, nlast1 = 11'd0, nlast2 = 11'd0;
    reg [10:0] steady0 = 11'd0, steady1 = 11'd0, steady2 = 11'd0;
    reg        struck0 = 1'b0, struck1 = 1'b0, struck2 = 1'b0;
    reg [11:0] lvlast0 = 12'd0, lvlast1 = 12'd0, lvlast2 = 12'd0;
    reg [2:0]  bk = 3'd4;              // 0-2 a channel, 3 the choice, 4 done
    reg        bfound = 1'b0, bnow = 1'b0;
    reg [10:0] bestn = 11'd0, bn = 11'd0;
    reg [11:0] bestl = 12'd0;
    reg [10:0] bpeak = 11'd0;
    reg        bactive = 1'b0;
    reg [23:0] decay = 24'd0;

    wire [9:0]  bper = bk == 3'd0 ? p0 : bk == 3'd1 ? p1 : p2;
    wire [11:0] blvl = bk == 3'd0 ? l0 : bk == 3'd1 ? l1 : l2;
    wire [10:0] bnn  = {bper == 10'd0, bper};
    wire        bon  = blvl >= 12'h102 && !flat(bper) && bnn >= 11'd63;
    wire [10:0] bd   = bnn > nlast0 ? bnn - nlast0 : nlast0 - bnn;
    wire        bchg = !bon || bd > (nlast0 >> 5) + (nlast0 >> 7);
    wire        bagain = lvlast0 != 12'd0 &&
                         {1'b0, blvl} >= {lvlast0, 1'b0} - {7'd0, lvlast0[11:6]};
    wire [10:0] bsteady = bchg ? 11'd0 : steady0 == 11'd2047 ? steady0 : steady0 + 11'd1;
    wire        bstable = bon && bsteady >= 11'd1200;
    wire        bstruck = struck0 || bchg || bagain;
    wire [10:0] bd2  = bestn > bn ? bestn - bn : bn - bestn;
    wire        pluck = bnow || bd2 > (bn >> 5) + (bn >> 7);

    always @(posedge clk) begin
        if (tick) begin
            bk <= 3'd0;
            bfound <= 1'b0;
            bestn <= 11'd0;
        end else if (bk < 3'd3) begin
            bk <= bk + 3'd1;
            nlast0 <= nlast1; nlast1 <= nlast2;
            nlast2 <= bchg ? (bon ? bnn : 11'd0) : nlast0;
            steady0 <= steady1; steady1 <= steady2; steady2 <= bsteady;
            struck0 <= struck1; struck1 <= struck2; struck2 <= bstable ? 1'b0 : bstruck;
            lvlast0 <= lvlast1; lvlast1 <= lvlast2; lvlast2 <= blvl;
            if (bstable && bnn > bestn) begin
                bfound <= 1'b1;
                bestn <= bnn;
                bnow <= bstruck;
                bestl <= blvl;
            end
        end else if (bk == 3'd3) begin
            bk <= 3'd4;
            decay <= decay - {13'd0, decay[23:13]};
            if (bfound) begin
                if (pluck) decay <= {16'd42598, 8'd0};
                bn <= bestn;
                bpeak <= bestl[11:1];
                bactive <= 1'b1;
            end else begin
                bactive <= 1'b0;
                if (l0 < 12'h102 && l1 < 12'h102 && l2 < 12'h102) bn <= 11'd0;
            end
        end
    end
    wire [1:0] bshift = bn >= 11'd285 ? 2'd0 : bn >= 11'd143 ? 2'd1 :
                        bn >= 11'd72 ? 2'd2 : 2'd3;
    wire [24:0] bfrac_sum = {1'b0, 16'd22938, 8'd0} + {1'b0, decay};

    // ------------------------------------------------------------ the program
    reg [35:0] prog [0:511];
    initial $readmemh(PROG_FILE, prog);
    reg        run = 1'b0, valid = 1'b0;
    reg [1:0]  st = 2'd0;
    reg [8:0]  pc = 9'd0;
    reg [35:0] ir = 36'd0;
    always @(posedge clk) if (st == 2'd0) ir <= prog[pc];

    wire [3:0] op    = ir[35:32];
    wire [2:0] src   = ir[31:29];
    wire [2:0] amode = ir[28:26];
    wire [8:0] iaddr = ir[25:17];
    wire [8:0] kf    = ir[16:8];
    wire [1:0] ch    = ir[7:6];
    wire [2:0] kvar  = ir[5:3];
    wire       ex    = run && valid && st == 2'd0 && !(ir[0] && !odd);

    always @(posedge clk) begin
        if (tick) begin
            run <= 1'b1;
            valid <= 1'b0;
            st <= 2'd0;
            pc <= 9'd0;
        end else if (run) begin
            st <= st == 2'd2 ? 2'd0 : st + 2'd1;
            if (st == 2'd0) begin
                pc <= pc + 9'd1;
                valid <= 1'b1;
                if (valid && op == OP_END) run <= 1'b0;
            end
        end
    end

    // the instruction's channel
    wire [9:0]  cper = ch == 2'd0 ? p0 : ch == 2'd1 ? p1 : p2;
    wire [11:0] clvl = ch == 2'd0 ? l0 : ch == 2'd1 ? l1 : l2;
    wire [10:0] cn   = {cper == 10'd0, cper};
    wire        bright = smode != 3'd1 && cper != 10'd0 && cper <= 10'd41;
    // its wave: Clean's square by octave; else the voice, plain from 6 kHz
    wire [3:0] wsq = cn >= 11'd658 ? 4'd0 : cn >= 11'd329 ? 4'd1 : cn >= 11'd165 ? 4'd2 :
                     cn >= 11'd84 ? 4'd3 : cn >= 11'd32 ? 4'd4 : 4'd5;
    wire [3:0] wvo = cn <= 11'd20 ? 4'd5 :
                     (smode == 3'd3 ? 4'd8 : 4'd6) + {3'd0, cn < 11'd63};
    wire [3:0] wsel = smode == 3'd1 ? wsq : wvo;

    // ---------------------------------------------------------------- state
    reg signed [39:0] acc = 40'sd0;
    reg signed [17:0] xr = 18'sd0;
    reg [31:0]        ph = 32'd0;
    reg [17:0]        dreg = 18'd0;
    reg               sgn = 1'b0;

    // ------------------------------------------------------------- memories
    wire [8:0] drd = iaddr | {8'd0, amode == 3'd1 && src == SRC_DATA && bright};

    wire signed [17:0] st18;           // ACC >> 16 or ACC itself, saturated
    reg [35:0] wdata;
    reg [35:0] data [0:511];
    initial $readmemh(DATA_FILE, data);
    reg [35:0] data_q;
    wire       dwe = ex && ((op == OP_ST && src == SRC_DATA) || op == OP_MOV);
    wire [8:0] dwa = op == OP_MOV ? kf : drd;
    always @(posedge clk) begin
        if (dwe) data[dwa] <= wdata;
        if (st == 2'd1) data_q <= data[drd];
    end

    wire [8:0] ka = kvar == 3'd1 ? {1'b1, smode, kf[4:0]} :
                    kvar == 3'd2 ? kf | {8'd0, odd} :
                    kvar == 3'd3 ? kf | {8'd0, six} :
                    kvar == 3'd4 ? kf | {8'd0, sgn} :
                    kvar == 3'd5 ? kf | {7'd0, bshift} : kf;
    reg [17:0] coef [0:511];
    initial $readmemb(COEF_FILE, coef);
    reg [17:0] coef_q;
    always @(posedge clk) if (st == 2'd1) coef_q <= coef[ka];

    // waves: half a cycle, the other half the same backwards and negated
    wire       toff = amode == 3'd0 ? iaddr[0] : iaddr[4];
    wire [9:0] ti   = ph[31:22] + {9'd0, toff};
    wire [8:0] tj   = ti[9] ? ~ti[8:0] : ti[8:0];
    wire [12:0] ta  = amode == 3'd0 ? {wsel, tj} :
                      amode == 3'd1 ? {iaddr[3:0], tj} :
                      amode == 3'd2 ? {3'b110, cper} : {3'b110, bn[9:0]};
    reg [17:0] tab [0:8191];
    initial $readmemb(TAB_FILE, tab);
    reg [17:0] tab_q;
    reg        neg_q = 1'b0;
    always @(posedge clk) if (st == 2'd1) begin
        tab_q <= tab[ta];
        neg_q <= ti[9] && !amode[1];
    end

    // chorus: a ring of 1024 for each side
    wire [9:0]  cback = wp - dreg[17:8] - {9'd0, iaddr[0]};
    wire        cwe = ex && op == OP_ST && src == SRC_CHOR;
    wire [10:0] ca = {iaddr[1], st == 2'd0 ? wp : cback};
    reg [17:0] chor [0:2047];
    reg [17:0] chor_q;
    integer i, j;
    initial for (j = 0; j < 2; j = j + 1)
        for (i = 0; i < 1024; i = i + 1) chor[j * 1024 + i] = 18'd0;
    always @(posedge clk)
        if (cwe) chor[ca] <= st18;
        else if (st == 2'd1) chor_q <= chor[ca];

    // echo: two lines in one ring of 9216 words (8192 and 1024)
    wire [13:0] ea = {1'b0, ep} + (iaddr[0] ? LINE : 14'd0);
    wire        ewe = ex && op == OP_ST && src == SRC_ECHO;
    reg [17:0] ring_lo [0:8191];
    reg [17:0] ring_hi [0:1023];
    reg [17:0] lo_q, hi_q;
    reg        hi_sel = 1'b0;
    initial begin
        // in two loops: Gowin stops one at 2000 turns
        for (j = 0; j < 8; j = j + 1)
            for (i = 0; i < 1024; i = i + 1) ring_lo[j * 1024 + i] = 18'd0;
        for (i = 0; i < 1024; i = i + 1) ring_hi[i] = 18'd0;
    end
    always @(posedge clk)
        if (ewe && !ea[13]) ring_lo[ea[12:0]] <= st18;
        else if (st == 2'd1) lo_q <= ring_lo[ea[12:0]];
    always @(posedge clk)
        if (ewe && ea[13]) ring_hi[ea[9:0]] <= st18;
        else if (st == 2'd1) hi_q <= ring_hi[ea[9:0]];
    always @(posedge clk) if (st == 2'd1) hi_sel <= ea[13];
    wire [17:0] echo_q = hi_sel ? hi_q : lo_q;

    // the values that are not in a memory
    reg [17:0] in_q = 18'd0;
    always @(posedge clk) if (st == 2'd1)
        case (iaddr[2:0])
            3'd0: in_q <= flat(cper) ? 18'd0 : {1'b0, clvl[11:1], 6'd0};
            3'd1: in_q <= {2'd0, ph[21:14], 8'd0};
            3'd2: in_q <= {2'd0, dreg[7:0], 8'd0};
            3'd3: in_q <= {1'b0, bpeak, 6'd0};
            3'd4: in_q <= bactive ? {1'b0, bfrac_sum[24:8]} : 18'd0;
            3'd5: in_q <= nzs;
            3'd6: in_q <= fls;
            default: in_q <= {1'b0, svol, 7'd0};
        endcase

    // ------------------------------------------------- multiplier and adder
    reg signed [35:0] sv;
    always @(*)
        case (src)
            SRC_DATA: sv = data_q;
            SRC_TAB:  sv = {{18{tab_q[17]}}, tab_q};
            SRC_CHOR: sv = {{18{chor_q[17]}}, chor_q};
            SRC_ECHO: sv = {{18{echo_q[17]}}, echo_q};
            default:  sv = {{18{in_q[17]}}, in_q};
        endcase

    wire signed [17:0] mx = op == OP_MACX || op == OP_MLDX ? xr : $signed(coef_q);
    wire signed [17:0] my = sv[17:0];
    reg signed [35:0] mp = 36'sd0;
    always @(posedge clk) if (st == 2'd2) mp <= mx * my;

    wire use_mp = op == OP_MAC || op == OP_MLD || op == OP_MACX || op == OP_MLDX;
    wire keep   = op == OP_MAC || op == OP_MACX || op == OP_ADD || op == OP_SUB;
    wire inv    = op == OP_SUB ^ (!use_mp && src == SRC_TAB && neg_q);
    wire signed [39:0] opnd = use_mp ? {{4{mp[35]}}, mp} : {{4{sv[35]}}, sv};
    wire signed [39:0] sum = (keep ? acc : 40'sd0) + (inv ? ~opnd : opnd) +
                             $signed({39'd0, inv});

    // ------------------------------------------------------------- results
    wire [1:0] shift = kf[1:0];
    wire       fit16 = acc[39:33] == {7{acc[39]}};
    wire       fit0  = acc[39:17] == {23{acc[39]}};
    assign st18 = shift == 2'd3 ? (fit0 ? $signed(acc[17:0]) :
                                   $signed({acc[39], {17{!acc[39]}}})) :
                                  (fit16 ? $signed(acc[33:16]) :
                                   $signed({acc[39], {17{!acc[39]}}}));
    always @(*)
        if (op == OP_MOV) wdata = data_q;
        else case (shift)
            2'd0: wdata = acc[35:0];
            2'd2: wdata = {20'd0, acc[15:0]};
            default: wdata = {{18{st18[17]}}, st18};
        endcase

    // the soft limit: straight to 22000, then half as steep, from 34000 a
    // quarter, never past full scale.  OUT's shift field is 1.
    wire signed [17:0] ov = fit16 ? $signed(acc[33:16]) :
                                    $signed({acc[39], {17{!acc[39]}}});
    wire [17:0] mag  = ov[17] ? -ov : ov;
    wire [17:0] over1 = mag - 18'd22000;
    wire [17:0] over2 = mag - 18'd34000;
    wire [17:0] bend1 = 18'd22000 + {1'b0, over1[17:1]};
    wire [17:0] bend2 = 18'd28000 + {2'b0, over2[17:2]};
    wire [15:0] lim  = mag <= 18'd22000 ? mag[15:0] : mag <= 18'd34000 ? bend1[15:0] :
                       bend2 > 18'd32767 ? 16'd32767 : bend2[15:0];
    wire [15:0] limited = ov[17] ? -lim : lim;
    reg [15:0] next_l = 16'd0, next_r = 16'd0;

    always @(posedge clk) begin
        if (ex) begin
            case (op)
                OP_MAC, OP_MLD, OP_MACX, OP_MLDX, OP_LDA, OP_ADD, OP_SUB: acc <= sum;
                OP_LDX:  xr <= sv[17:0];
                OP_LDPH: ph <= acc[31:0];
                OP_SETD: dreg <= acc[33:16];
                OP_OUT:  if (iaddr[0]) next_r <= limited; else next_l <= limited;
                default: ;
            endcase
            if (op == OP_SUB) sgn <= sum[39];
        end
        if (tick) begin
            left <= next_l;
            right <= next_r;
        end
    end
endmodule
`default_nettype wire
