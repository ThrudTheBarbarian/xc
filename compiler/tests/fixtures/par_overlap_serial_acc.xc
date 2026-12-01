//xtc-flags: target=arm64 --par-style=auto
// par_overlap_serial_acc.xc: par_overlap_serial.xc with float values under #goal accuracy:
// a block whose arrays overlap runs its items in order, so each value is the
// plain loop's bit for bit.
#goal accuracy
#import "Stdio.xc"
#import "Par.xc"
float w[8];
float buf[300];
float ref[300];
// A loop around a counted inner loop (the shape that runs as lanes), and a map.
void nest(pointer op, pointer ip, u32 n)
    {
    float* outp = (float*)op;
    float* inp = (float*)ip;
    for (u32 i in 0..n)
        {
        float s = inp[i];
        for (u32 j in 0..8)
            s = s * 0.5f + w[j];
        outp[i] = s;
        }
    }
void nestPlain(pointer op, pointer ip, u32 n)
    {
    float* outp = (float*)op;
    float* inp = (float*)ip;
    for (u32 i in 0..n) : serial
        {
        float s = inp[i];
        for (u32 j in 0..8)
            s = s * 0.5f + w[j];
        outp[i] = s;
        }
    }
void mapit(pointer op, pointer ip, u32 n)
    {
    float* outp = (float*)op;
    float* inp = (float*)ip;
    for (u32 i in 0..n)
        outp[i] = inp[i] * 0.75f + 1.0f;
    }
void mapPlain(pointer op, pointer ip, u32 n)
    {
    float* outp = (float*)op;
    float* inp = (float*)ip;
    for (u32 i in 0..n) : serial
        outp[i] = inp[i] * 0.75f + 1.0f;
    }
// A par block the program wrote, with the same body as nest.
void written(pointer op, pointer ip, u32 n)
    {
    float* outp = (float*)op;
    float* inp = (float*)ip;
    par
        {
        for (u32 i in 0..n)
            {
            float s = inp[i];
            for (u32 j in 0..8)
                s = s * 0.5f + w[j];
            outp[i] = s;
            }
        }
    }
void fill(float* a)
    {
    for (u32 i in 0..300) : serial
        a[i] = (float)(i % (u32)23) * 0.125f;
    }
u32 hash(float* a)
    {
    u32* b = (u32*)&a[0];
    u32 h = (u32)2166136261;
    for (u32 i in 0..300) : serial
        h = (h ^ b[i]) * (u32)16777619;
    return h;
    }
// kind 0 nest, 1 map, 2 written; out = &buf[100 + d], in = &buf[100].
void check(u32 kind, i32 d, u32 n)
    {
    fill(&buf[0]);
    fill(&ref[0]);
    pointer ob = (pointer)&buf[(u32)(100 + d)];
    pointer ib = (pointer)&buf[100];
    pointer orf = (pointer)&ref[(u32)(100 + d)];
    pointer irf = (pointer)&ref[100];
    if (kind == (u32)0) nest(ob, ib, n);
    if (kind == (u32)1) mapit(ob, ib, n);
    if (kind == (u32)2) written(ob, ib, n);
    if (kind == (u32)1) mapPlain(orf, irf, n);
    else nestPlain(orf, irf, n);
    u32 hb = hash(&buf[0]);
    u32 hr = hash(&ref[0]);
    Stdio.printf("kind %u shift %d n %u: %s %u\n", kind, d, n, hb == hr ? "same" : "DIFFERENT", hb);
    }
i32 main(void)
    {
    for (u32 k in 0..8) : serial
        w[k] = (float)(k + (u32)1) * 0.25f;
    i32 shifts[6];
    shifts[0] = 1; shifts[1] = -1; shifts[2] = 37; shifts[3] = -37; shifts[4] = 0; shifts[5] = 3;
    for (u32 kind in 0..3) : serial
        for (u32 s in 0..6) : serial
            {
            check(kind, shifts[s], (u32)150);
            check(kind, shifts[s], (u32)7);
            }
    return 0;
    }
