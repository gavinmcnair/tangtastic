// The better sound in fixed point: the model rtl/bbc_sound.v is held to, sample
// for sample (sim/sound_test.sh).  It runs the same program and tables
// (tools/sound_ucode.py) on chip writes captured from the games.
//
//   MODEL writes.txt start seconds [--mode M | --switch] [--vol V]
//         [--wav out.wav] [--vectors out.bin] [--rtl DIR]
//
// --wav: the output as the board would send it (PSG part only).  --vectors: for
// the bench, "CHIP", the number of chip ticks, 8 16-bit words each (periods 0-2,
// levels 0-3, noise bit), the number of samples, 4 words each (setting, volume,
// left, right).  Times count from the start of the capture.
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <string>
#include <vector>

using std::vector;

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
    void tick() {
        for (int c = 0; c < 3; c++) {
            if (cnt[c] == 0) { cnt[c] = period[c]; if (c == 2) cff ^= 1; }
            cnt[c] = (cnt[c] - 1) & 1023;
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
};

// ------------------------------------------------ the engine, as bbc_sound.v
static int64_t sx(uint64_t v, int bits) { return int64_t(v << (64 - bits)) >> (64 - bits); }
static int64_t sat18(int64_t v) { return v > 131071 ? 131071 : v < -131072 ? -131072 : v; }

struct Engine {
    uint64_t prog[512] = {0};
    int64_t data[512] = {0}, acc = 0;
    int coef[512] = {0}, tab[8192] = {0}, chor[2048] = {0}, echo[9216] = {0};
    int xr = 0, dreg = 0, sgn = 0, wp = 0, ep = 0, odd = 0;
    uint32_t ph = 0;
    // the chip as it stands at this sample, and the ticks since the last one
    int per[3] = {0}, lvl[4] = {0}, mode = 0, vol = 0, nzs = 0, fls = 0, six = 0;
    int nz_acc = 0, fl_acc = 0, count = 0;
    // the bass's notes
    int nlast[3] = {0}, steady[3] = {0}, struck[3] = {0}, lvlast[3] = {0};
    int bn = 0, bpeak = 0, bactive = 0;
    int32_t decay = 0;
    int out[2] = {0, 0};
    long limited = 0;

    static int read(const std::string& path, vector<uint64_t>& v, int radix) {
        std::ifstream f(path);
        std::string s;
        while (f >> s) v.push_back(strtoull(s.c_str(), 0, radix));
        if (v.empty()) { fprintf(stderr, "cannot read %s\n", path.c_str()); exit(1); }
        return int(v.size());
    }
    void load(const std::string& d) {
        vector<uint64_t> p, v, c, t;
        read(d + "/sound_prog.hex", p, 16);
        read(d + "/sound_data.hex", v, 16);
        read(d + "/sound_coef.mem", c, 2);
        read(d + "/sound_tab.mem", t, 2);
        for (size_t i = 0; i < p.size(); i++) prog[i] = p[i];
        for (size_t i = 0; i < v.size(); i++) data[i] = sx(v[i], 36);
        for (size_t i = 0; i < c.size(); i++) coef[i] = int(sx(c[i], 18));
        for (size_t i = 0; i < t.size(); i++) tab[i] = int(sx(t[i], 18));
    }

    static bool flat(int n) { return n >= 1 && n <= 5; }
    void strobe(const int p[3], const int l[4], int nbit) {
        nz_acc += nbit ? l[3] >> 1 : -(l[3] >> 1);
        for (int c = 0; c < 3; c++) if (flat(p[c])) fl_acc += l[c] - 2048;
        count = (count + 1) & 7;
    }

    void notes() {
        int best = -1, bestn = 0;
        bool now[3] = {false, false, false};
        for (int c = 0; c < 3; c++) {
            int n = per[c] ? per[c] : 1024, l = lvl[c];
            bool on = l >= 0x102 && !flat(per[c]) && n >= 63;
            bool changed = !on || abs(n - nlast[c]) > (nlast[c] >> 5) + (nlast[c] >> 7);
            bool again = lvlast[c] != 0 && l >= 2 * lvlast[c] - (lvlast[c] >> 6);
            if (changed) { steady[c] = 0; nlast[c] = on ? n : 0; }
            else if (steady[c] < 2047) steady[c]++;
            if (changed || again) struck[c] = 1;
            lvlast[c] = l;
            if (on && steady[c] >= 1200) {
                now[c] = struck[c];
                struck[c] = 0;
                if (n > bestn) { best = c; bestn = n; }
            }
        }
        decay -= decay >> 13;
        if (best >= 0) {
            if (now[best] || abs(bestn - bn) > (bn >> 5) + (bn >> 7)) decay = 42598 << 8;
            bn = bestn;
            bpeak = lvl[best] >> 1;
            bactive = 1;
        } else {
            bactive = 0;
            if (lvl[0] < 0x102 && lvl[1] < 0x102 && lvl[2] < 0x102) bn = 0;
        }
    }

    bool bright(int c) const { return mode != 1 && per[c] != 0 && per[c] <= 41; }
    int wave(int c) const {
        int n = per[c] ? per[c] : 1024;
        if (mode == 1) return n >= 658 ? 0 : n >= 329 ? 1 : n >= 165 ? 2 : n >= 84 ? 3 : n >= 32 ? 4 : 5;
        if (n <= 20) return 5;
        return (mode == 3 ? 8 : 6) + (n >= 63 ? 0 : 1);
    }
    int point(int table, int off) const {
        int i = ((ph >> 22) + off) & 1023;
        int j = (i & 512) ? (~i & 511) : (i & 511);
        int v = tab[table * 512 + j];
        return (i & 512) ? -v : v;
    }
    int input(int a, int c) const {
        switch (a) {
        case 0: return flat(per[c]) ? 0 : (lvl[c] >> 1) << 6;
        case 1: return ((ph >> 14) & 255) << 8;
        case 2: return (dreg & 255) << 8;
        case 3: return bpeak << 6;
        case 4: return bactive ? ((22938 << 8) + decay) >> 8 : 0;
        case 5: return nzs;
        case 6: return fls;
        case 7: return vol << 7;
        }
        return 0;
    }
    int limit(int64_t v) {
        int64_t a = v < 0 ? -v : v, y = a;
        if (a > 22000) { limited++; y = a <= 34000 ? 22000 + ((a - 22000) >> 1)
                                    : std::min<int64_t>(32767, 28000 + ((a - 34000) >> 2)); }
        return int(v < 0 ? -y : y);
    }

    // one sample: a tick, then the program
    void sample(const int p[3], const int l[4], int new_mode, int new_vol) {
        for (int c = 0; c < 3; c++) per[c] = p[c];
        for (int c = 0; c < 4; c++) lvl[c] = l[c];
        mode = new_mode; vol = new_vol;
        nzs = nz_acc; fls = fl_acc; six = count >= 6;
        nz_acc = fl_acc = count = 0;
        if (odd) ep = (ep + 1) % 4560;
        odd ^= 1;
        wp = (wp + 1) & 1023;
        notes();
        for (int pc = 0; pc < 512; pc++) {
            uint64_t w = prog[pc];
            int op = int(w >> 32), src = (w >> 29) & 7, am = (w >> 26) & 7, a = (w >> 17) & 511,
                kf = (w >> 8) & 511, c = (w >> 6) & 3, var = (w >> 3) & 7;
            if (op == 0) break;
            int64_t s = 0;
            int di = (dreg >> 8) & 1023;
            int da = a | ((am == 1 && src == 0) ? int(bright(c)) : 0);
            switch (src) {
            case 0: s = data[da]; break;
            case 1:
                s = am == 0 ? point(wave(c), a & 1) : am == 1 ? point(a & 15, (a >> 4) & 1)
                    : am == 2 ? tab[6144 + (per[c] & 1023)] : tab[6144 + (bn & 1023)];
                break;
            case 2: s = chor[((a >> 1) & 1) * 1024 + ((wp - di - (a & 1)) & 1023)]; break;
            case 3: s = echo[ep + (a & 1) * 4560]; break;
            case 4: s = input(a & 15, c); break;
            }
            int ka = kf;
            if (var == 1) ka = 256 | mode << 5 | (kf & 31);
            if (var == 2) ka = kf | odd;
            if (var == 3) ka = kf | six;
            if (var == 4) ka = kf | sgn;
            if (var == 5) ka = kf | (bn >= 285 ? 0 : bn >= 143 ? 1 : bn >= 72 ? 2 : 3);
            int64_t mp = int64_t((op == 3 || op == 4) ? xr : coef[ka]) * sx(uint64_t(s), 18);
            if ((w & 1) && !odd) continue;
            switch (op) {
            case 1: case 3: acc = sx(uint64_t(acc + mp), 40); break;
            case 2: case 4: acc = mp; break;
            case 5: acc = s; break;
            case 6: acc = sx(uint64_t(acc + s), 40); break;
            case 7: acc = sx(uint64_t(acc - s), 40); sgn = acc < 0; break;
            case 8: {
                int sh = kf & 3;
                int64_t v = sh == 0 ? sx(uint64_t(acc), 36) : sh == 1 ? sat18(acc >> 16)
                            : sh == 2 ? (acc & 0xFFFF) : sat18(acc);
                if (src == 0) data[da] = v;
                else if (src == 2) chor[((a >> 1) & 1) * 1024 + wp] = int(sx(uint64_t(v), 18));
                else echo[ep + (a & 1) * 4560] = int(sx(uint64_t(v), 18));
                break;
            }
            case 9: data[kf] = s; break;
            case 10: xr = int(sx(uint64_t(s), 18)); break;
            case 11: ph = uint32_t(acc); break;
            case 12: dreg = int((acc >> 16) & 0x3FFFF); break;
            case 13: out[a & 1] = limit(acc >> 16); break;
            }
            // ST reads nothing: its source field names what is written
        }
    }
};

static void wav(const std::string& p, const vector<int16_t>& d) {
    FILE* f = fopen(p.c_str(), "wb");
    if (!f) { perror(p.c_str()); exit(1); }
    auto u32 = [&](uint32_t x) { fwrite(&x, 4, 1, f); };
    auto u16 = [&](uint16_t x) { fwrite(&x, 2, 1, f); };
    uint32_t n = uint32_t(d.size()) * 2;
    fputs("RIFF", f); u32(36 + n); fputs("WAVEfmt ", f); u32(16); u16(1); u16(2);
    u32(48000); u32(192000); u16(4); u16(16); fputs("data", f); u32(n);
    fwrite(d.data(), 2, d.size(), f);
    fclose(f);
}

int main(int argc, char** argv) {
    if (argc < 4) { fprintf(stderr, "usage: see the head of sound_fixed.cpp\n"); return 1; }
    double start = atof(argv[2]), len = atof(argv[3]);
    int mode = 5, vol = 256;
    bool sw = false;
    std::string wavp, vecp, rtl = "rtl";
    for (int i = 4; i < argc; i++) {
        std::string a = argv[i];
        if (a == "--mode") mode = atoi(argv[++i]);
        else if (a == "--switch") sw = true;
        else if (a == "--vol") vol = atoi(argv[++i]);
        else if (a == "--wav") wavp = argv[++i];
        else if (a == "--vectors") vecp = argv[++i];
        else if (a == "--rtl") rtl = argv[++i];
    }
    vector<std::pair<long, int>> wr;
    {
        std::ifstream f(argv[1]);
        std::string t, b;
        while (f >> t >> b) wr.push_back({long(atof(t.c_str()) * 250000), int(strtol(b.c_str(), 0, 16))});
        if (wr.empty()) { fprintf(stderr, "no writes in %s\n", argv[1]); return 1; }
    }
    static Engine e;
    e.load(rtl);
    Chip chip;
    // vectors start at the beginning of the clip: earlier writes are made at once
    long skip = long(start * 250000);
    size_t wi = 0;
    for (long t = 0; t < skip; t++) {
        while (wi < wr.size() && wr[wi].first <= t) chip.write(wr[wi++].second);
        chip.tick();
    }
    long samples = long(len * 48000), t = 0;
    int p[3] = {0, 0, 0}, l[4] = {0, 0, 0, 0}, nbit = 0;
    vector<uint16_t> ticks, sv;
    vector<int16_t> audio;
    auto state = [&]() {
        for (int c = 0; c < 3; c++) p[c] = chip.period[c];
        for (int c = 0; c < 4; c++) l[c] = DAC[chip.att[c]];
        nbit = chip.lfsr & 1;
    };
    // the bench's inputs start all zero, until the first chip tick at clock 192
    bool pending = false;
    for (long n = 0; n < samples; n++) {
        long T = 1000 * n + 999;
        if (pending) { e.strobe(p, l, nbit); pending = false; }
        while (192 * (t + 1) <= T) {
            t++;
            while (wi < wr.size() && wr[wi].first <= skip + t) chip.write(wr[wi++].second);
            chip.tick();
            state();
            ticks.insert(ticks.end(), {uint16_t(p[0]), uint16_t(p[1]), uint16_t(p[2]), uint16_t(l[0]),
                                       uint16_t(l[1]), uint16_t(l[2]), uint16_t(l[3]), uint16_t(nbit)});
            if (192 * t < T) e.strobe(p, l, nbit);
            else pending = true;
        }
        int m = sw ? int((n / 4801) % 7) : mode;
        int v = sw ? ((n / 33000) % 3 == 1 ? 1023 : (n / 33000) % 3 == 2 ? 64 : 256) : vol;
        e.sample(p, l, m, v);
        sv.insert(sv.end(), {uint16_t(m), uint16_t(v), uint16_t(e.out[0]), uint16_t(e.out[1])});
        audio.push_back(int16_t(e.out[0]));
        audio.push_back(int16_t(e.out[1]));
    }
    double sq = 0, peak = 0;
    for (int16_t s : audio) { sq += double(s) * s; peak = std::max(peak, fabs(double(s))); }
    printf("%s %g+%g s setting %s: RMS %.2f dB, peak %.1f dB, above the knee %.3f %%\n",
           argv[1], start, len, sw ? "switching" : std::to_string(mode).c_str(),
           10 * log10(sq / audio.size() / 32768 / 32768 + 1e-20), 20 * log10(peak / 32768 + 1e-10),
           100.0 * e.limited / audio.size());
    if (!wavp.empty()) wav(wavp, audio);
    if (!vecp.empty()) {
        FILE* f = fopen(vecp.c_str(), "wb");
        if (!f) { perror(vecp.c_str()); return 1; }
        uint32_t nt = uint32_t(ticks.size() / 8), ns = uint32_t(samples);
        fwrite("CHIP", 4, 1, f); fwrite(&nt, 4, 1, f); fwrite(ticks.data(), 2, ticks.size(), f);
        fwrite(&ns, 4, 1, f); fwrite(sv.data(), 2, sv.size(), f);
        fclose(f);
    }
}
