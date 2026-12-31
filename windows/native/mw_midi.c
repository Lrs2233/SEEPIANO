/*
 * mw_midi.c — Windows 电钢琴 MIDI 输入（winmm）：枚举 / 打开 / 轮询事件。
 *
 * 只在 Windows 构建里参与编译（Android 用 android.media.midi，Kotlin 侧）。
 * 输入事件进一个环形缓冲，Dart 侧定期 mw_midi_in_poll 取走。
 *   type: 1 = note on, 0 = note off, 2 = CC（目前只记 CC64 延音踏板）
 */
#if defined(_WIN32)
#define MW_EXPORT __declspec(dllexport)
#include <windows.h>
#include <mmsystem.h>
#include <string.h>

#define MW_MIDI_IN_RING 4096

typedef struct {
    double t;
    int type;
    int key;
    int vel;
    int ch;
} MwMidiInEvent;

static MwMidiInEvent g_in_ring[MW_MIDI_IN_RING];
static int g_in_head = 0;
static int g_in_tail = 0;
static CRITICAL_SECTION g_in_cs;
static int g_in_cs_ready = 0;
static HMIDIIN g_in_handle = NULL;

static double mw_midi_now_sec(void) {
    static LARGE_INTEGER freq;
    static int have = 0;
    LARGE_INTEGER c;
    if (!have) {
        QueryPerformanceFrequency(&freq);
        have = 1;
    }
    QueryPerformanceCounter(&c);
    return (double)c.QuadPart / (double)freq.QuadPart;
}

static void mw_midi_push(double t, int type, int key, int vel, int ch) {
    if (!g_in_cs_ready) return;
    EnterCriticalSection(&g_in_cs);
    int next = (g_in_head + 1) % MW_MIDI_IN_RING;
    if (next != g_in_tail) {
        g_in_ring[g_in_head].t = t;
        g_in_ring[g_in_head].type = type;
        g_in_ring[g_in_head].key = key;
        g_in_ring[g_in_head].vel = vel;
        g_in_ring[g_in_head].ch = ch;
        g_in_head = next;
    }
    LeaveCriticalSection(&g_in_cs);
}

static void CALLBACK mw_midi_in_proc(HMIDIIN h, UINT msg, DWORD_PTR inst, DWORD_PTR p1, DWORD_PTR p2) {
    (void)h;
    (void)inst;
    (void)p2;
    if (msg != MIM_DATA) return;
    DWORD data = (DWORD)p1;
    int status = (int)(data & 0xFF);
    int d1 = (int)((data >> 8) & 0xFF);
    int d2 = (int)((data >> 16) & 0xFF);
    int kind = status & 0xF0;
    int ch = status & 0x0F;
    double t = mw_midi_now_sec();
    if (kind == 0x90) {
        if (d2 > 0) mw_midi_push(t, 1, d1, d2, ch);
        else mw_midi_push(t, 0, d1, 0, ch);
    } else if (kind == 0x80) {
        mw_midi_push(t, 0, d1, d2, ch);
    } else if (kind == 0xB0) {
        mw_midi_push(t, 2, d1, d2, ch); /* 所有 CC（含 CC64 踏板） */
    } else if (kind == 0xE0) {
        mw_midi_push(t, 3, (d2 << 7) | d1, 0, ch); /* pitch bend 0..16383 */
    } else if (kind == 0xC0) {
        mw_midi_push(t, 4, d1, 0, ch); /* program change */
    }
}

MW_EXPORT int mw_midi_in_count(void) { return (int)midiInGetNumDevs(); }

MW_EXPORT int mw_midi_in_name(int index, char* out, int cap) {
    if (!out || cap <= 0) return -1;
    out[0] = 0;
    MIDIINCAPSW caps;
    if (midiInGetDevCapsW((UINT_PTR)index, &caps, sizeof(caps)) != MMSYSERR_NOERROR) return -1;
    int n = WideCharToMultiByte(CP_UTF8, 0, caps.szPname, -1, out, cap, NULL, NULL);
    if (n <= 0) out[0] = 0;
    return 0;
}

MW_EXPORT int mw_midi_in_open(int index) {
    if (!g_in_cs_ready) {
        InitializeCriticalSection(&g_in_cs);
        g_in_cs_ready = 1;
    }
    if (g_in_handle) {
        midiInStop(g_in_handle);
        midiInReset(g_in_handle);
        midiInClose(g_in_handle);
        g_in_handle = NULL;
    }
    g_in_head = g_in_tail = 0;
    if (midiInOpen(&g_in_handle, (UINT)index, (DWORD_PTR)mw_midi_in_proc, 0,
                   CALLBACK_FUNCTION) != MMSYSERR_NOERROR) {
        g_in_handle = NULL;
        return -1;
    }
    if (midiInStart(g_in_handle) != MMSYSERR_NOERROR) {
        midiInClose(g_in_handle);
        g_in_handle = NULL;
        return -2;
    }
    return 0;
}

MW_EXPORT void mw_midi_in_close(void) {
    if (g_in_handle) {
        midiInStop(g_in_handle);
        midiInReset(g_in_handle);
        midiInClose(g_in_handle);
        g_in_handle = NULL;
    }
    g_in_head = g_in_tail = 0;
}

MW_EXPORT int mw_midi_in_is_open(void) { return g_in_handle ? 1 : 0; }

/* 取走最多 max 条事件（FIFO）；返回条数。 */
MW_EXPORT int mw_midi_in_poll(double* times, int* types, int* keys, int* vels, int* chans, int max) {
    if (!g_in_cs_ready || !times || !types || !keys || !vels || !chans || max <= 0) return 0;
    int n = 0;
    EnterCriticalSection(&g_in_cs);
    while (g_in_tail != g_in_head && n < max) {
        MwMidiInEvent* e = &g_in_ring[g_in_tail];
        times[n] = e->t;
        types[n] = e->type;
        keys[n] = e->key;
        vels[n] = e->vel;
        chans[n] = e->ch;
        g_in_tail = (g_in_tail + 1) % MW_MIDI_IN_RING;
        n++;
    }
    LeaveCriticalSection(&g_in_cs);
    return n;
}

#endif /* _WIN32 */
