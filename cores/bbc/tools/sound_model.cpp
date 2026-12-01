// Stage 1 model of the BBC core's switchable sound: WAV files to choose by ear.
// Floating point; no Verilog exists yet.  Built in the shape hardware could take:
// everything but "Original" works at 48 kHz from the sound chip's registers.
//
//   c++ -O2 -std=c++17 -o MODEL tools/sound_model.cpp
//   MODEL writes.txt start seconds OUTPREFIX [coeff_rom.vhd]
//
// writes.txt: "seconds hex" for every byte given to the SN76489
// (sim/sound/capture.lua).  Run from bbc/ (it reads the core's resampler
// coefficients).  Writes OUTPREFIX_{1_original,2_clean,3_wide,4_hollow,5_echo,
// 6_bass}.wav and, in extras/ beside them, x_pan and x_echo_drums.  With
// MODEL_RAW set, only OUTPREFIX_raw.wav: Original at the core's default volume.
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <fstream>
#include <string>
#include <vector>
#include <sys/stat.h>

using std::vector;
static const double FS = 48000.0, PI = 3.14159265358979323846;

// ------------------------------------------------ the chip, as sn76489.vhd
static const int DAC[16] = {0xFFF, 0xCB5, 0xA18, 0x804, 0x65E, 0x50F, 0x405, 0x331,
                            0x289, 0x204, 0x199, 0x145, 0x102, 0x0CD, 0x0A3, 0};
struct Chip {
    int period[3] = {0, 0, 0}, att[4] = {15, 15, 15, 15}, noise = 0, latch = 0;
    int cnt[3] = {0, 0, 0}, tone[3] = {1, 1, 1}, nff = 1, ncnt = 0, cff = 1, lfsr = 0x4000;
    void write(int b) {
        if (b & 0x80) latch = (b >> 4) & 7;
        int r = latch;
        if (r == 6) { noise = b & 7; lfsr = 0x4000; ncnt = 0; nff = 1; }
        else if (r & 1) att[r >> 1] = b & 15;
        else if (b & 0x80) period[r >> 1] = (period[r >> 1] & 0x3F0) | (b & 15);
        else period[r >> 1] = (period[r >> 1] & 15) | ((b & 0x3F) << 4);
    }
    bool flat(int c) const { return period[c] > 0 && period[c] < 6; }
    void tick() {                       // 250 kHz
        for (int c = 0; c < 3; c++) {
            if (cnt[c] == 0) {
                cnt[c] = period[c];
                tone[c] ^= 1;
                if (c == 2) cff ^= 1;
            }
            cnt[c] = (cnt[c] - 1) & 1023;
            if (flat(c)) tone[c] = 1;
        }
        ncnt = (ncnt + 1) & 127;
        int shift = noise & 3;
        int f = shift == 3 ? cff : (ncnt >> (4 + shift)) & 1;
        if (!nff && f) {
            int fb = (((noise >> 2) & (lfsr >> 1)) ^ lfsr) & 1;
            lfsr = (lfsr >> 1) | (fb << 14);
        }
        nff = f;
    }
    int level(int c) const { return DAC[att[c]]; }
    int pcm_tone(int c) const {
        if (flat(c)) return level(c) - 2048;
        return tone[c] ? level(c) >> 1 : -(level(c) >> 1);
    }
    int pcm_noise() const { return (lfsr & 1) ? level(3) >> 1 : -(level(3) >> 1); }
};

// ------------------------------------------------ filters and tables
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
// Spectrum "Wide" tone: 110 Hz high pass, fourth order 2.4 kHz low pass
struct Soft {
    Biquad h{110, true}, a{2400, false, 0.54}, b{2400, false, 1.3};
    double operator()(double v) { return b(a(h(v))); }
};

// a cycle of 1024 points, RMS 1
static vector<double> table(const vector<double>& harm) {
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
// the Spectrum's voices (spectrum/tools/sound_tables.py)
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
    if (kind == 0) {                            // square
        int k = f < 190 ? 0 : f < 380 ? 1 : f < 760 ? 2 : f < 1500 ? 3 : f < 4000 ? 4 : 5;
        return look(SQUARE[k], ph);
    }
    if (f >= 6000) return look(SINE, ph);
    if (kind == 1) return look(f < 2000 ? RICH : RICH_HI, ph);
    return look(f < 2000 ? HOLLOW : HOLLOW_HI, ph);
}

// ------------------------------------------------ effects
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
// ping pong, two 0.19 s lines at 24 kHz: taps .42 L, .24 R, .137 L, .078 R ...
struct Echo {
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
// an octave under the lowest steady note: plucked, folded to 220 Hz or less
struct Bass {
    double f_last[3] = {0, 0, 0}, steady[3] = {0, 0, 0};
    int att_last[3] = {15, 15, 15};
    bool struck[3] = {false, false, false};
    double ph = 0, amp = 0, hz = 0, peak = 0; long age = 1 << 30; double curf = 0;
    double operator()(const Chip& c) {
        int best = -1; double bf = 1e9; bool now[3] = {false, false, false};
        for (int k = 0; k < 3; k++) {
            double f = 125000.0 / (c.period[k] ? c.period[k] : 1024);
            bool on = c.att[k] <= 12 && !c.flat(k) && f < 2000;
            if (!on || fabs(f - f_last[k]) > 0.04 * f_last[k]) { steady[k] = 0; struck[k] = true; f_last[k] = on ? f : 0; }
            else steady[k] += 1;
            if (att_last[k] - c.att[k] >= 3) struck[k] = true;   // struck again
            att_last[k] = c.att[k];
            if (on && steady[k] >= 0.025 * FS) {
                now[k] = struck[k]; struck[k] = false;
                if (f < bf) { best = k; bf = f; }
            }
        }
        double want = 0;
        if (best >= 0) {
            if (now[best] || fabs(bf - curf) > 0.04 * curf) age = 0;
            curf = bf;
            double h = bf / 2;
            while (h > 220) h /= 2;
            hz = h; peak = c.level(best) / 2.0;
            want = peak * (0.35 + 0.65 * exp(-age / (0.18 * FS)));
        } else if (c.att[0] > 12 && c.att[1] > 12 && c.att[2] > 12) curf = 0;
        amp += (want - amp) * (want > amp ? 0.02 : 0.0025);
        ph += hz / FS; ph -= floor(ph);
        age++;
        double v = sin(2 * PI * ph) + .45 * sin(4 * PI * ph) + .22 * sin(6 * PI * ph);
        return amp * tanh(1.5 * v) / 1.2 * 1.25;
    }
};

// ------------------------------------------------ the core's own path
static vector<double> load_coeff(const char* path) {
    std::ifstream f(path);
    vector<double> half;
    std::string l;
    while (std::getline(f, l)) {
        size_t p = l.find("to_signed(");
        if (p == std::string::npos || !isdigit(l[p + 10] == '-' ? l[p + 11] : l[p + 10])) continue;
        half.push_back(atof(l.c_str() + p + 10));
    }
    if (half.size() < 1920) { fprintf(stderr, "coefficients: %zu\n", half.size()); exit(1); }
    vector<double> h(3840);
    double s = 0;
    for (int k = 0; k < 3840; k++) { h[k] = half[k < 1920 ? k : 3839 - k]; s += h[k]; }
    for (double& v : h) v *= 24.0 / s;
    return h;
}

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

int main(int argc, char** argv) {
    if (argc < 5) { fprintf(stderr, "usage: %s writes start seconds prefix [coeff_rom.vhd]\n", argv[0]); return 1; }
    double start = atof(argv[2]), len = atof(argv[3]);
    std::string prefix = argv[4];
    vector<double> h = load_coeff(argc > 5 ? argv[5] : "upstream/src/common/audioresampler/coeff_rom.vhd");
    vector<std::pair<long, int>> wr;
    {
        std::ifstream f(argv[1]);
        std::string t, b;
        while (f >> t >> b) wr.push_back({long(atof(t.c_str()) * 250000), int(strtol(b.c_str(), 0, 16))});
        if (wr.empty()) { fprintf(stderr, "no writes\n"); return 1; }
    }
    const int NM = 8;
    const char* names[NM] = {"1_original", "2_clean", "3_wide", "4_hollow", "5_echo", "6_bass", "x_pan", "x_echo_drums"};
    long first = long(start * FS), count = long(len * FS), warm = std::min(first, long(1.5 * FS));
    vector<double> L[NM], R[NM];

    Chip chip;
    size_t wi = 0;
    long tick = 0;
    vector<double> x(256, 0);             // 250 kHz history for Original
    // raw bus: noise and sample playback, 30 Hz high pass, 7 kHz low pass
    Biquad rawhp{30, true}, rawlp{7000, false};
    Biquad clhp{30, true}, cllp{6000, false};
    Soft sw, sh, se, se_d, pl, pr;
    Chorus wl{0}, wrr{PI}, hl{0}, hr{PI}, el{0}, er{PI}, bl{0}, br{PI}, p_l{0}, p_r{PI}, dl{0}, dr{PI};
    Echo echo, becho, decho;
    Bass bass;
    double ph[3] = {0, 0, 0}, amp[3] = {0, 0, 0}, rawv = 0;
    long bass_on = 0;
    long total = first + count;
    for (long n = 0; n < total; n++) {
        // chip ticks up to this output sample
        long upto = long(n * 250000.0 / FS);
        double raw = 0; int nraw = 0;
        for (; tick <= upto; tick++) {
            while (wi < wr.size() && wr[wi].first <= tick) chip.write(wr[wi++].second);
            chip.tick();
            int sum = chip.pcm_noise(), r = chip.pcm_noise();
            for (int c = 0; c < 3; c++) { sum += chip.pcm_tone(c); if (chip.flat(c)) r += chip.pcm_tone(c); }
            x[tick & 255] = sum;
            raw += r; nraw++;
        }
        if (nraw) rawv = raw / nraw;
        if (n < first - warm) continue;
        // Original: 160 taps of the core's 3840 for this output's phase
        double orig = 0;
        {
            long m = n * 125;                 // position at 6 MHz
            long i = m / 24; int p = int(m % 24);
            for (int k = 0; k < 160; k++) if (i - k >= 0) orig += h[p + 24 * k] * x[(i - k) & 255];
        }
        double sq = 0, rich = 0, holl = 0, panl = 0, panr = 0;
        for (int c = 0; c < 3; c++) {
            double f = 125000.0 / (chip.period[c] ? chip.period[c] : 1024);
            double want = chip.flat(c) ? 0 : chip.level(c) / 2.0;
            amp[c] += (want - amp[c]) / 32;
            if (chip.flat(c)) continue;
            ph[c] += f / FS; ph[c] -= floor(ph[c]);
            sq += amp[c] * voice(0, f, ph[c]);
            double v = amp[c] * voice(1, f, ph[c]);
            rich += v;
            holl += amp[c] * voice(2, f, ph[c]);
            const double g[3] = {1.35, 1.0, 0.65};
            panl += v * g[c]; panr += v * (2 - g[c]);
        }
        double noise = rawlp(rawhp(rawv));
        double bs = bass(chip);
        double o[NM][2];
        o[0][0] = o[0][1] = orig;
        o[1][0] = o[1][1] = cllp(clhp(sq + rawv));
        double w = sw(rich), hw = sh(holl);
        o[2][0] = wl(w) + noise; o[2][1] = wrr(w) + noise;
        o[3][0] = hl(hw) + noise; o[3][1] = hr(hw) + noise;
        double we = se(rich), a = el(we), b = er(we), l, r;
        echo.run((a + b) / 2, l, r);
        o[4][0] = a + l + noise; o[4][1] = b + r + noise;
        double ba = bl(we) + bs, bb = br(we) + bs;
        becho.run((ba + bb) / 2, l, r);
        o[5][0] = ba + l + noise; o[5][1] = bb + r + noise;
        o[6][0] = p_l(pl(panl)) + noise; o[6][1] = p_r(pr(panr)) + noise;
        // everything, drums too, through the soft filter, chorus and echo
        double wd = se_d(rich + rawv), c1 = dl(wd), c2 = dr(wd);
        decho.run((c1 + c2) / 2, l, r);
        o[7][0] = c1 + l; o[7][1] = c2 + r;
        if (n >= first) bass_on += bass.amp > 40;
        if (n >= first)
            for (int k = 0; k < NM; k++) { L[k].push_back(o[k][0] / 32768); R[k].push_back(o[k][1] / 32768); }
    }

    if (getenv("MODEL_RAW")) {            // Original at the core's own level, to compare
        wav(prefix + "_raw.wav", L[0], R[0]);
        return 0;
    }
    // as the Spectrum's samples: Original through a 25 Hz high pass, so that the
    // chip's standing offset (large in sample playback) does not count as level
    for (auto* ch : {&L[0], &R[0]}) { Biquad dc{25, true}; for (double& v : *ch) v = dc(v); }
    // level: -17 dBFS RMS over the 20 ms pieces in which Original sounds
    vector<char> on(L[0].size() / 960 + 1, 0);
    int nact = 0;
    for (size_t p = 0; p * 960 < L[0].size(); p++) {
        double lo = 1, hi = -1;
        for (size_t i = p * 960; i < std::min(L[0].size(), (p + 1) * 960); i++) { lo = std::min(lo, L[0][i]); hi = std::max(hi, L[0][i]); }
        on[p] = hi - lo > 0.004; nact += on[p];
    }
    std::string dir = prefix.substr(0, prefix.rfind('/') + 1), base = prefix.substr(dir.size());
    mkdir((dir + "extras").c_str(), 0755);
    printf("%s: sounding %.0f %%, bass voice heard %.0f %% of the clip\n", base.c_str(),
           100.0 * nact / (L[0].size() / 960.0), 100.0 * bass_on / L[0].size());
    for (int k = 0; k < NM; k++) {
        double e = 0; long m = 0;
        for (size_t i = 0; i < L[k].size(); i++) {
            if (on[i / 960]) { e += (L[k][i] * L[k][i] + R[k][i] * R[k][i]) / 2; m++; }
        }
        // the gain that gives -17 dBFS after a soft limiter (straight to -3.5 dB,
        // then bending to a ceiling of -0.4 dB)
        auto lim = [](double v) {
            double a = fabs(v);
            return a <= 0.67 ? v : copysign(0.67 + 0.285 * tanh((a - 0.67) / 0.285), v);
        };
        double g = 0.14 / std::max(sqrt(e / std::max(1L, m)), 1e-9), rms = 0;
        long over = 0;
        for (int it = 0; it < 8; it++) {
            double q = 0; over = 0;
            for (size_t i = 0; i < L[k].size(); i++) {
                if (!on[i / 960]) continue;
                double a = lim(L[k][i] * g), b = lim(R[k][i] * g);
                q += (a * a + b * b) / 2;
                over += (fabs(L[k][i] * g) > 0.67) + (fabs(R[k][i] * g) > 0.67);
            }
            rms = sqrt(q / std::max(1L, m));
            if (it < 7) g *= std::min(1.4, 0.14 / std::max(rms, 1e-9));
        }
        for (size_t i = 0; i < L[k].size(); i++) {
            double fade = std::min(1.0, std::min(i, L[k].size() - 1 - i) / 480.0);
            L[k][i] = lim(L[k][i] * g) * fade; R[k][i] = lim(R[k][i] * g) * fade;
        }
        double pk = 0;
        for (size_t i = 0; i < L[k].size(); i++) pk = std::max(pk, std::max(fabs(L[k][i]), fabs(R[k][i])));
        printf("  %-13s gain %+5.1f dB  RMS %6.1f  peak %5.1f  limited %5.2f %%\n", names[k], 20 * log10(g),
               20 * log10(rms), 20 * log10(pk), 50.0 * over / std::max(1L, m));
        wav((k < 6 ? prefix + "_" : dir + "extras/" + base + "_") + names[k] + ".wav", L[k], R[k]);
    }
}
