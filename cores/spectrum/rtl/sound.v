// The improved sound of the F12 setting "Sound": Original, Clean, Wide, Hollow,
// Echo, Bass (mode 0 to 5).  "Original" does not pass through here at all
// (zxspectrum.sv chooses).
//
// tools/sound_model.cpp is the same arithmetic in C++ and sim/sound_test.sh
// holds this module and sound_fx.v to it sample for sample; change them
// together.
//
// Clean: the three speaker bits (speaker 4, mic 2, tape 1, today's weights) are
//   low-passed from the core clock to 48 kHz: a third order CIC to 480.5 kHz,
//   a 240 tap FIR to 48.05 kHz, then a 7.5 Hz high pass to centre it.
// Voice: the speaker bit's periods are timed.  When four periods in a row agree
//   with the one before (and the pulse width holds), for 15 ms at least, a
//   wavetable voice of that pitch, held in phase by every edge, is faded in
//   over Clean (2.7 ms); anything else fades it out again.  Its harmonics are
//   a second, odd set for "Hollow".
// Wide, Hollow, Echo, Bass: that voice through sound_fx.v, in stereo.
//
// `tick` is one clock long, once per output sample, every 590 clocks.  clean,
// left and right change on a tick and hold: they are what was computed since the
// tick before, so a reader half a period later (the HDMI side) sees them still.
module sound (
    input              clk,
    input              tick,
    input              ear,
    input              mic,
    input              tape,
    input      [2:0]   mode,
    output     [15:0]  clean,
    output     [15:0]  left,          // modes 2 to 5
    output     [15:0]  right
);

localparam [5:0]  DECIM  = 6'd59;           // 10 CIC outputs in 590 clocks
localparam [7:0]  TAPS   = 8'd240;
localparam [16:0] PMIN   = 17'd1418;        // in ticks of 8 clocks: 2.5 kHz
localparam [16:0] PMAX   = 17'd88594;       // 40 Hz
localparam [16:0] PBRIGHT= 17'd1772;        // bright voice up to 2 kHz
localparam [17:0] DELAY  = 18'd892;         // delay of the Clean path, ticks
localparam [3:0]  NLOCK  = 4'd4;            // agreeing periods needed
localparam [9:0]  MINAGE = 10'd720;         // and 15 ms of them, in samples
localparam [9:0]  TAPE_HOLD = 10'd1000;     // 21 ms
localparam [16:0] TOL    = 17'd12;
localparam [16:0] HTOL   = 17'd64;
localparam signed [31:0] CLAMP = 32'sd67108864;   // 1/64 cycle
localparam [3:0]  BGOOD  = 4'd3;            // agreeing periods for the bass

// --------------------------------------------------------------- edge tracker
reg        ear_d = 1'b0, mic_d = 1'b0, tape_d = 1'b0;
reg [2:0]  presc = 3'd0;
reg [16:0] cnt = 17'd0, hi = 17'd0, p_prev = 17'd0, hi_ref = 17'd0;
reg [16:0] pv = 17'd0, hcur = 17'd0;
reg        prev_valid = 1'b0, dirty = 1'b0, locked = 1'b0, mic_follow = 1'b0;
reg [3:0]  good = 4'd0;
reg [9:0]  thold = 10'd0, age = 10'd0;
reg [8:0]  g = 9'd0;
reg [31:0] phase = 32'd0;
reg [21:0] inc = 22'd0, inc_next = 22'd0;
reg        tick_d = 1'b0;
reg [21:0] b_inc = 22'd0;                   // the pitch the bass follows
reg        b_mf = 1'b0;

wire rise  = ear && !ear_d;
wire fall  = !ear && ear_d;
wire echg  = ear != ear_d;
wire mchg  = mic != mic_d;
wire tchg  = tape != tape_d;
wire tick8 = presc == 3'd7;
wire dirt  = dirty || (mchg && !echg) || tchg || thold != 10'd0;

function [16:0] apart(input [16:0] a, input [16:0] b);
    apart = a > b ? a - b : b - a;
endfunction

wire [16:0] tol    = (p_prev >> 6) + TOL;
wire [16:0] htol   = (p_prev >> 8) + HTOL;
wire        in_rng = cnt >= PMIN && cnt <= PMAX;
wire        agree  = in_rng && !dirt && prev_valid && apart(cnt, p_prev) <= tol &&
                     apart(hi, hi_ref) <= htol;
wire [3:0]  good_new = !agree ? 4'd0 : good == 4'd15 ? 4'd15 : good + 4'd1;
wire        same_voice = apart(cnt, pv) <= (pv >> 6) + TOL;
wire        lock   = good_new >= NLOCK && age >= MINAGE &&
                     (locked || g == 9'd0 || same_voice);
wire        overdue = (good != 4'd0 || locked) && {1'b0, cnt} > {1'b0, p_prev} + {1'b0, tol};

wire signed [31:0] corr_raw = $signed(phase) >>> 2;
wire signed [31:0] corr = corr_raw > CLAMP ? CLAMP : corr_raw < -CLAMP ? -CLAMP : corr_raw;

// 2^32 / period, one bit a clock (33 clocks; periods in range are far longer)
reg        div_run = 1'b0;
reg [5:0]  div_n = 6'd0;
reg [16:0] div_d = 17'd0;
reg [17:0] div_r = 18'd0;
reg [21:0] div_q = 22'd0;
// the dividend is a one followed by 32 zeros; its first bit goes in at n = 32
wire [18:0] div_sh  = {div_r, div_n == 6'd32};
wire        div_ge  = div_sh >= {2'b00, div_d};
wire [18:0] div_sub = div_sh - {2'b00, div_d};

always @(posedge clk) begin
    if (div_run) begin
        div_r <= div_ge ? div_sub[17:0] : div_sh[17:0];
        div_q <= {div_q[20:0], div_ge};
        if (div_n == 6'd0) begin
            div_run  <= 1'b0;
            inc_next <= {div_q[20:0], div_ge};
        end else
            div_n <= div_n - 6'd1;
    end
    if (rise && in_rng) begin
        div_run <= 1'b1;
        div_n   <= 6'd32;
        div_d   <= cnt;
        div_r   <= 18'd0;
        div_q   <= 22'd0;
    end

    if (rise) begin
        if (good_new >= BGOOD) begin       // inc_next belongs to p_prev still
            b_inc <= inc_next;
            b_mf  <= mchg;
        end
        if (lock) begin
            if (!locked && g == 9'd0) phase <= 32'd0;
            else phase <= phase - corr;
            inc        <= inc_next;
            hcur       <= hi;
            pv         <= cnt;
            mic_follow <= mchg;
        end else if (tick8)
            phase <= phase + {10'd0, inc};
        locked <= lock;
        good   <= good_new;
        p_prev <= cnt;
        if (!agree) begin
            hi_ref <= hi;
            age    <= 10'd0;
        end else if (tick && age < MINAGE)
            age <= age + 10'd1;
        prev_valid <= in_rng && !dirt;
        dirty <= 1'b0;
        cnt   <= 17'd0;
        presc <= 3'd0;
    end else begin
        if (tick8) begin
            phase <= phase + {10'd0, inc};
            if (cnt != 17'h1FFFF) cnt <= cnt + 17'd1;
        end
        if (tick8 && overdue) begin        // the edge that was due has not come
            locked     <= 1'b0;
            good       <= 4'd0;
            age        <= 10'd0;
            prev_valid <= 1'b0;
        end else if (tick && good != 4'd0 && age < MINAGE)
            age <= age + 10'd1;
        if (fall) hi <= cnt;
        presc <= presc + 3'd1;
        dirty <= dirty || (mchg && !echg) || tchg;
    end
    if (tchg) begin
        thold  <= TAPE_HOLD;
        locked <= 1'b0;
        good   <= 4'd0;
        age    <= 10'd0;
    end else if (tick && thold != 10'd0)
        thold <= thold - 10'd1;
    ear_d  <= ear;
    mic_d  <= mic;
    tape_d <= tape;

    // the voice's fade: 128 samples from silent to full
    if (tick_d)
        g <= locked ? (g >= 9'd254 ? 9'd256 : g + 9'd2) : (g <= 9'd2 ? 9'd0 : g - 9'd2);
    tick_d <= tick;
end

// ------------------------------------------------- CIC: every clock, to 480.5 kHz
wire [2:0]  u = {ear, mic, tape};          // 4 ear + 2 mic + tape
reg [20:0] i1 = 21'd0, i2 = 21'd0, i3 = 21'd0;
reg [20:0] s_r = 21'd0, z1 = 21'd0, z2 = 21'd0, z3 = 21'd0, c1 = 21'd0, c2 = 21'd0;
reg [5:0]  dcnt = 6'd0;
reg [2:0]  comb_v = 3'd0;
wire       dec = tick || dcnt == DECIM - 6'd1;
wire [20:0] c3 = c2 - z3;

reg [17:0] hist [0:255];
reg [7:0]  wp = 8'd0;
reg [17:0] hist_q;
reg [7:0]  hist_ra;
integer    n;
initial for (n = 0; n < 256; n = n + 1) hist[n] = 18'd0;

always @(posedge clk) begin
    i1 <= i1 + {18'd0, u};
    i2 <= i2 + i1;
    i3 <= i3 + i2;
    dcnt <= dec ? 6'd0 : dcnt + 6'd1;
    if (dec) s_r <= i3;
    comb_v <= {comb_v[1:0], dec};
    if (comb_v[0]) begin c1 <= s_r - z1; z1 <= s_r; end
    if (comb_v[1]) begin c2 <= c1 - z2;  z2 <= c1;  end
    if (comb_v[2]) begin z3 <= c2; wp <= wp + 8'd1; end
end

always @(posedge clk) begin
    if (comb_v[2]) hist[wp] <= {1'b0, c3[20:4]};
    hist_q <= hist[hist_ra];
end

// ------------------------------------------------------------------- tables
reg [17:0] coef [0:255];
reg [15:0] wave [0:2047];
initial $readmemb("sound_fir.mem", coef);
initial $readmemh("sound_wave.hex", wave);
reg [7:0]  coef_a;
reg [17:0] coef_q;
reg [10:0] wave_a;
reg [15:0] wave_q;
always @(posedge clk) coef_q <= coef[coef_a];
always @(posedge clk) wave_q <= wave[wave_a];

// ------------------------------------------- one sample: one shared multiplier
reg signed [17:0] ma = 18'sd0, mb = 18'sd0;
reg signed [35:0] mp = 36'sd0;
always @(posedge clk) mp <= ma * mb;

function signed [15:0] sat16(input signed [27:0] v);
    sat16 = v > 28'sd32767 ? 16'sd32767 : v < -28'sd32768 ? -16'sd32768 : v[15:0];
endfunction

function [8:0] width_gain(input [3:0] d);
    case (d[3] ? ~d[2:0] : d[2:0])         // symmetric about half
        3'd0: width_gain = 9'd89;
        3'd1: width_gain = 9'd149;
        3'd2: width_gain = 9'd186;
        3'd3: width_gain = 9'd212;
        3'd4: width_gain = 9'd231;
        3'd5: width_gain = 9'd243;
        3'd6: width_gain = 9'd251;
        3'd7: width_gain = 9'd255;
    endcase
endfunction

localparam [4:0] S_IDLE = 5'd0,  S_SNAP = 5'd1,  S_WAIT = 5'd2,  S_FIR = 5'd3,
                 S_HP   = 5'd4,  S_CL   = 5'd5,  S_M1   = 5'd6,  S_M1W  = 5'd7,
                 S_M2   = 5'd8,  S_M2W  = 5'd9,  S_PH   = 5'd10, S_R0   = 5'd11,
                 S_R1   = 5'd12, S_R2   = 5'd13, S_M3   = 5'd14, S_M3W  = 5'd15,
                 S_W    = 5'd16, S_M4   = 5'd17, S_M4W  = 5'd18, S_V    = 5'd19,
                 S_M5   = 5'd20, S_M5W  = 5'd21, S_OUT  = 5'd22, S_M1M  = 5'd23,
                 S_M2M  = 5'd24, S_M3M  = 5'd25, S_M4M  = 5'd26, S_M5M  = 5'd27;
reg [4:0]  state = S_IDLE;

reg [31:0] sn_phase = 32'd0;
reg [21:0] sn_inc = 22'd0;
reg [16:0] sn_h = 17'd0;
reg        sn_locked = 1'b0, sn_mf = 1'b0, sn_mellow = 1'b0, sn_hollow = 1'b0;
reg [8:0]  sn_g = 9'd0;

reg [2:0]  wcnt = 3'd0;
reg [7:0]  k = 8'd0, newest = 8'd0;
reg [3:0]  pipe = 4'd0;                    // a tap on its way to the accumulator
reg signed [39:0] acc = 40'sd0;
reg signed [20:0] vprev = 21'sd0;
reg signed [31:0] hp = 32'sd0;
reg signed [15:0] clean_r = 16'sd0, rich_r = 16'sd0, voice = 16'sd0;
reg [15:0] clean_o = 16'd0, rich_o = 16'd0;
assign clean = clean_o;
reg [31:0] d32 = 32'd0, ph = 32'd0;
reg signed [16:0] s0 = 17'sd0, w = 17'sd0;

wire signed [20:0] v = acc[39:19];
wire signed [31:0] hp_step = $signed({{11{v[20]}}, v} - {{11{vprev[20]}}, vprev}) <<< 10;
wire signed [21:0] o = hp[31:10];
wire signed [22:0] o3 = {o[21], o} + {{2{o[21]}}, o[21:1]};

wire [15:0] inci = sn_inc[21:6];
wire [9:0]  j  = ph[31:22];
wire [9:0]  j1 = ph[31:22] + 10'd1;
wire [7:0]  frac = ph[21:14];
function [10:0] waddr(input hollow, input mellow, input [9:0] x);
    waddr = {hollow, mellow, x[9] ? ~x[8:0] : x[8:0]};
endfunction
wire signed [16:0] wq_ext = {wave_q[15], wave_q};
wire [8:0]  lut = width_gain(d32[31:28]);
wire [9:0]  amp = sn_mf ? {1'b0, lut} + {2'b00, lut[8:1]} : {1'b0, lut};

always @(*) begin
    hist_ra = newest - k;
    coef_a  = k;
    case (state)
        S_R1:    wave_a = waddr(sn_hollow, sn_mellow, j1);
        default: wave_a = waddr(sn_hollow, sn_mellow, j);
    endcase
end

always @(posedge clk) begin
    if (tick) begin
        clean_o <= clean_r;
        rich_o  <= rich_r;
    end
    case (state)
    S_IDLE: if (tick) state <= S_SNAP;
    S_SNAP: begin                          // the state as the tick left it
        sn_phase  <= phase;
        sn_inc    <= inc;
        sn_h      <= hcur;
        sn_locked <= locked;
        sn_mf     <= mic_follow;
        sn_mellow <= pv < PBRIGHT;
        sn_hollow <= mode == 3'd3;
        sn_g      <= locked ? (g >= 9'd254 ? 9'd256 : g + 9'd2)
                            : (g <= 9'd2 ? 9'd0 : g - 9'd2);
        wcnt  <= 3'd4;
        state <= S_WAIT;
    end
    S_WAIT: begin                          // the tick's CIC output reaches hist
        wcnt <= wcnt - 3'd1;
        if (wcnt == 3'd0) begin
            newest <= wp - 8'd1;
            k      <= 8'd0;
            pipe   <= 4'd0;
            acc    <= 40'sd0;
            state  <= S_FIR;
        end
    end
    S_FIR: begin
        // issue address k -> memories -> operands -> product -> sum
        pipe <= {pipe[2:0], k < TAPS};
        if (k < TAPS) k <= k + 8'd1;
        ma <= $signed(hist_q);
        mb <= $signed(coef_q);
        if (pipe[2]) acc <= acc + {{4{mp[35]}}, mp};
        if (k >= TAPS && pipe == 4'd0) state <= S_HP;
    end
    S_HP: begin
        hp    <= hp + hp_step - (hp >>> 10);
        vprev <= v;
        state <= S_CL;
    end
    S_CL: begin                            // 3/16, saturated
        clean_r <= sat16($signed({{5{o3[22]}}, o3}) >>> 3);
        state <= S_M1;
    end
    // d32 = pulse width x increment: where in the period the pulse ends
    S_M1:  begin ma <= $signed({1'b0, sn_h}); mb <= $signed({2'b00, inci}); state <= S_M1W; end
    S_M1W: state <= S_M1M;
    S_M1M: begin d32 <= {mp[25:0], 6'd0}; state <= S_M2; end
    // the voice's phase: a quarter on, less half the pulse and Clean's delay
    S_M2:  begin ma <= $signed(DELAY); mb <= $signed({2'b00, inci}); state <= S_M2W; end
    S_M2W: state <= S_M2M;
    S_M2M: begin
        ph <= sn_phase + 32'h4000_0000 - {1'b0, d32[31:1]} - {mp[25:0], 6'd0};
        state <= S_R0;
    end
    S_R0:  state <= S_R1;                  // address j
    S_R1:  begin                           // address j+1; j's point arrives
        s0 <= j[9] ? -wq_ext : wq_ext;
        state <= S_R2;
    end
    S_R2:  begin
        ma <= (j1[9] ? -wq_ext : wq_ext) - s0;
        mb <= $signed({10'd0, frac});
        state <= S_M3W;
    end
    S_M3W: state <= S_M3M;
    S_M3M: begin w <= s0 + $signed(mp[24:8]); state <= S_M4; end
    S_M4:  begin ma <= w; mb <= $signed({8'd0, amp}); state <= S_M4W; end
    S_M4W: state <= S_M4M;
    S_M4M: begin voice <= sat16($signed(mp[35:8])); state <= S_M5; end
    S_M5:  begin
        ma <= {{2{voice[15]}}, voice} - {{2{clean_r[15]}}, clean_r};
        mb <= $signed({9'd0, sn_g});
        state <= S_M5W;
    end
    S_M5W: state <= S_M5M;
    S_M5M: begin
        rich_r <= sat16($signed({{12{clean_r[15]}}, clean_r}) + $signed(mp[35:8]));
        state <= S_IDLE;
    end
    default: state <= S_IDLE;
    endcase
end

// ------------------------------------------------------------------ effects
sound_fx fx (
    .clk(clk),
    .tick(tick),
    .voice(rich_o),
    .pitch_on(good >= BGOOD),
    .pitch_inc(b_inc),
    .pitch_mf(b_mf),
    .use_bass(mode == 3'd5),
    .use_echo(mode == 3'd4 || mode == 3'd5),
    .left(left),
    .right(right)
);

endmodule
