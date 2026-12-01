// The effects of the F12 settings "Wide", "Hollow", "Echo" and "Bass", worked
// on the voice of rtl/sound.v once per output sample.  "Original" and "Clean"
// do not pass through here.
//
// tools/sound_model.cpp (struct Fx) is the same arithmetic in C++ and
// sim/sound_test.sh holds this module to it sample for sample; change both
// together.
//
//   tone    high pass 110 Hz, 4th order low pass 2.4 kHz: three biquads
//   wide    0.7 of that plus 0.45 of a copy 14 +/- 3 ms late (0.55 Hz sine, the
//           opposite way round left and right); both times 1.2 for level
//   bass    a plucked voice an octave under the lead (220 Hz or less), taken up
//           again at every new pitch; the lead drops to 3/4 to make room
//   echo    four repeats, left, right, left, right, 190 ms apart, held at a
//           quarter of the sample rate (the signal ends at 2.4 kHz)
//
// A sample is 40 steps of five clocks, one multiply each at most: clock 0 sets
// a memory address, clock 2 loads the multiplier, clock 4 uses the product.
module sound_fx (
    input              clk,
    input              tick,       // once per sample
    input      [15:0]  voice,      // changes on a tick and holds
    input              pitch_on,   // the speaker has a pitch, and which:
    input      [21:0]  pitch_inc,  //   2^32 / period in ticks of 8 clocks
    input              pitch_mf,   //   with the mic bit along (a louder voice)
    input              use_bass,
    input              use_echo,
    output reg [15:0]  left,       // change on a tick and hold
    output reg [15:0]  right
);

localparam signed [17:0] DRY   = 18'sd55050, WET   = 18'sd35389;
localparam signed [17:0] DRY_B = 18'sd41288, WET_B = 18'sd26542;
localparam signed [17:0] SINE_FIX = 18'sd14746;
localparam signed [17:0] CH_DEPTH = 18'sd36903;    // 3 ms, in samples x 256
localparam signed [19:0] CH_BASE  = 20'sd172215;   // 14 ms
localparam [31:0] LFO_STEP = 32'd49161;            // 0.55 Hz
localparam [27:0] BASS_MAX = 28'd19665000;         // 220 Hz as a step per sample
localparam [10:0] BASS_HOLD = 11'd1200, BASS_GAP = 11'd1920;
localparam [23:0] BASS_START = {1'b0, 15'd21299, 8'd0};      // 0.65
localparam [23:0] BASS_SUSTAIN = {1'b0, 15'd11469, 8'd0};    // 0.35
localparam signed [17:0] BASS_LEVEL = 18'sd4700, BASS_LEVEL_MIC = 18'sd7050;
localparam [13:0] ERING = 14'd9216, ESTEP = 14'd2282;
localparam signed [17:0] EG1 = 18'sd27525, EG2 = 18'sd15729, EG3 = 18'sd8520, EG4 = 18'sd4588;

localparam [5:0] S_TONE = 6'd0,  S_LFO = 6'd15, S_SQR = 6'd16, S_SINE = 6'd17,
                 S_MOD  = 6'd18, S_A   = 6'd19, S_B   = 6'd20, S_DRY  = 6'd21,
                 S_WET  = 6'd22,                       // 23-26: the same, right
                 S_PITCH = 6'd27, S_ENV = 6'd28, S_W0 = 6'd29, S_W1 = 6'd30,
                 S_AMP  = 6'd31, S_C0  = 6'd32, S_C1  = 6'd33, S_LEV  = 6'd34,
                 S_SUM  = 6'd35, S_T1  = 6'd36, S_T3  = 6'd37, S_T2   = 6'd38,
                 S_T4   = 6'd39, S_OUT = 6'd40;

reg        run = 1'b0, tick_d = 1'b0;
reg [5:0]  step = 6'd0;
reg [2:0]  ph = 3'd0;

// the inputs, as they stand one clock after the tick
reg signed [15:0] in_v = 16'sd0;
reg        on = 1'b0, mf = 1'b0, bass_on = 1'b0, echo_on = 1'b0;
reg [21:0] inc = 22'd0;

// ------------------------------------------------------------------ one multiplier
reg signed [17:0] ma = 18'sd0, mb = 18'sd0;
reg signed [35:0] mp = 36'sd0;
always @(posedge clk) mp <= ma * mb;

function signed [15:0] sat16(input signed [20:0] v);
    sat16 = v > 21'sd32767 ? 16'sd32767 : v < -21'sd32768 ? -16'sd32768 : v[15:0];
endfunction

// ---------------------------------------------------------------------- tone
reg signed [17:0] x1 = 18'sd0, x2 = 18'sd0;
reg signed [17:0] y01 = 18'sd0, y02 = 18'sd0, y11 = 18'sd0, y12 = 18'sd0,
                  y21 = 18'sd0, y22 = 18'sd0;      // stage n, one and two back
reg signed [17:0] n0 = 18'sd0, n1 = 18'sd0, n2 = 18'sd0;   // this sample's outputs
reg [15:0] res0 = 16'd0, res1 = 16'd0, res2 = 16'd0;       // what was cut off
reg signed [39:0] acc = 40'sd0;

wire signed [17:0] x0 = {in_v, 2'b00};
reg signed [17:0] bq_c, bq_d;
always @(*) begin
    case (step)
        6'd0:    begin bq_c =  18'sd64873;   bq_d = x0;  end
        6'd1:    begin bq_c = -18'sd129746;  bq_d = x1;  end
        6'd2:    begin bq_c =  18'sd64873;   bq_d = x2;  end
        6'd3:    begin bq_c =  18'sd129739;  bq_d = y01; end
        6'd4:    begin bq_c = -18'sd64216;   bq_d = y02; end
        6'd5:    begin bq_c =  18'sd1245;    bq_d = n0;  end
        6'd6:    begin bq_c =  18'sd2490;    bq_d = y01; end
        6'd7:    begin bq_c =  18'sd1245;    bq_d = y02; end
        6'd8:    begin bq_c =  18'sd96957;   bq_d = y11; end
        6'd9:    begin bq_c = -18'sd36399;   bq_d = y12; end
        6'd10:   begin bq_c =  18'sd1431;    bq_d = n1;  end
        6'd11:   begin bq_c =  18'sd2862;    bq_d = y11; end
        6'd12:   begin bq_c =  18'sd1431;    bq_d = y12; end
        6'd13:   begin bq_c =  18'sd111439;  bq_d = y21; end
        default: begin bq_c = -18'sd51625;   bq_d = y22; end
    endcase
end
wire        bq_first = step == 6'd0 || step == 6'd5 || step == 6'd10;
wire        bq_last  = step == 6'd4 || step == 6'd9 || step == 6'd14;
wire [15:0] bq_res   = step < 6'd5 ? res0 : step < 6'd10 ? res1 : res2;
wire signed [39:0] bq_sum = (bq_first ? $signed({24'd0, bq_res}) : acc) +
                            $signed({{4{mp[35]}}, mp});
wire signed [23:0] bq_top = bq_sum[39:16];
wire signed [17:0] bq_y = bq_top > 24'sd131071 ? 18'sd131071 :
                          bq_top < -24'sd131072 ? -18'sd131072 : bq_top[17:0];

// -------------------------------------------------------------------- chorus
reg [17:0] line [0:1023];
reg [17:0] line_q;
reg [9:0]  line_a;
reg        line_we;
reg [9:0]  wp = 10'd0;
integer    i, j;
initial for (i = 0; i < 1024; i = i + 1) line[i] = 18'd0;
// kept to 17 bits, so that a difference of two fits the multiplier
wire signed [16:0] half = n2[17:1];
wire signed [17:0] cur = {half[16], half};
always @(posedge clk) begin
    if (line_we) line[line_a] <= cur;
    else line_q <= line[line_a];
end

reg [31:0] lfo = 32'd0;
wire signed [17:0] sx = {lfo[31], lfo[31:15]};
wire signed [17:0] sx_abs = sx[17] ? -sx : sx;
reg signed [17:0] par = 18'sd0, sine = 18'sd0;
wire signed [17:0] par_abs = par[17] ? -par : par;
reg signed [19:0] sway = 20'sd0;
reg        side = 1'b0;                    // 0 left, 1 right
wire signed [19:0] dly = side ? CH_BASE - sway : CH_BASE + sway;
wire [9:0] di = dly[17:8];
wire [7:0] df = dly[7:0];
reg signed [17:0] ca = 18'sd0, wd = 18'sd0;
reg signed [15:0] out_l = 16'sd0, out_r = 16'sd0;
wire signed [36:0] wet_sum = $signed({acc[35], acc[35:0]}) + $signed({mp[35], mp});
wire signed [15:0] wet_out = sat16({{1{wet_sum[36]}}, wet_sum[36:17]});

// ---------------------------------------------------------------------- bass
reg [15:0] btab [0:1023];                  // wave, then soft clip
initial $readmemh("sound_bass.hex", btab);
reg [9:0]  btab_a;
reg [15:0] btab_q;
always @(posedge clk) btab_q <= btab[btab_a];

reg [27:0] bstep = 28'd0, cur_step = 28'd0;
reg [31:0] bph = 32'd0;
reg [10:0] alive = 11'd0, gap = 11'd0;
reg        loud = 1'b0;
reg [23:0] decay = 24'd0, amp = 24'd0;
wire [28:0] ticks = {1'b0, inc, 6'd0} + {4'd0, inc, 3'd0} + {7'd0, inc} +
                    {8'd0, inc[21:1]} + {9'd0, inc[21:2]};          // x 73.75
wire [27:0] apart = bstep > cur_step ? bstep - cur_step : cur_step - bstep;
wire        changed = alive == 11'd0 || apart > (cur_step >> 5) + (cur_step >> 7);
wire        pluck = changed && (alive == 11'd0 || gap == 11'd0);
wire [23:0] want = alive != 11'd0 ? BASS_SUSTAIN + decay : 24'd0;
wire signed [25:0] diff = $signed({2'b00, want}) - $signed({2'b00, amp});
wire signed [25:0] rise_by = (diff >>> 6) + (diff >>> 8);
wire signed [25:0] fall_by = (diff >>> 9) + (diff >>> 11);
wire signed [25:0] amp_new = $signed({2'b00, amp}) +
                             (diff > 26'sd0 ? rise_by : fall_by);

wire [9:0]  bj  = bph[31:22];
wire [9:0]  bj1 = bph[31:22] + 10'd1;
wire signed [17:0] bq_ext = {{2{btab_q[15]}}, btab_q};
reg signed [17:0] s0 = 18'sd0, bw = 18'sd0, c0 = 18'sd0, bc = 18'sd0;
reg signed [17:0] bu = 18'sd0;
wire [17:0] au = bu[17] ? -bu : bu;
wire [8:0]  ci = au[17:6] > 12'd510 ? 9'd510 : au[14:6];
wire signed [15:0] bass_out = mp[30:15];

// ---------------------------------------------------------------------- echo
reg [17:0] ring_lo [0:8191];
reg [17:0] ring_hi [0:1023];
reg [17:0] ring_lo_q, ring_hi_q;
reg        ring_sel = 1'b0;
reg [13:0] ring_a;
reg        ring_we;
reg [13:0] ewp = 14'd0;
reg [1:0]  ecnt = 2'd0;
reg signed [17:0] esum = 18'sd0;
initial begin
    // in two loops: Gowin stops one at 2000 turns
    for (j = 0; j < 8; j = j + 1)
        for (i = 0; i < 1024; i = i + 1) ring_lo[j * 1024 + i] = 18'd0;
    for (i = 0; i < 1024; i = i + 1) ring_hi[i] = 18'd0;
end
always @(posedge clk) begin
    if (ring_we && !ring_a[13]) ring_lo[ring_a[12:0]] <= esum;
    else ring_lo_q <= ring_lo[ring_a[12:0]];
    if (ring_we && ring_a[13]) ring_hi[ring_a[9:0]] <= esum;
    else ring_hi_q <= ring_hi[ring_a[9:0]];
    ring_sel <= ring_a[13];
end
wire signed [17:0] ring_q = ring_sel ? ring_hi_q : ring_lo_q;

// the place n repeats back
function [13:0] back(input [13:0] at, input [13:0] n);
    back = at >= n ? at - n : at + ERING - n;
endfunction

reg signed [17:0] old_l = 18'sd0, old_r = 18'sd0, new_l = 18'sd0, new_r = 18'sd0;
reg signed [20:0] ei_l = 21'sd0, ei_r = 21'sd0;
reg signed [20:0] es1_l = 21'sd0, es1_r = 21'sd0, es2_l = 21'sd0, es2_r = 21'sd0;
wire signed [36:0] tap_sum = $signed({acc[35], acc[35:0]}) + $signed({mp[35], mp});

// between the old and the new repeat, in quarters
function signed [20:0] between(input signed [17:0] a, input signed [17:0] b, input [1:0] q);
    reg signed [20:0] d, m;
    begin
        d = $signed({{3{b[17]}}, b}) - $signed({{3{a[17]}}, a});
        m = (q[0] ? d : 21'sd0) + (q[1] ? d <<< 1 : 21'sd0);
        between = $signed({{3{a[17]}}, a}) + (m >>> 2);
    end
endfunction
wire signed [21:0] e1d_l = $signed({ei_l[18:0], 2'b00}) - es1_l;
wire signed [21:0] e1d_r = $signed({ei_r[18:0], 2'b00}) - es1_r;
wire signed [21:0] e2d_l = es1_l - es2_l;
wire signed [21:0] e2d_r = es1_r - es2_r;
wire signed [16:0] middle_x = $signed({out_l[15], out_l}) + $signed({out_r[15], out_r});
wire signed [15:0] middle = middle_x[16:1];

// --------------------------------------------------------------- the addresses
always @(*) begin
    line_we = run && step == S_LFO && ph == 3'd0;
    line_a  = step == S_A || step == S_A + 6'd4 ? wp - di :
              step == S_B || step == S_B + 6'd4 ? wp - di - 10'd1 : wp;
    case (step)
        S_W0:    btab_a = {1'b0, bj[9] ? ~bj[8:0] : bj[8:0]};
        S_W1:    btab_a = {1'b0, bj1[9] ? ~bj1[8:0] : bj1[8:0]};
        S_C0:    btab_a = {1'b1, ci};
        default: btab_a = {1'b1, ci + 9'd1};
    endcase
    ring_we = run && step == S_SUM && ph == 3'd2 && ecnt == 2'd3;
    case (step)
        S_T1:    ring_a = back(ewp, ESTEP);
        S_T2:    ring_a = back(ewp, ESTEP << 1);
        S_T3:    ring_a = back(ewp, ESTEP + (ESTEP << 1));
        S_T4:    ring_a = back(ewp, ESTEP << 2);
        default: ring_a = ewp;
    endcase
end

// ------------------------------------------------------------------ the steps
wire p0 = ph == 3'd0, p1 = ph == 3'd1, p2 = ph == 3'd2, p3 = ph == 3'd3, p4 = ph == 3'd4;

initial begin left = 16'd0; right = 16'd0; end

always @(posedge clk) begin
    tick_d <= tick;
    if (tick) begin
        left  <= out_l;
        right <= out_r;
    end
    if (tick_d) begin
        in_v    <= voice;
        on      <= pitch_on;
        inc     <= pitch_inc;
        mf      <= pitch_mf;
        bass_on <= use_bass;
        echo_on <= use_echo;
        run     <= 1'b1;
        step    <= S_TONE;
        ph      <= 3'd0;
    end else if (run) begin
        ph <= p4 ? 3'd0 : ph + 3'd1;
        if (p4) step <= step + 6'd1;

        if (step < S_LFO) begin                    // tone
            if (p2) begin ma <= bq_c; mb <= bq_d; end
            if (p4) begin
                acc <= bq_sum;
                if (bq_last) begin
                    if (step == 6'd4)  begin n0 <= bq_y; res0 <= bq_sum[15:0]; end
                    if (step == 6'd9)  begin n1 <= bq_y; res1 <= bq_sum[15:0]; end
                    if (step == 6'd14) begin
                        n2  <= bq_y;
                        res2 <= bq_sum[15:0];
                        x2  <= x1;   x1  <= x0;
                        y02 <= y01;  y01 <= n0;
                        y12 <= y11;  y11 <= n1;
                        y22 <= y21;  y21 <= bq_y;
                    end
                end
            end
        end

        case (step)
        // ---- the chorus's sine: a parabola, bent into shape
        S_LFO: begin
            if (p0) lfo <= lfo + LFO_STEP;
            if (p2) begin ma <= sx; mb <= 18'sd65536 - sx_abs; end
            if (p4) par <= {mp[31:16], 2'b00};
        end
        S_SQR: begin
            if (p2) begin ma <= par; mb <= par_abs; end
            if (p4) sine <= mp[33:16];             // the square, for a moment
        end
        S_SINE: begin
            if (p2) begin ma <= sine - par; mb <= SINE_FIX; end
            if (p4) sine <= par + $signed(mp[33:16]);
        end
        S_MOD: begin
            if (p2) begin ma <= CH_DEPTH; mb <= sine; end
            if (p4) begin sway <= mp[35:16]; side <= 1'b0; end
        end
        // ---- one side of the chorus
        S_A, S_A + 6'd4: if (p2) ca <= $signed(line_q);
        S_B, S_B + 6'd4: begin
            if (p2) begin ma <= $signed(line_q) - ca; mb <= $signed({10'd0, df}); end
            if (p4) wd <= ca + $signed(mp[25:8]);
        end
        S_DRY, S_DRY + 6'd4: begin
            if (p2) begin ma <= cur; mb <= bass_on ? DRY_B : DRY; end
            if (p4) acc <= {{4{mp[35]}}, mp};
        end
        S_WET, S_WET + 6'd4: begin
            if (p2) begin ma <= wd; mb <= bass_on ? WET_B : WET; end
            if (p4) begin
                if (!side) out_l <= wet_out; else out_r <= wet_out;
                side <= 1'b1;
                if (side) wp <= wp + 10'd1;
            end
        end
        // ---- the bass
        S_PITCH: begin
            if (p0) bstep <= ticks[28:1];
            if ((p1 || p2 || p3) && bstep > BASS_MAX) bstep <= bstep >> 1;
            if (p4) begin
                if (on) begin
                    if (pluck) begin
                        decay <= BASS_START;
                        gap   <= BASS_GAP;
                    end
                    cur_step <= bstep;
                    loud     <= mf;
                    alive    <= BASS_HOLD;
                end else if (alive != 11'd0)
                    alive <= alive - 11'd1;
            end
        end
        S_ENV: if (p2) begin
            if (gap != 11'd0) gap <= gap - 11'd1;
            amp   <= amp_new[25] ? 24'd0 : amp_new[23:0];
            decay <= decay - (decay >> 13);
            bph   <= bph + {4'd0, cur_step};
        end
        S_W0: if (p2) s0 <= bj[9] ? -bq_ext : bq_ext;
        S_W1: begin
            if (p2) begin
                ma <= (bj1[9] ? -bq_ext : bq_ext) - s0;
                mb <= $signed({10'd0, bph[21:14]});
            end
            if (p4) bw <= s0 + $signed(mp[25:8]);
        end
        S_AMP: begin
            if (p2) begin ma <= bw; mb <= $signed({2'b00, amp[23:8]}); end
            if (p4) bu <= mp[32:15];
        end
        S_C0: if (p2) c0 <= bq_ext;
        S_C1: begin
            if (p2) begin ma <= bq_ext - c0; mb <= $signed({12'd0, au[5:0]}); end
            if (p4) bc <= c0 + $signed(mp[23:6]);
        end
        S_LEV: begin
            if (p2) begin ma <= bu[17] ? -bc : bc; mb <= loud ? BASS_LEVEL_MIC : BASS_LEVEL; end
            if (p4 && bass_on) begin
                out_l <= sat16($signed({{5{out_l[15]}}, out_l}) + $signed({{5{bass_out[15]}}, bass_out}));
                out_r <= sat16($signed({{5{out_r[15]}}, out_r}) + $signed({{5{bass_out[15]}}, bass_out}));
            end
        end
        // ---- the echo
        S_SUM: begin
            if (p0) esum <= esum + $signed({{2{middle[15]}}, middle});
            if (p4) begin
                if (ecnt == 2'd3) begin
                    old_l <= new_l;
                    old_r <= new_r;
                end else
                    step <= S_OUT;
            end
        end
        S_T1: begin
            if (p2) begin ma <= ring_q; mb <= EG1; end
            if (p4) acc <= {{4{mp[35]}}, mp};
        end
        S_T3: begin
            if (p2) begin ma <= ring_q; mb <= EG3; end
            if (p4) new_l <= tap_sum[33:16];
        end
        S_T2: begin
            if (p2) begin ma <= ring_q; mb <= EG2; end
            if (p4) acc <= {{4{mp[35]}}, mp};
        end
        S_T4: begin
            if (p2) begin ma <= ring_q; mb <= EG4; end
            if (p4) begin
                new_r <= tap_sum[33:16];
                ewp   <= ewp == ERING - 14'd1 ? 14'd0 : ewp + 14'd1;
                esum  <= 18'sd0;
            end
        end
        S_OUT: begin
            if (p0) ecnt <= ecnt + 2'd1;
            if (p1) begin
                ei_l <= between(old_l, new_l, ecnt);
                ei_r <= between(old_r, new_r, ecnt);
            end
            if (p2) begin
                es1_l <= es1_l + $signed(e1d_l[21:1]);
                es1_r <= es1_r + $signed(e1d_r[21:1]);
            end
            if (p3) begin
                es2_l <= es2_l + $signed(e2d_l[21:1]);
                es2_r <= es2_r + $signed(e2d_r[21:1]);
            end
            if (p4) begin
                if (echo_on) begin
                    out_l <= sat16($signed({{5{out_l[15]}}, out_l}) + $signed({{4{es2_l[20]}}, es2_l[20:4]}));
                    out_r <= sat16($signed({{5{out_r[15]}}, out_r}) + $signed({{4{es2_r[20]}}, es2_r[20:4]}));
                end
                run <= 1'b0;
            end
        end
        default: ;
        endcase
    end
end

endmodule
