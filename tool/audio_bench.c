// 离线 benchmark: 用 TSF 渲染指定时间窗，测量声部占用 & CPU 实时因子。
// 用法: audio_bench.exe <sf2> <events.bin> <maxVoices> <startSec> <endSec>
#ifdef _WIN32
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#endif

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>

#include "../windows/native/tsf_impl.c"

#ifdef _WIN32
static double now_sec(void) {
    static LARGE_INTEGER freq;
    static int init = 0;
    LARGE_INTEGER t;
    if (!init) { QueryPerformanceFrequency(&freq); init = 1; }
    QueryPerformanceCounter(&t);
    return (double)t.QuadPart / (double)freq.QuadPart;
}
#else
#include <time.h>
static double now_sec(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return ts.tv_sec + ts.tv_nsec / 1e9;
}
#endif

typedef struct { double t; int type; int key; int vel; } Ev;

static int cmp_ev(const void* a, const void* b) {
    const Ev* x = (const Ev*)a;
    const Ev* y = (const Ev*)b;
    if (x->t < y->t) return -1;
    if (x->t > y->t) return 1;
    if (x->type != y->type) return x->type - y->type; /* off(0) before on(1) */
    return 0;
}


/* 与 mw_audio.c 相同的 look-ahead 限幅器（bench 验证用） */
#define BL_LA 240
static float bl_l[BL_LA], bl_r[BL_LA];
static int bl_pos = 0; static float bl_env = 0.0f, bl_gain = 1.0f;
static float bl_min_gain = 1.0f;
static void bench_limiter(float* out, int frames) {
    const float threshold = 0.98f;
    for (int i = 0; i < frames; i++) {
        float l = out[i * 2], r = out[i * 2 + 1];
        float al = l < 0 ? -l : l, ar = r < 0 ? -r : r;
        float pk = al > ar ? al : ar;
        if (pk > bl_env) bl_env = pk; else bl_env *= 0.9997f;
        float target = bl_env > threshold ? threshold / bl_env : 1.0f;
        if (target < bl_gain) bl_gain += (target - bl_gain) * 0.25f;
        else bl_gain += (target - bl_gain) * 0.0002f;
        float dl = bl_l[bl_pos], dr = bl_r[bl_pos];
        bl_l[bl_pos] = l; bl_r[bl_pos] = r;
        if (++bl_pos >= BL_LA) bl_pos = 0;
        out[i * 2] = dl * bl_gain; out[i * 2 + 1] = dr * bl_gain;
        if (bl_gain < bl_min_gain) bl_min_gain = bl_gain;
    }
}

int main(int argc, char** argv) {
    if (argc < 6) { fprintf(stderr, "usage: audio_bench sf2 events.bin maxVoices startSec endSec\n"); return 2; }
    const char* sf2 = argv[1];
    const char* bin = argv[2];
    int cap = atoi(argv[3]);
    double start = atof(argv[4]);
    double end = atof(argv[5]);

    FILE* fp = fopen(bin, "rb");
    if (!fp) { fprintf(stderr, "cannot open events\n"); return 3; }
    int count = 0;
    if (fread(&count, 4, 1, fp) != 1) { fprintf(stderr, "bad events\n"); return 3; }
    Ev* ev = (Ev*)malloc(sizeof(Ev) * (size_t)count * 2);
    double* ton = (double*)malloc(sizeof(double) * (size_t)count);
    double* toff = (double*)malloc(sizeof(double) * (size_t)count);
    int* keys = (int*)malloc(sizeof(int) * (size_t)count);
    int* vels = (int*)malloc(sizeof(int) * (size_t)count);
    for (int i = 0; i < count; i++) {
        double a, b; int k, v;
        if (fread(&a, 8, 1, fp) != 1 || fread(&b, 8, 1, fp) != 1 || fread(&k, 4, 1, fp) != 1 || fread(&v, 4, 1, fp) != 1) break;
        ton[i] = a; toff[i] = b; keys[i] = k; vels[i] = v;
        ev[2 * i].t = a; ev[2 * i].type = 1; ev[2 * i].key = k; ev[2 * i].vel = v > 0 ? v : 1;
        ev[2 * i + 1].t = b; ev[2 * i + 1].type = 0; ev[2 * i + 1].key = k; ev[2 * i + 1].vel = 0;
    }
    fclose(fp);
    qsort(ev, (size_t)count * 2, sizeof(Ev), cmp_ev);

    double t0 = now_sec();
    tsf* f = tsf_load_filename(sf2);
    if (!f) { fprintf(stderr, "sf2 load failed\n"); return 4; }
    fprintf(stderr, "loaded %.1fs presetNum=%d\n", now_sec() - t0, f->presetNum);
    tsf_set_output(f, TSF_STEREO_INTERLEAVED, 48000, 0.0f);
    tsf_set_max_voices(f, cap);

    /* 模拟 seek 到 start：重放 <=start 的事件得到 active keys，再 note_on */
    int i = 0;
    int active[128]; memset(active, 0, sizeof(active));
    while (i < count * 2 && ev[i].t <= start) {
        if (ev[i].type == 1) active[ev[i].key] = ev[i].vel; else active[ev[i].key] = 0;
        i++;
    }
    tsf_reset(f);
    for (int k = 0; k < 128; k++) if (active[k] > 0) tsf_note_on(f, 0, k, (float)active[k] / 127.0f);
    int cursor = i;

    const int block = 480; /* 10ms */
    float buf[960];
    double pos = start;
    double wall = 0.0, maxBlock = 0.0;
    long blocks = 0, saturated = 0;
    int maxPlaying = 0;
    double peakAbs = 0.0, rmsSum = 0.0;
    long clipSamples = 0, totalSamples = 0;
    while (pos < end) {
        double t_end = pos + (double)block / 48000.0;
        while (cursor < count * 2 && ev[cursor].t < t_end) {
            Ev* e = &ev[cursor++];
            if (e->type == 1) tsf_note_on(f, 0, e->key, (float)e->vel / 127.0f);
            else tsf_note_off(f, 0, e->key);
        }
        double a = now_sec();
        tsf_render_float(f, buf, block, 0);
        double dt = now_sec() - a;
        bench_limiter(buf, block);
        wall += dt; blocks++;
        for (int s2 = 0; s2 < block * 2; s2++) {
            double x = buf[s2] < 0 ? -buf[s2] : buf[s2];
            if (x > peakAbs) peakAbs = x;
            if (x > 1.0) clipSamples++;
            rmsSum += (double)buf[s2] * (double)buf[s2];
        }
        totalSamples += block * 2;
        if (dt > maxBlock) maxBlock = dt;
        int playing = 0;
        for (int v = 0; v < f->voiceNum; v++) if (f->voices[v].playingPreset != -1) playing++;
        if (playing > maxPlaying) maxPlaying = playing;
        if (playing >= cap) saturated++;
        pos = t_end;
    }
    double audio = end - start;
    printf("cap=%d  range=%.0f-%.0fs  wall=%.2fs audio=%.0fs RTF=%.2f  maxBlock=%.2fms  maxPlaying=%d/%d  saturatedBlocks=%ld/%ld\n",
           cap, start, end, wall, audio, wall / audio, maxBlock * 1000.0, maxPlaying, cap, saturated, blocks);
    printf("        peak=%.3f  clipped=%.2f%%  rms=%.3f  minGain=%.3f\n", peakAbs, 100.0 * (double)clipSamples / (double)totalSamples, sqrt(rmsSum / (double)totalSamples), bl_min_gain);
    tsf_close(f);
    free(ev); free(ton); free(toff); free(keys); free(vels);
    return 0;
}
