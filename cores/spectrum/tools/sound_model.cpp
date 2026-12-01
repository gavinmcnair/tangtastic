// Reference model of the improved sound (rtl/sound.v, rtl/sound_fx.v): integer
// arithmetic, clock for clock where it matters, so its output equals the
// Verilog's sample for sample (sim/sound_test.sh).
//
//   sound_model --tables rtl --edges capture.txt --from S --to S --out prefix
//
// capture.txt: "T-state ear mic tape" per change (tools/sound_capture.lua).
// A T-state is 8 core clocks.  Writes one WAV per setting, prefix_original.wav,
// _clean (mono), _wide, _hollow, _echo, _bass (stereo), and prints how much of
// the time the voice locks, the bass notes and the levels.  With --vectors, also
// prefix.stim (clock, input bits) and prefix.expect (clean, then left and right
// of Wide, Hollow, Echo and Bass, per sample) for the Verilog bench.  --rich
// writes the voice before the effects too.  --stim takes a whole-core run's
// input bits and setting changes; prefix.expect then holds clock, clean, left and
// right as the setting of the moment makes them.
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>

namespace {

// ---------------------------------------------------------------- constants
constexpr int PERIOD = 590;          // core clocks per audio sample
constexpr int DECIM = 59;            // CIC decimation: 10 steps a sample
constexpr int TAPS = 240;
constexpr int PMIN = 1418;           // ticks of 8 clocks: 2.5 kHz
constexpr int PMAX = 88594;          // 40 Hz
constexpr int PBRIGHT = 1772;        // bright voice up to 2 kHz
constexpr int DELAY = 892;           // delay of the Clean path, in ticks
constexpr int TOL = 12;              // ticks of period jitter always allowed
int HTOL = 64;                       // ticks of pulse width jitter allowed (--htol)
int MINAGE = 720;                    // and for at least 15 ms, in samples (--minage)
constexpr int GSTEP = 2;             // fade: 128 samples, 2.7 ms
constexpr int TAPE_HOLD = 1000;      // samples (21 ms) after a tape edge
constexpr int32_t CLAMP = 1 << 26;   // largest phase correction: 1/64 cycle
int NLOCK = 4;                       // periods in a row that agree with the one before (--nlock)

constexpr int BGOOD = 3;             // agreeing periods before the bass takes a pitch

int32_t fir_c[256];
int16_t wave_t[2048];                // bright, mellow; the same two for Hollow
int16_t bass_t[1024];                // bass wave (Q14), soft clip (Q15)
const int width_gain[16] = {89, 149, 186, 212, 231, 243, 251, 255,
                            255, 251, 243, 231, 212, 186, 149, 89};

int sat16(int64_t v) { return v > 32767 ? 32767 : v < -32768 ? -32768 : int(v); }

// ---------------------------------------------------------------- state
struct Sound {
    // low-pass: 3rd order CIC, then the FIR
    uint32_t i1 = 0, i2 = 0, i3 = 0, z1 = 0, z2 = 0, z3 = 0;
    int dcnt = 0;
    int32_t hist[256] = {0};
    int wp = 0;                    // next place to write
    // DC blocker
    int32_t vprev = 0;
    int64_t hp = 0;
    // edge tracker
    int ear_d = 0, mic_d = 0, tape_d = 0;
    int presc = 0;
    uint32_t cnt = 0, hi = 0, p_prev = 0, hi_ref = 0, pv = 0, hcur = 0;
    bool prev_valid = false, dirty = false, locked = false, mic_follow = false;
    int good = 0, thold = 0, g = 0, age = 0;
    uint32_t phase = 0, inc = 0, inc_next = 0;
    bool tick_d = false;           // the clock before was a tick
    // the pitch the bass follows
    uint32_t b_inc = 0;
    bool b_mf = false;
    // statistics
    long edges = 0;

    static uint32_t mask(uint32_t v) { return v & 0x1FFFFF; }   // 21 bits

    // one core clock; ear/mic/tape are the bits during this clock
    void clock(int ear, int mic, int tape, bool tick) {
        // ---- tracker
        const bool rise = ear && !ear_d, fall = !ear && ear_d;
        const bool mchg = mic != mic_d, tchg = tape != tape_d, echg = ear != ear_d;
        const bool tick8 = presc == 7;
        const uint32_t cnt_old = cnt;
        const bool locked_old = locked;
        const bool dirt = dirty || (mchg && !echg) || tchg || thold != 0;

        if (rise) {
            edges++;
            const uint32_t p = cnt_old;
            const uint32_t tol = (p_prev >> 6) + TOL;
            const uint32_t htol = (p_prev >> 8) + HTOL;
            const bool inr = p >= PMIN && p <= PMAX;
            auto dist = [](uint32_t a, uint32_t b) { return a > b ? a - b : b - a; };
            // the pulse width is held against the first period of the run, so a
            // width that creeps (two voices against each other) is caught
            const bool agree = inr && !dirt && prev_valid && dist(p, p_prev) <= tol &&
                               dist(hi, hi_ref) <= htol;
            const int good_new = agree ? std::min(good + 1, 15) : 0;
            const bool same_voice = dist(p, pv) <= (pv >> 6) + TOL;
            const bool lock = good_new >= NLOCK && age >= MINAGE &&
                              (locked || g == 0 || same_voice);
            if (good_new >= BGOOD) {       // inc_next belongs to p_prev still
                b_inc = inc_next;
                b_mf = mchg;
            }
            if (lock) {
                if (!locked && g == 0) {
                    phase = 0;
                } else {
                    int32_t c = int32_t(phase) >> 2;
                    c = std::max(-CLAMP, std::min(CLAMP, c));
                    phase -= uint32_t(c);
                }
                inc = inc_next;
                hcur = hi;
                pv = p;
                mic_follow = mchg;
            } else if (tick8) {
                phase += inc;
            }
            locked = lock;
            good = good_new;
            p_prev = p;
            if (!agree) { hi_ref = hi; age = 0; }
            else if (tick && age < MINAGE) age++;
            prev_valid = inr && !dirt;
            dirty = false;
            // 2^32 / p; the hardware needs 33 clocks, edges are further apart
            if (p >= PMIN && p <= PMAX) inc_next = uint32_t((uint64_t(1) << 32) / p);
            cnt = 0;
            presc = 0;
        } else {
            if (tick8) {
                phase += inc;
                if (cnt < 0x1FFFF) cnt++;
                // the edge that was due has not come
                if ((good != 0 || locked) && cnt_old > p_prev + (p_prev >> 6) + TOL) {
                    locked = false;
                    good = 0;
                    age = 0;
                    prev_valid = false;
                } else if (tick && good != 0 && age < MINAGE) {
                    age++;
                }
            } else if (tick && good != 0 && age < MINAGE) {
                age++;
            }
            if (fall) hi = cnt_old;
            presc = (presc + 1) & 7;
            dirty = dirty || (mchg && !echg) || tchg;
        }
        if (tchg) {
            thold = TAPE_HOLD;
            locked = false;
            good = 0;
            age = 0;
        } else if (tick && thold) {
            thold--;
        }
        ear_d = ear;
        mic_d = mic;
        tape_d = tape;

        // the voice's fade moves one clock after a tick
        const int g_new = locked_old ? std::min(g + GSTEP, 256) : std::max(g - GSTEP, 0);
        if (tick_d) g = g_new;
        tick_d = tick;

        // ---- low-pass front end: the CIC runs on every clock
        const uint32_t u = uint32_t(ear * 4 + mic * 2 + tape);
        const bool dec = tick || dcnt == DECIM - 1;
        if (dec) {
            const uint32_t s = i3;
            const uint32_t c1 = mask(s - z1), c2 = mask(c1 - z2), c3 = mask(c2 - z3);
            z1 = s;
            z2 = c1;
            z3 = c2;
            hist[wp] = int32_t(c3 >> 4);
            wp = (wp + 1) & 255;
        }
        dcnt = dec ? 0 : dcnt + 1;
        const uint32_t n1 = mask(i1 + u), n2 = mask(i2 + i1), n3 = mask(i3 + i2);
        i1 = n1;
        i2 = n2;
        i3 = n3;
    }

    // the output sample, from the state at a tick (after that tick's clock):
    // Clean, and the voice over it with both sets of harmonics
    void sample(uint32_t snap_phase, uint32_t snap_inc, uint32_t snap_h, bool snap_locked,
                bool snap_mf, uint32_t snap_pv, int &clean, int &rich, int &hollow) {
        int64_t acc = 0;
        for (int k = 0; k < TAPS; k++)
            acc += int64_t(fir_c[k]) * hist[(wp - 1 - k) & 255];
        const int32_t v = int32_t(acc >> 19);
        hp += (int64_t(v - vprev) << 10) - (hp >> 10);
        vprev = v;
        // 3/16: a speaker-only tone comes out at -17 dB below full scale
        const int64_t o = hp >> 10;
        clean = sat16((o + (o >> 1)) >> 3);

        // g after this sample's step (clock() applies the same one)
        const int gs = snap_locked ? std::min(g + GSTEP, 256) : std::max(g - GSTEP, 0);

        // the voice
        const uint32_t inci = snap_inc >> 6;
        const uint32_t d32 = uint32_t(uint64_t(snap_h) * inci) << 6;
        const uint32_t late = uint32_t(uint64_t(DELAY) * inci) << 6;
        const uint32_t ph = snap_phase + 0x40000000u - (d32 >> 1) - late;
        const int mellow = snap_pv < PBRIGHT;
        const uint32_t j = ph >> 22;
        const int frac = (ph >> 14) & 255;
        const int lut = width_gain[d32 >> 28];
        const int amp = snap_mf ? lut + (lut >> 1) : lut;
        for (int set = 0; set < 2; set++) {
            auto look = [&](uint32_t i) {  // i: 10 bits, a whole cycle
                const uint32_t idx = (i & 512) ? (~i & 511) : (i & 511);
                const int v = wave_t[set * 1024 + mellow * 512 + idx];
                return (i & 512) ? -v : v;
            };
            const int s0 = look(j), s1 = look((j + 1) & 1023);
            const int w = s0 + ((int64_t(s1 - s0) * frac) >> 8);
            const int voice = sat16((int64_t(w) * amp) >> 8);
            (set ? hollow : rich) = sat16(clean + ((int64_t(voice - clean) * gs) >> 8));
        }
    }
};

// ---------------------------------------------------------------- the effects
// rtl/sound_fx.v, in the same order.  One instance per setting.
constexpr int BQ[3][5] = {          // b0 b1 b2 -a1 -a2, Q16
    {64873, -129746, 64873, 129739, -64216},   // high pass 110 Hz, Q 0.707
    {1245, 2490, 1245, 96957, -36399},   // low pass 2.4 kHz, Q 0.54
    {1431, 2862, 1431, 111439, -51625},   // low pass 2.4 kHz, Q 1.3
};
constexpr uint32_t LFO_STEP = 49161;      // 0.55 Hz
constexpr int CH_BASE = 172215;           // 14 ms, in samples x 256
constexpr int CH_DEPTH = 36903;           // 3 ms
constexpr int SINE_FIX = 14746;           // 0.225: the parabola made a sine
// 0.7 and 0.45, times 1.2 for level (Q16); three quarters of that under the bass
constexpr int DRY = 55050, WET = 35389, DRY_B = 41288, WET_B = 26542;
constexpr uint32_t BASS_MAX = 19665000;   // 220 Hz as a phase step per sample
constexpr int BASS_HOLD = 1200;           // 25 ms the note outlives its pitch
constexpr int BASS_GAP = 1920;            // 40 ms at least between two plucks
constexpr int BASS_START = 21299;         // 0.65 (Q15), falls with 2^13 samples
constexpr int BASS_SUSTAIN = 11469;       // 0.35
constexpr int BASS_LEVEL = 4700, BASS_LEVEL_MIC = 7050;
constexpr int ERING = 9216, ESTEP = 2282; // echo ring at 12 kHz; 190 ms
constexpr int EG[4] = {27525, 15729, 8520, 4588};   // .42 .24 .13 .07 (Q16)

int sat18(int64_t v) { return v > 131071 ? 131071 : v < -131072 ? -131072 : int(v); }

struct Fx {
    bool use_bass, use_echo;
    // tone filter: histories of the input and of each stage, and what was cut off
    int x1 = 0, x2 = 0, y[3][2] = {{0}};
    int64_t res[3] = {0, 0, 0};
    // chorus
    int line[1024] = {0};
    int wp = 0;
    uint32_t lfo = 0;
    // bass
    uint32_t cur_step = 0, bph = 0;
    int alive = 0, gap = 0, level = BASS_LEVEL;
    int32_t decay = 0;             // Q15, with 8 more bits
    int32_t amp = 0;               // Q15, with 8 more bits
    // echo
    int ring[ERING] = {0};
    int ewp = 0, ecnt = 0, esum = 0;
    int eold[2] = {0, 0}, enew[2] = {0, 0}, es1[2] = {0, 0}, es2[2] = {0, 0};
    // statistics
    long notes = 0, clipped = 0;
    bool log_notes = false;
    double at = 0;
    double sq = 0;
    long active = 0;
    int peak = 0;

    Fx(bool b, bool e) : use_bass(b), use_echo(e) {}

    int clip(int64_t v) { if (v != sat16(v)) clipped++; return sat16(v); }

    int bass(bool on, uint32_t inc, bool mf) {
        if (on) {
            // an octave under the lead (folded to 220 Hz or less): 73.75 ticks a sample
            uint32_t step = (inc << 6) + (inc << 3) + inc + (inc >> 1) + (inc >> 2);
            step >>= 1;
            for (int k = 0; k < 3; k++) if (step > BASS_MAX) step >>= 1;
            // folded pitches are compared: a tune that jumps octaves is one note
            const uint32_t d = step > cur_step ? step - cur_step : cur_step - step;
            const bool changed = alive == 0 || d > (cur_step >> 5) + (cur_step >> 7);
            if (changed && (alive == 0 || gap == 0)) {
                decay = BASS_START << 8;
                gap = BASS_GAP;
                notes++;
                if (log_notes)
                    printf("note %.3f %.0f Hz\n", at, step * 48050.8 / 4294967296.0);
            }
            cur_step = step;
            level = mf ? BASS_LEVEL_MIC : BASS_LEVEL;
            alive = BASS_HOLD;
        } else if (alive) {
            alive--;
        }
        if (gap) gap--;
        const int32_t want = alive ? (BASS_SUSTAIN << 8) + decay : 0;
        const int32_t diff = want - amp;
        amp += diff > 0 ? (diff >> 6) + (diff >> 8) : (diff >> 9) + (diff >> 11);
        if (amp < 0) amp = 0;
        decay -= decay >> 13;
        bph += cur_step;
        auto look = [&](uint32_t i) {
            const uint32_t idx = (i & 512) ? (~i & 511) : (i & 511);
            const int v = bass_t[idx];
            return (i & 512) ? -v : v;
        };
        const uint32_t j = bph >> 22;
        const int frac = (bph >> 14) & 255;
        const int s0 = look(j), s1 = look((j + 1) & 1023);
        const int w = s0 + ((int64_t(s1 - s0) * frac) >> 8);
        const int u = int((int64_t(w) * (amp >> 8)) >> 15);
        const int au = u < 0 ? -u : u;
        const int ci = std::min(au >> 6, 510);
        const int c0 = bass_t[512 + ci], c1 = bass_t[512 + ci + 1];
        const int c = c0 + (((c1 - c0) * (au & 63)) >> 6);
        return int((int64_t(u < 0 ? -c : c) * level) >> 15);
    }

    void run(int in, bool on, uint32_t inc, bool mf, int &left, int &right) {
        // ---- tone: three biquads in a row
        int v[4];
        v[0] = in * 4;
        int h1 = x1, h2 = x2;
        for (int n = 0; n < 3; n++) {
            const int64_t acc = res[n] + int64_t(BQ[n][0]) * v[n] + int64_t(BQ[n][1]) * h1 +
                                int64_t(BQ[n][2]) * h2 + int64_t(BQ[n][3]) * y[n][0] +
                                int64_t(BQ[n][4]) * y[n][1];
            v[n + 1] = sat18(acc >> 16);
            res[n] = acc & 0xFFFF;
            h1 = y[n][0];
            h2 = y[n][1];
        }
        x2 = x1;
        x1 = v[0];
        for (int n = 0; n < 3; n++) { y[n][1] = y[n][0]; y[n][0] = v[n + 1]; }
        // ---- chorus: a copy 14 +/- 3 ms late, the sine opposite left and right
        // (kept to 17 bits, so that a difference of two fits the multiplier)
        const int cur = std::max(-65536, std::min(65535, v[3] >> 1));
        line[wp] = cur;
        lfo += LFO_STEP;
        const int sx = int32_t(lfo) >> 15;
        const int ax = sx < 0 ? -sx : sx;
        const int par = int((int64_t(sx) * (65536 - ax)) >> 16);
        const int tri = par * 4;                              // +/- 1, Q16
        const int sqr = int((int64_t(tri) * (tri < 0 ? -tri : tri)) >> 16);
        const int sine = tri + int((int64_t(sqr - tri) * SINE_FIX) >> 16);
        const int mod = int((int64_t(CH_DEPTH) * sine) >> 16);
        int out[2];
        for (int ch = 0; ch < 2; ch++) {
            const int d = ch ? CH_BASE - mod : CH_BASE + mod;
            const int di = d >> 8, df = d & 255;
            const int a = line[(wp - di) & 1023], b = line[(wp - di - 1) & 1023];
            const int wd = a + int((int64_t(b - a) * df) >> 8);
            out[ch] = clip((int64_t(use_bass ? DRY_B : DRY) * cur +
                            int64_t(use_bass ? WET_B : WET) * wd) >> 17);
        }
        wp = (wp + 1) & 1023;
        // ---- bass, on both sides alike
        const int bs = bass(on, inc, mf);
        if (use_bass) for (int ch = 0; ch < 2; ch++) out[ch] = clip(out[ch] + bs);
        // ---- echo: left, right, left, right, 190 ms apart, from the middle
        esum += (out[0] + out[1]) >> 1;
        if (ecnt == 3) {
            ring[ewp] = esum;
            auto tap = [&](int k) { return int64_t(ring[(ewp - k * ESTEP + ERING) % ERING]); };
            eold[0] = enew[0];
            eold[1] = enew[1];
            enew[0] = int((tap(1) * EG[0] + tap(3) * EG[2]) >> 16);
            enew[1] = int((tap(2) * EG[1] + tap(4) * EG[3]) >> 16);
            ewp = (ewp + 1) % ERING;
            esum = 0;
        }
        const int q = (ecnt + 1) & 3;
        ecnt = q;
        for (int ch = 0; ch < 2; ch++) {
            const int e = eold[ch] + (((enew[ch] - eold[ch]) * q) >> 2);
            es1[ch] += (e * 4 - es1[ch]) >> 1;
            es2[ch] += (es1[ch] - es2[ch]) >> 1;
            if (use_echo) out[ch] = clip(out[ch] + (es2[ch] >> 4));
        }
        left = out[0];
        right = out[1];
        for (int ch = 0; ch < 2; ch++) peak = std::max(peak, std::abs(out[ch]));
        if (std::abs(left) > 65) { sq += double(left) * left; active++; }
    }
};

// ---------------------------------------------------------------- files
void load_table(const std::string &path, int base, int bits, std::vector<int> &out, size_t n) {
    FILE *f = fopen(path.c_str(), "r");
    if (!f) { perror(path.c_str()); exit(1); }
    char word[64];
    while (out.size() < n && fscanf(f, "%63s", word) == 1) {
        const unsigned v = unsigned(strtoul(word, nullptr, base));
        out.push_back((v & (1u << (bits - 1))) ? int(v) - (1 << bits) : int(v));
    }
    fclose(f);
    if (out.size() != n) { fprintf(stderr, "short table %s\n", path.c_str()); exit(1); }
}

void wav(const std::string &path, const std::vector<int16_t> &d, int channels = 1) {
    FILE *f = fopen(path.c_str(), "wb");
    if (!f) { perror(path.c_str()); exit(1); }
    const uint32_t rate = 48051, bytes = uint32_t(d.size() * 2);
    auto u32 = [&](uint32_t v) { fwrite(&v, 4, 1, f); };
    auto u16 = [&](uint16_t v) { fwrite(&v, 2, 1, f); };
    fwrite("RIFF", 4, 1, f); u32(36 + bytes); fwrite("WAVEfmt ", 8, 1, f);
    u32(16); u16(1); u16(channels); u32(rate); u32(rate * 2 * channels);
    u16(2 * channels); u16(16);
    fwrite("data", 4, 1, f); u32(bytes);
    fwrite(d.data(), 2, d.size(), f);
    fclose(f);
}

struct Change { uint64_t clk; int ear, mic, tape; };

}  // namespace

int main(int argc, char **argv) {
    std::string tables = "rtl", edges, out;
    double from = 0, to = 1e9;
    bool vectors = false, trace = false, keep_rich = false, notes = false;
    std::string stim;              // the whole-core bench's capture, in clocks
    long tick_phase = PERIOD - 1;
    uint64_t first_tick = 0;       // a core's run: no sample before its first
    for (int i = 1; i < argc; i++) {
        const std::string a = argv[i];
        auto next = [&]() { if (i + 1 >= argc) exit(2); return std::string(argv[++i]); };
        if (a == "--tables") tables = next();
        else if (a == "--edges") edges = next();
        else if (a == "--from") from = atof(next().c_str());
        else if (a == "--to") to = atof(next().c_str());
        else if (a == "--out") out = next();
        else if (a == "--nlock") NLOCK = atoi(next().c_str());
        else if (a == "--vectors") vectors = true;
        else if (a == "--minage") MINAGE = atoi(next().c_str());
        else if (a == "--htol") HTOL = atoi(next().c_str());
        else if (a == "--trace") trace = true;
        else if (a == "--rich") keep_rich = true;
        else if (a == "--notes") notes = true;
        else if (a == "--stim") stim = next();
        else { fprintf(stderr, "unknown option %s\n", a.c_str()); return 2; }
    }
    std::vector<int> t;
    load_table(tables + "/sound_fir.mem", 2, 18, t, 256);
    for (int i = 0; i < 256; i++) fir_c[i] = t[i];
    t.clear();
    load_table(tables + "/sound_wave.hex", 16, 16, t, 2048);
    for (int i = 0; i < 2048; i++) wave_t[i] = int16_t(t[i]);
    t.clear();
    load_table(tables + "/sound_bass.hex", 16, 16, t, 1024);
    for (int i = 0; i < 1024; i++) bass_t[i] = int16_t(t[i]);

    // the capture, as changes in core clocks counted from --from
    std::vector<Change> ch;
    uint64_t stim_clocks = 0;
    std::vector<std::pair<uint64_t, int>> modes;   // the setting from this clock on
    if (!stim.empty()) {  // "clock bits" and "mode clock M" lines, then "end N first_tick T"
        FILE *f = fopen(stim.c_str(), "r");
        if (!f) { perror(stim.c_str()); return 1; }
        char line[128];
        unsigned long long a, b;
        int bits;
        while (fgets(line, sizeof line, f)) {
            if (sscanf(line, "end %llu first_tick %llu", &a, &b) == 2) {
                stim_clocks = a;
                tick_phase = long(b % PERIOD);
                first_tick = b;
                vectors = true;
            } else if (sscanf(line, "mode %llu %d", &a, &bits) == 2) {
                modes.push_back({a, bits});
            } else if (sscanf(line, "%llu %d", &a, &bits) == 2)
                ch.push_back({a, (bits >> 2) & 1, (bits >> 1) & 1, bits & 1});
        }
        fclose(f);
        from = 0;
    } else {
        FILE *f = fopen(edges.c_str(), "r");
        if (!f) { perror(edges.c_str()); return 1; }
        unsigned long long ts;
        int e, m, p;
        Change start{0, 0, 0, 0};
        const uint64_t t0 = uint64_t(from * 3500000.0);
        uint64_t last = 0;
        while (fscanf(f, "%llu %d %d %d", &ts, &e, &m, &p) == 4) {
            last = ts;
            if (ts < t0) { start = {0, e, m, p}; continue; }
            if (double(ts) >= to * 3500000.0) break;
            ch.push_back({(ts - t0) * 8, e, m, p});
        }
        fclose(f);
        ch.insert(ch.begin(), start);
        if (to > 1e8) to = double(last) / 3500000.0 + 0.1;
    }
    const uint64_t clocks = stim.empty() ? uint64_t((to - from) * 3500000.0) * 8 : stim_clocks;

    Sound s;
    std::vector<int16_t> o_orig, o_clean, o_rich, o_fx[4];
    const char *fx_name[4] = {"wide", "hollow", "echo", "bass"};
    std::vector<Fx> fx = {Fx(false, false), Fx(false, false), Fx(false, true), Fx(true, true)};
    int rich_prev = 0, hollow_prev = 0;
    // --stim: one more copy that follows the run's setting, as the hardware's does
    Fx follow(false, false);
    int follow_prev = 0, mode = 0;
    size_t mk = 0;
    fx[3].log_notes = notes;
    FILE *fs = nullptr, *fe = nullptr;
    if (vectors && stim.empty()) {
        fs = fopen((out + ".stim").c_str(), "w");
        fprintf(fs, "%llu\n", (unsigned long long)clocks);
        for (auto &c : ch)
            fprintf(fs, "%llu %d\n", (unsigned long long)c.clk, c.ear * 4 + c.mic * 2 + c.tape);
    }
    if (vectors) fe = fopen((out + ".expect").c_str(), "w");
    size_t k = 0;
    int ear = 0, mic = 0, tape = 0;
    long n = 0, n_sound = 0, n_locked = 0, n_full = 0, n_lock_sound = 0, locks = 0;
    long quiet_for = 1 << 30, last_edges = 1;
    int mixed_ear = 0, mixed_mic = 0, mixed_tape = 0;
    bool was_locked = false;
    for (uint64_t c = 0; c < clocks; c++) {
        while (k < ch.size() && ch[k].clk <= c) {
            ear = ch[k].ear; mic = ch[k].mic; tape = ch[k].tape; k++;
        }
        const bool tick = long(c % PERIOD) == tick_phase && c >= first_tick;
        // today's output: the bits, as sampled half a period after the tick
        if (c % PERIOD == PERIOD / 2 - 1) {
            mixed_ear = ear; mixed_mic = mic; mixed_tape = tape;
        }
        s.clock(ear, mic, tape, tick);
        if (!tick) continue;
        // the voice's inputs as they stand after the tick's clock
        int clean, rich, hollow;
        s.sample(s.phase, s.inc, s.hcur, s.locked, s.mic_follow, s.pv, clean, rich, hollow);
        // the effects work on the voice of the sample before, as the hardware does
        int l[4], r[4];
        fx[3].at = o_orig.size() * 590 / 28350000.0;
        for (int m = 0; m < 4; m++) {
            fx[m].run(m == 1 ? hollow_prev : rich_prev, s.good >= BGOOD, s.b_inc, s.b_mf,
                      l[m], r[m]);
            o_fx[m].push_back(int16_t(l[m]));
            o_fx[m].push_back(int16_t(r[m]));
        }
        rich_prev = rich;
        hollow_prev = hollow;
        int fl = 0, fr = 0;
        if (!stim.empty()) {       // the setting as the clock after the tick sees it
            while (mk < modes.size() && modes[mk].first <= c + 1) mode = modes[mk++].second;
            follow.use_bass = mode == 5;
            follow.use_echo = mode == 4 || mode == 5;
            follow.run(follow_prev, s.good >= BGOOD, s.b_inc, s.b_mf, fl, fr);
            follow_prev = mode == 3 ? hollow : rich;
        }
        o_orig.push_back(int16_t((mixed_ear << 10) | (mixed_mic << 9) | (mixed_tape << 8)));
        o_clean.push_back(int16_t(clean));
        o_rich.push_back(int16_t(rich));
        if (fe && !stim.empty()) {
            fprintf(fe, "%llu %d %d %d\n", (unsigned long long)c, clean, fl, fr);
        } else if (fe) {
            fprintf(fe, "%d", clean);
            for (int m = 0; m < 4; m++) fprintf(fe, " %d %d", l[m], r[m]);
            fputc('\n', fe);
        }
        // statistics: "sounding" = any input change in the last 20 ms
        n++;
        if (k != last_edges) { quiet_for = 0; last_edges = long(k); }
        else quiet_for++;
        const bool sounding = quiet_for < 961;
        if (sounding) n_sound++;
        if (s.g > 128) { n_locked++; if (sounding) n_lock_sound++; }
        if (s.g == 256) n_full++;
        if (s.locked && !was_locked) locks++;
        was_locked = s.locked;
        if (trace && n % 48 == 0)
            printf("t %.3f locked %d g %d pv %u good %d\n", from + n * 590 / 28350000.0,
                   s.locked, s.g, s.pv, s.good);
    }
    if (fs) fclose(fs);
    if (fe) fclose(fe);
    wav(out + "_original.wav", o_orig);
    wav(out + "_clean.wav", o_clean);
    if (keep_rich) wav(out + "_rich.wav", o_rich);
    for (int m = 0; m < 4; m++) wav(out + "_" + fx_name[m] + ".wav", o_fx[m], 2);
    const double sec = 590 / 28350000.0;
    printf("%s: %.1f s, sounding %.1f s, voice heard %.1f s = %.0f %% of the sounding time "
           "(fully faded in %.0f %%), %ld locks (%.1f a second of sound)\n",
           out.substr(out.rfind('/') + 1).c_str(), n * sec, n_sound * sec, n_locked * sec,
           n_sound ? 100.0 * n_lock_sound / n_sound : 0.0,
           n_sound ? 100.0 * n_full / n_sound : 0.0, locks,
           n_sound ? locks / (n_sound * sec) : 0.0);
    printf("   levels (dBFS RMS of what sounds / peak):");
    for (int m = 0; m < 4; m++)
        printf(" %s %.1f/%.1f%s", fx_name[m],
               fx[m].active ? 10 * log10(fx[m].sq / fx[m].active / (32768.0 * 32768.0)) : -99.0,
               fx[m].peak ? 20 * log10(fx[m].peak / 32768.0) : -99.0,
               fx[m].clipped ? " CLIPPED" : "");
    printf("; bass notes %ld\n", fx[3].notes);
    return 0;
}
