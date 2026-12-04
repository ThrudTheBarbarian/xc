//xtc-flags: target=arm64 --par-style=auto
//xtc-na: wasm32 — the small path is the native CPU's; WebGPU would dispatch every one of its runs
// par_small_range.xc: blocks called many times over small ranges (#957).
// After a block's first run, a run of few items goes on the calling thread
// without the device choice; each shape must still give what its `: serial`
// loop gives, call after call, at every size from 1 to 600 items: a lifted
// map and sum, a written map, sum and max, arrays that overlap at shift +1
// and -1 (the items run in order, #942), and a guarded block whose offset
// lets its items meet (off 1) or not (off n). Integer values, so the
// default goal cannot round them differently. 600 rounds visit every size
// once (37 and 600 share no factor), few enough for XC_PAR=gpu, where each
// run is a dispatch of its own.
#import "Stdio.xc"
#import "Par.xc"

u32 src[1300];
u32 dst[1300];
u32 ref[1300];
u32 buf[1300];
u32 bref[1300];

void mapLifted(u32* outp, u32* inp, u32 n, u32 k)
    {
    for (u32 i in 0..n)
        outp[i] = inp[i] * (u32)3 + k;
    }

void mapPlain(u32* outp, u32* inp, u32 n, u32 k)
    {
    for (u32 i in 0..n) : serial
        outp[i] = inp[i] * (u32)3 + k;
    }

u32 sumLifted(u32* inp, u32 n)
    {
    u32 s = (u32)7;
    for (u32 i in 0..n)
        s = s + (inp[i] ^ (i * (u32)2654435761));
    return s;
    }

u32 sumPlain(u32* inp, u32 n)
    {
    u32 s = (u32)7;
    for (u32 i in 0..n) : serial
        s = s + (inp[i] ^ (i * (u32)2654435761));
    return s;
    }

void mapWritten(u32* outp, u32* inp, u32 n, u32 k)
    {
    par smallmap
        {
        for (u32 i in 0..n)
            outp[i] = inp[i] * (u32)5 + k;
        }
    }

void mapWrittenPlain(u32* outp, u32* inp, u32 n, u32 k)
    {
    for (u32 i in 0..n) : serial
        outp[i] = inp[i] * (u32)5 + k;
    }

u32 sumWritten(u32* inp, u32 n)
    {
    u32 s = (u32)1;
    u32 m = (u32)0;
    par smallsum :reduce(+ s) :reduce(max m)
        {
        for (u32 i in 0..n)
            {
            s = s + inp[i] * (u32)3;
            if (inp[i] > m)
                m = inp[i];
            }
        }
    return s ^ (m * (u32)31);
    }

u32 sumWrittenPlain(u32* inp, u32 n)
    {
    u32 s = (u32)1;
    u32 m = (u32)0;
    for (u32 i in 0..n) : serial
        {
        s = s + inp[i] * (u32)3;
        if (inp[i] > m)
            m = inp[i];
        }
    return s ^ (m * (u32)31);
    }

void guarded(u32* a, u32 n, u32 off)
    {
    par smallguard
        {
        for (u32 i in 0..n)
            a[i + off] = a[i] * (u32)3 + (u32)1;
        }
    }

void guardedPlain(u32* a, u32 n, u32 off)
    {
    for (u32 i in 0..n) : serial
        a[i + off] = a[i] * (u32)3 + (u32)1;
    }

void fill(u32* a, u32 seed)
    {
    for (u32 i in 0..1300) : serial
        a[i] = (i * (u32)2246822519) ^ seed;
    }

bool same(u32* a, u32* b)
    {
    for (u32 i in 0..1300) : serial
        if (a[i] != b[i])
            return false;
    return true;
    }

u32 hash(u32* a, u32 h)
    {
    for (u32 i in 0..1300) : serial
        h = (h ^ a[i]) * (u32)16777619;
    return h;
    }

i32 main(void)
    {
    u32 bad[8];
    for (u32 k in 0..8) : serial
        bad[k] = (u32)0;
    u32 h = (u32)2166136261;
    fill(&src[0], (u32)99);
    for (u32 r in 0..600) : serial
        {
        u32 n = (u32)1 + (r * (u32)37) % (u32)600;
        u32 k = r & (u32)15;
        // A map and a sum the compiler made blocks of.
        mapLifted(&dst[0], &src[0], n, k);
        mapPlain(&ref[0], &src[0], n, k);
        if (!same(&dst[0], &ref[0])) bad[0] = bad[0] + (u32)1;
        u32 a = sumLifted(&dst[0], n);
        if (a != sumPlain(&ref[0], n)) bad[1] = bad[1] + (u32)1;
        h = (h ^ a) * (u32)16777619;
        // The same written as blocks.
        mapWritten(&dst[0], &src[0], n, k);
        mapWrittenPlain(&ref[0], &src[0], n, k);
        if (!same(&dst[0], &ref[0])) bad[2] = bad[2] + (u32)1;
        u32 b = sumWritten(&dst[0], n);
        if (b != sumWrittenPlain(&ref[0], n)) bad[3] = bad[3] + (u32)1;
        h = (h ^ b) * (u32)16777619;
        // Output one element past the input, then one before it.
        fill(&buf[0], r);
        fill(&bref[0], r);
        mapLifted(&buf[1], &buf[0], n, k);
        mapPlain(&bref[1], &bref[0], n, k);
        if (!same(&buf[0], &bref[0])) bad[4] = bad[4] + (u32)1;
        mapLifted(&buf[0], &buf[1], n, k);
        mapPlain(&bref[0], &bref[1], n, k);
        if (!same(&buf[0], &bref[0])) bad[5] = bad[5] + (u32)1;
        h = hash(&buf[0], h);
        // A guard: off 1, each item reads the one before it; off n, apart.
        guarded(&buf[0], n, (u32)1);
        guardedPlain(&bref[0], n, (u32)1);
        if (!same(&buf[0], &bref[0])) bad[6] = bad[6] + (u32)1;
        guarded(&buf[0], n, n);
        guardedPlain(&bref[0], n, n);
        if (!same(&buf[0], &bref[0])) bad[7] = bad[7] + (u32)1;
        h = hash(&buf[0], h);
        }
    Stdio.printf("map %u sum %u wmap %u wsum %u shift+1 %u shift-1 %u guard1 %u guardn %u\n",
                 bad[0], bad[1], bad[2], bad[3], bad[4], bad[5], bad[6], bad[7]);
    Stdio.printf("%u\n", h);
    return 0;
    }
