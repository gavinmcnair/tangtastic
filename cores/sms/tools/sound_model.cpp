// Stage 1 model of switchable better sound for the Master System / Game Gear
// core: WAV files to choose by ear.  Floating point; no Verilog exists yet.
// The effects are those of the BBC core as built (bbc/tools/sound_model.cpp and
// sound_ucode.py: channels left, middle, right, noise through the effects),
// the chip is this core's (upstream/engine/jt89, 3.579545 MHz / 16, Game Gear
// stereo).  It writes files and plays nothing.
//
//   c++ -O2 -std=c++17 -o MODEL tools/sound_model.cpp
//   MODEL psg WRITES.txt start seconds OUTDIR NAME
//   MODEL fm  CORE.wav FM.log start seconds OUTDIR NAME
//
// psg: WRITES.txt is "seconds port value" (sim/sound/capture.sh).  Original is
// the core's output: the chip's value at each 48 kHz instant, unfiltered.
// fm: CORE.wav is the console's sound from the game bench with the real FM
// netlist and the game having switched the tone chip off (sim/out/fm/*); it is
// Original and the effects' input.  FM.log is the bench's --fmlog (the bass
// takes its note from the FM registers).
//
// Writes OUTDIR/NAME_{1_original,2_echo,3_bass}.wav and, in OUTDIR/extras/,
// NAME_{clean,wide,hollow}.wav (psg) or NAME_echo_soft.wav (fm).  All files
// are brought to the same loudness (-17 dBFS) so that they can be compared.
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <string>
#include <vector>
#include <sys/stat.h>

using std::vector;
static const double FS = 48000.0, PI = 3.14159265358979323846;
static const double CLOCK = 3579545.0, TICK = CLOCK / 16;   // 223.7 kHz

// ------------------------------------------------ the chip, as jt89 in the core
static const int DAC[16] = {255, 203, 161, 128, 102, 81, 64, 51, 40, 32, 26, 20, 16, 13, 10, 0};
struct Chip {
    int period[3] = {0, 0, 0}, att[4] = {15, 15, 15, 15}, ctrl = 4, reg = 0, mux = 0xFF;
    int cnt[3] = {0, 0, 0}, out[3] = {0, 0, 0}, ncnt = 0, lfsr = 0x8000;
    void write(int b) {
        if (b & 0x80) reg = (b >> 4) & 7;
        if (reg & 1) att[reg >> 1] = b & 15;
        else if (reg == 6) ctrl = b & 7;
        else if (b & 0x80) period[reg >> 1] = (period[reg >> 1] & 0x3F0) | (b & 15);
        else period[reg >> 1] = (period[reg >> 1] & 15) | ((b & 0x3F) << 4);
        if ((b >> 4) == 14) lfsr = 0x8000;
    }
    bool flat(int c) const { return period[c] < 6; }      // held level: sample playback
    void tick() {
        for (int c = 0; c < 3; c++) {
            if (flat(c)) out[c] = 1;
            else if (cnt[c] == 1) { cnt[c] = period[c]; out[c] ^= 1; }
            else cnt[c] = (cnt[c] - 1) & 1023;
        }
        if (ncnt == 1) {
            static const int RATE[3] = {0x20, 0x40, 0x80};
            ncnt = (ctrl & 3) < 3 ? RATE[ctrl & 3] : period[2] ? period[2] * 2 : 2;
            int fb = (ctrl & 4) ? ((lfsr ^ (lfsr >> 3)) & 1) : (lfsr & 1);
            lfsr = lfsr ? (lfsr >> 1) | (fb << 15) : 0x8000;
        } else ncnt = (ncnt - 1) & 2047;
    }
    // a channel's amplitude in output units (the core: chip value x 16)
    double level(int c) const { return DAC[att[c]] * 16.0; }
    double value(int c) const {
        return c < 3 ? (out[c] ? level(c) : -level(c)) : (lfsr & 1) ? level(3) : -level(3);
    }
    bool left(int c) const { return mux >> (4 + c) & 1; }
    bool right(int c) const { return mux >> c & 1; }
};

// ------------------------------------------------ filters and tables (as BBC)
struct Biquad {
    double b0, b1, b2, a1, a2, x1 = 0, x2 = 0, y1 = 0, y2 = 0;
    Biquad(double f, bool hp, double q = 0.7071) {
        double w = 2 * PI * f / FS, c = cos(w), al = sin(w) / (2 * q), a0 = 1 + al;
        b0 = (hp ? (1 + c) / 2 : (1 - c) / 2) / a0;
        b1 = (hp ? -(1 + c) : (1 - c)) / a0;
        b2 = b0; a1 = -2 * c / a0; a2 = (1 - al) / a0;
    }
    double operator()(double v) {
        double o = b0 * v + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2;
        x2 = x1; x1 = v; y2 = y1; y1 = o;
        return o;
    }
};
struct Soft {                       // 110 Hz high pass, fourth order 2.4 kHz low pass
    Biquad h{110, true}, a{2400, false, 0.54}, b{2400, false, 1.3};
    double operator()(double v) { return b(a(h(v))); }
};
struct Band {                       // what goes round the effects: 30 Hz to hi
    Biquad h{30, true}, l;
    Band(double hi) : l(hi, false) {}
    double operator()(double v) { return l(h(v)); }
};
static vector<double> table(const vector<double>& harm) {   // 1024 points, RMS 1
    double p = 0;
    for (double a : harm) p += a * a / 2;
    vector<double> t(1024);
    for (int i = 0; i < 1024; i++) {
        double v = 0;
        for (size_t k = 0; k < harm.size(); k++) v += harm[k] * sin(2 * PI * (k + 1) * (i + 0.5) / 1024);
        t[i] = v / sqrt(p);
    }
    return t;
}
static double look(const vector<double>& t, double phase) {
    double x = phase * 1024 - 0.5;
    int i = int(floor(x));
    double f = x - i;
    return t[i & 1023] * (1 - f) + t[(i + 1) & 1023] * f;
}
static const vector<double> RICH = table({1, .42, .28, .14, .09, .05, .03, .02}),
    RICH_HI = table({1, .25, .08}), HOLLOW = table({1, 0, .45, 0, .22, 0, .12, 0}),
    HOLLOW_HI = table({1, 0, .2}), SINE = table({1});
static vector<vector<double>> squares() {      // band limited, for "Clean"
    vector<vector<double>> r;
    for (int top : {63, 31, 15, 7, 3}) {
        vector<double> h(top, 0);
        for (int k = 1; k <= top; k += 2) h[k - 1] = 1.0 / k;
        r.push_back(table(h));
    }
    r.push_back(SINE);
    return r;
}
static const vector<vector<double>> SQUARE = squares();
static double voice(int kind, double f, double ph) {
    if (kind == 0) {
        int k = f < 190 ? 0 : f < 380 ? 1 : f < 760 ? 2 : f < 1500 ? 3 : f < 4000 ? 4 : 5;
        return look(SQUARE[k], ph);
    }
    if (f >= 6000) return look(SINE, ph);
    if (kind == 1) return look(f < 2000 ? RICH : RICH_HI, ph);
    return look(f < 2000 ? HOLLOW : HOLLOW_HI, ph);
}

// ------------------------------------------------ effects (as BBC)
struct Chorus {
    vector<double> buf = vector<double>(1024, 0);
    int w = 0; long n = 0; double phase;
    Chorus(double p) : phase(p) {}
    double operator()(double v) {
        buf[w] = v;
        double d = (0.014 + 0.003 * sin(2 * PI * 0.55 * n++ / FS + phase)) * FS;
        double x = w - d;
        int i = int(floor(x));
        double f = x - i, o = buf[i & 1023] * (1 - f) + buf[(i + 1) & 1023] * f;
        w = (w + 1) & 1023;
        return v * 0.7 + o * 0.45;
    }
};
struct Echo {                      // ping pong, two 0.19 s lines at 24 kHz
    static const int N = 4560;
    vector<double> a = vector<double>(N, 0), b = vector<double>(N, 0);
    int w = 0; bool half = false; double acc = 0, l = 0, r = 0, pl = 0, pr = 0;
    void run(double in, double& outl, double& outr) {
        acc += in;
        if (half) {
            double m = acc / 2, da = a[w], db = b[w];
            acc = 0;
            a[w] = 0.42 * m + 0.571 * db;
            b[w] = 0.571 * da;
            pl = l; pr = r; l = da; r = db;
            w = (w + 1) % N;
        }
        outl = half ? pl : (pl + l) / 2;
        outr = half ? pr : (pr + r) / 2;
        half = !half;
    }
};
// the plucked voice: an octave under the lowest steady note, 220 Hz or less
struct Pluck {
    double ph = 0, amp = 0, hz = 0, peak = 0, cur = 0; long age = 1 << 30;
    double operator()(double f, double level, bool struck, bool silent) {
        double want = 0;
        if (f > 0) {
            if (struck || fabs(f - cur) > 0.04 * cur) age = 0;
            cur = f;
            double h = f / 2;
            while (h > 220) h /= 2;
            hz = h; peak = level;
            want = peak * (0.35 + 0.65 * exp(-age / (0.18 * FS)));
        } else if (silent) cur = 0;
        amp += (want - amp) * (want > amp ? 0.02 : 0.0025);
        ph += hz / FS; ph -= floor(ph);
        age++;
        double v = sin(2 * PI * ph) + .45 * sin(4 * PI * ph) + .22 * sin(6 * PI * ph);
        return amp * tanh(1.5 * v) / 1.2 * 1.25;
    }
};
struct PsgBass {
    double f_last[3] = {0, 0, 0}, steady[3] = {0, 0, 0};
    int att_last[3] = {15, 15, 15};
    bool struck[3] = {false, false, false};
    Pluck p;
    double operator()(const Chip& c) {
        int best = -1; double bf = 1e9; bool now[3] = {false, false, false};
        for (int k = 0; k < 3; k++) {
            double f = c.flat(k) ? 0 : TICK / 2 / c.period[k];
            bool on = c.att[k] <= 12 && !c.flat(k) && f < 2000 && (c.left(k) || c.right(k));
            if (!on || fabs(f - f_last[k]) > 0.04 * f_last[k]) { steady[k] = 0; struck[k] = true; f_last[k] = on ? f : 0; }
            else steady[k] += 1;
            if (att_last[k] - c.att[k] >= 3) struck[k] = true;
            att_last[k] = c.att[k];
            if (on && steady[k] >= 0.025 * FS) {
                now[k] = struck[k]; struck[k] = false;
                if (f < bf) { best = k; bf = f; }
            }
        }
        bool silent = c.att[0] > 12 && c.att[1] > 12 && c.att[2] > 12;
        return p(best >= 0 ? bf : 0, best >= 0 ? c.level(best) : 0, best >= 0 && now[best], silent);
    }
};

// ------------------------------------------------ files
static void wav(const std::string& p, const vector<double>& l, const vector<double>& r) {
    FILE* f = fopen(p.c_str(), "wb");
    if (!f) { perror(p.c_str()); exit(1); }
    uint32_t n = uint32_t(l.size()) * 4, v;
    auto u32 = [&](uint32_t x) { fwrite(&x, 4, 1, f); };
    auto u16 = [&](uint16_t x) { fwrite(&x, 2, 1, f); };
    fputs("RIFF", f); u32(36 + n); fputs("WAVEfmt ", f); u32(16); u16(1); u16(2);
    u32(48000); u32(192000); u16(4); u16(16); fputs("data", f); v = n; u32(v);
    for (size_t i = 0; i < l.size(); i++)
        for (double s : {l[i], r[i]}) u16(uint16_t(int16_t(lrint(std::max(-1.0, std::min(1.0, s)) * 32767))));
    fclose(f);
}
struct Out { std::string name; vector<double> l, r; };
// one loudness for all: -17 dBFS RMS over the 20 ms pieces in which Original
// sounds, after a soft limiter (as the BBC and Spectrum samples)
static void finish(vector<Out>& o, const std::string& dir, const std::string& base) {
    if (getenv("MODEL_CHECK")) { wav(dir + "/" + base + "_check.wav", o[0].l, o[0].r); return; }
    for (auto* ch : {&o[0].l, &o[0].r}) { Biquad dc{25, true}; for (double& v : *ch) v = dc(v); }
    size_t len = o[0].l.size();
    vector<char> on(len / 960 + 1, 0);
    long nact = 0;
    for (size_t p = 0; p * 960 < len; p++) {
        double lo = 1, hi = -1;
        for (size_t i = p * 960; i < std::min(len, (p + 1) * 960); i++)
            for (double v : {o[0].l[i], o[0].r[i]}) { lo = std::min(lo, v); hi = std::max(hi, v); }
        on[p] = hi - lo > 0.004; nact += on[p];
    }
    printf("%s: %.1f s, Original sounding %.0f %%\n", base.c_str(), len / FS, 100.0 * nact / (len / 960.0));
    mkdir(dir.c_str(), 0755);
    mkdir((dir + "/extras").c_str(), 0755);
    auto lim = [](double v) {
        double a = fabs(v);
        return a <= 0.67 ? v : copysign(0.67 + 0.285 * tanh((a - 0.67) / 0.285), v);
    };
    for (auto& k : o) {
        double e = 0, raw = 0; long m = 0;
        for (size_t i = 0; i < len; i++)
            if (on[i / 960]) { e += (k.l[i] * k.l[i] + k.r[i] * k.r[i]) / 2; m++; }
        double r0 = sqrt(e / std::max(1L, m)), g = 0.14 / std::max(r0, 1e-9), rms = 0;
        long over = 0;
        for (int it = 0; it < 8; it++) {
            double q = 0; over = 0;
            for (size_t i = 0; i < len; i++) {
                if (!on[i / 960]) continue;
                double a = lim(k.l[i] * g), b = lim(k.r[i] * g);
                q += (a * a + b * b) / 2;
                over += (fabs(k.l[i] * g) > 0.67) + (fabs(k.r[i] * g) > 0.67);
            }
            rms = sqrt(q / std::max(1L, m));
            if (it < 7) g *= std::min(1.4, 0.14 / std::max(rms, 1e-9));
        }
        double pk = 0, diff = 0;
        for (size_t i = 0; i < len; i++) {
            double fade = std::min(1.0, std::min(i, len - 1 - i) / 480.0);
            k.l[i] = lim(k.l[i] * g) * fade; k.r[i] = lim(k.r[i] * g) * fade;
            pk = std::max(pk, std::max(fabs(k.l[i]), fabs(k.r[i])));
            diff += (k.l[i] - k.r[i]) * (k.l[i] - k.r[i]);
        }
        raw = 20 * log10(std::max(r0, 1e-9));
        bool main_one = k.name[0] >= '0' && k.name[0] <= '9';
        printf("  %-11s before %6.1f dBFS  gain %+5.1f dB  RMS %6.1f  peak %5.1f  limited %5.2f %%  L-R %6.1f\n",
               k.name.c_str(), raw, 20 * log10(g), 20 * log10(rms), 20 * log10(pk),
               50.0 * over / std::max(1L, m), 10 * log10(diff / len + 1e-12));
        wav(dir + (main_one ? "/" : "/extras/") + base + "_" + k.name + ".wav", k.l, k.r);
    }
}

// ------------------------------------------------ tone chip games
static int psg(char** a) {
    double start = atof(a[1]), secs = atof(a[2]);
    struct W { long tick; int port, val; };
    vector<W> wr;
    {
        std::ifstream f(a[0]);
        std::string t, p, v;
        while (f >> t >> p >> v)
            wr.push_back({long(atof(t.c_str()) * TICK), int(strtol(p.c_str(), 0, 16)), int(strtol(v.c_str(), 0, 16))});
        if (wr.empty()) { fprintf(stderr, "no writes\n"); return 1; }
    }
    long first = long(start * FS), count = long(secs * FS), warm = std::min(first, long(1.5 * FS));
    vector<Out> o = {{"1_original"}, {"2_echo"}, {"3_bass"}, {"clean"}, {"wide"}, {"hollow"}};
    Chip chip;
    size_t wi = 0;
    long tick = 0, stereo = 0, bass_on = 0, mixed_fm = 0;
    Band qel{7000}, qer{7000}, qbl{7000}, qbr{7000};   // dry sample playback, echo settings
    Band cl{6000}, cr{6000};                           // Clean
    Band dl{7000}, dr{7000};                           // dry noise, Wide and Hollow
    Soft el[2], bs[2], wi_[2], ho[2];
    Chorus ec[2] = {{0}, {PI}}, bc[2] = {{0}, {PI}}, wc[2] = {{0}, {PI}}, hc[2] = {{0}, {PI}};
    Echo echo, becho;
    PsgBass bass;
    double ph[3] = {0, 0, 0}, amp[3] = {0, 0, 0}, nz[2] = {0, 0}, fl[2] = {0, 0};
    const double PAN[3] = {1.35, 1.0, 0.65};
    for (long n = 0; n < first + count; n++) {
        long upto = long(n * TICK / FS);
        double sn[2] = {0, 0}, sf[2] = {0, 0};
        int nt = 0;
        for (; tick <= upto; tick++) {
            while (wi < wr.size() && wr[wi].tick <= tick) {
                if (wr[wi].port == 0x7F) chip.write(wr[wi].val);
                else if (wr[wi].port == 0x06) chip.mux = wr[wi].val;
                else if (wr[wi].port == 0xF2) mixed_fm = wr[wi].val;
                wi++;
            }
            chip.tick();
            for (int s = 0; s < 2; s++) {
                auto on = [&](int c) { return s ? chip.right(c) : chip.left(c); };
                if (on(3)) sn[s] += chip.value(3);
                for (int c = 0; c < 3; c++)
                    if (chip.flat(c) && on(c)) sf[s] += chip.value(c);
            }
            nt++;
        }
        if (nt) for (int s = 0; s < 2; s++) { nz[s] = sn[s] / nt; fl[s] = sf[s] / nt; }
        if (n < first - warm) continue;
        double orig[2] = {0, 0};
        for (int c = 0; c < 4; c++) {
            if (chip.left(c)) orig[0] += chip.value(c);
            if (chip.right(c)) orig[1] += chip.value(c);
        }
        double sq[2] = {0, 0}, soft[2] = {0, 0}, bright[2] = {0, 0}, rich[2] = {0, 0}, holl[2] = {0, 0};
        double brich[2] = {0, 0}, bholl[2] = {0, 0};
        for (int c = 0; c < 3; c++) {
            double f = TICK / 2 / (chip.period[c] ? chip.period[c] : 1);
            double want = chip.flat(c) ? 0 : chip.level(c);
            amp[c] += (want - amp[c]) / 32;
            if (chip.flat(c)) continue;
            ph[c] += f / FS; ph[c] -= floor(ph[c]);
            double s = amp[c] * voice(0, f, ph[c]), r = amp[c] * voice(1, f, ph[c]),
                   h = amp[c] * voice(2, f, ph[c]);
            bool hi = f >= 3000;       // goes round the soft filter at half strength
            for (int d = 0; d < 2; d++) {
                bool on = d ? chip.right(c) : chip.left(c), both = chip.left(c) && chip.right(c);
                if (!on) continue;
                // spread left, middle, right; a channel the game has put on one
                // side stays there
                double pan = both ? (d ? 2 - PAN[c] : PAN[c]) : 1.35;
                sq[d] += s;
                (hi ? bright[d] : soft[d]) += pan * r;
                (hi ? brich[d] : rich[d]) += r;
                (hi ? bholl[d] : holl[d]) += h;
            }
        }
        double bv = bass(chip), v[6][2];
        v[0][0] = orig[0]; v[0][1] = orig[1];
        double eo[2], bo[2], l, r;
        for (int d = 0; d < 2; d++) {
            eo[d] = ec[d](el[d](soft[d] + nz[d]) + 0.5 * bright[d]);
            bo[d] = bc[d](bs[d](soft[d] + nz[d]) + 0.5 * bright[d]) + bv;
        }
        double qe[2] = {qel(fl[0]), qer(fl[1])}, qb[2] = {qbl(fl[0]), qbr(fl[1])};
        echo.run((eo[0] + eo[1]) / 2, l, r);
        v[1][0] = eo[0] + l + qe[0]; v[1][1] = eo[1] + r + qe[1];
        becho.run((bo[0] + bo[1]) / 2, l, r);
        v[2][0] = bo[0] + l + qb[0]; v[2][1] = bo[1] + r + qb[1];
        v[3][0] = cl(sq[0] + nz[0] + fl[0]); v[3][1] = cr(sq[1] + nz[1] + fl[1]);
        double dry2[2] = {dl(nz[0] + fl[0]), dr(nz[1] + fl[1])};
        for (int d = 0; d < 2; d++) {
            double dry = dry2[d];           // Wide and Hollow: noise and samples dry
            v[4][d] = wc[d](wi_[d](rich[d]) + 0.5 * brich[d]) + dry;
            v[5][d] = hc[d](ho[d](holl[d]) + 0.5 * bholl[d]) + dry;
        }
        if (chip.mux != 0xFF) stereo += n >= first;
        bass_on += n >= first && bass.p.amp > 640;
        if (n >= first)
            for (int k = 0; k < 6; k++) { o[k].l.push_back(v[k][0] / 32768); o[k].r.push_back(v[k][1] / 32768); }
    }
    printf("bass voice heard %.0f %%, Game Gear stereo in use %.0f %%%s\n", 100.0 * bass_on / count,
           100.0 * stereo / count, (mixed_fm & 3) == 1 ? " (NOTE: FM selected)" : "");
    finish(o, a[3], a[4]);
    return 0;
}

// ------------------------------------------------ FM games
static vector<double> read_wav(const char* p) {          // left channel, 48 kHz 16 bit
    std::ifstream f(p, std::ios::binary);
    vector<char> d((std::istreambuf_iterator<char>(f)), {});
    if (d.size() < 44) { fprintf(stderr, "bad wav %s\n", p); exit(1); }
    vector<double> r;
    for (size_t i = 44; i + 3 < d.size(); i += 4) { int16_t v; memcpy(&v, &d[i], 2); r.push_back(v); }
    return r;
}
static int fm(char** a) {
    vector<double> in = read_wav(a[0]);
    double start = atof(a[2]), secs = atof(a[3]);
    const double FRAME = 59.9228;                      // the bench's frames
    struct W { double t; int port, val; };
    vector<W> wr;
    {
        std::ifstream f(a[1]);
        long fr; std::string p, v;
        while (f >> fr >> p >> v)
            wr.push_back({fr / FRAME, int(strtol(p.c_str() + 1, 0, 16)), int(strtol(v.c_str(), 0, 16))});
    }
    long first = long(start * FS), count = long(secs * FS), warm = std::min(first, long(1.5 * FS));
    count = std::min(count, long(in.size()) - first);
    double e = 0; long m = 0;
    for (long i = first; i < first + count; i++) if (fabs(in[i]) > 100) { e += in[i] * in[i]; m++; }
    double ref = sqrt(e / std::max(1L, m));
    vector<Out> o = {{"1_original"}, {"2_echo"}, {"3_bass"}, {"echo_soft"}};
    Band qe{7000}, qb{7000};
    Soft se;
    Chorus ec[2] = {{0}, {PI}}, bc[2] = {{0}, {PI}}, sc[2] = {{0}, {PI}};
    Echo echo, becho, secho;
    Pluck pluck;
    int reg[64] = {0}, addr = 0;
    bool struck[9] = {false};
    double age[9] = {0};
    size_t wi = 0;
    long bass_on = 0;
    for (long n = 0; n < first + count; n++) {
        while (wi < wr.size() && wr[wi].t * FS <= n) {
            if (wr[wi].port == 0) addr = wr[wi].val & 63;
            else if (wr[wi].port == 1) {
                int c = addr - 0x20;
                if (c >= 0 && c < 9 && (wr[wi].val & 16) && !(reg[addr] & 16)) { struck[c] = true; age[c] = 0; }
                reg[addr] = wr[wi].val;
            }
            wi++;
        }
        // the lowest keyed melody note (YM2413: f = fnum x 2^block x clock / 72 / 2^19)
        int best = -1; double bf = 1e9;
        int channels = (reg[0x0E] & 0x20) ? 6 : 9;
        for (int c = 0; c < channels; c++) {
            int fnum = reg[0x10 + c] | (reg[0x20 + c] & 1) << 8, block = reg[0x20 + c] >> 1 & 7;
            double f = fnum * double(1 << block) * (CLOCK / 72) / (1 << 19);
            bool on = (reg[0x20 + c] & 16) && (reg[0x30 + c] & 15) <= 12 && f > 20 && f < 2000;
            if (on) age[c] += 1;
            if (on && age[c] >= 0.025 * FS && f < bf) { best = c; bf = f; }
        }
        if (n < first - warm) continue;
        double x = in[n], v[4][2], l, r;
        double lvl = best >= 0 ? 1.2 * ref * pow(10, -(reg[0x30 + best] & 15) * 3 / 20.0) : 0;
        double bv = pluck(best >= 0 ? bf : 0, lvl, best >= 0 && struck[best], best < 0);
        if (best >= 0) struck[best] = false;
        v[0][0] = v[0][1] = x;
        double eq = qe(x), bq = qb(x), s = se(x), eo[2], bo[2], so[2];
        for (int d = 0; d < 2; d++) { eo[d] = ec[d](eq); bo[d] = bc[d](bq) + bv; so[d] = sc[d](s); }
        echo.run((eo[0] + eo[1]) / 2, l, r);
        v[1][0] = eo[0] + l; v[1][1] = eo[1] + r;
        becho.run((bo[0] + bo[1]) / 2, l, r);
        v[2][0] = bo[0] + l; v[2][1] = bo[1] + r;
        secho.run((so[0] + so[1]) / 2, l, r);
        v[3][0] = so[0] + l; v[3][1] = so[1] + r;
        bass_on += n >= first && pluck.amp > 0.1 * ref;
        if (n >= first)
            for (int k = 0; k < 4; k++) { o[k].l.push_back(v[k][0] / 32768); o[k].r.push_back(v[k][1] / 32768); }
    }
    printf("bass voice heard %.0f %%\n", 100.0 * bass_on / count);
    finish(o, a[4], a[5]);
    return 0;
}

int main(int argc, char** argv) {
    if (argc == 7 && !strcmp(argv[1], "psg")) return psg(argv + 2);
    if (argc == 8 && !strcmp(argv[1], "fm")) return fm(argv + 2);
    fprintf(stderr, "usage: %s psg writes start seconds outdir name\n"
                    "       %s fm core.wav fm.log start seconds outdir name\n", argv[0], argv[0]);
    return 1;
}
