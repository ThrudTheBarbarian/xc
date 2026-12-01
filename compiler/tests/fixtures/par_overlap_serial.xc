//xtc-flags: target=arm64 --par-style=auto
// par_overlap_serial.xc: a lifted loop or a written par block whose arrays overlap,
// one written, runs serially (#942), and serially means the items one after
// another, each seeing what the items before it stored: never as SIMD lanes,
// which read several items' inputs before any of them stores. Each block is
// run on arrays shifted by +1, by -1, by part of the range, and in place, and
// its result is compared with a `: serial` loop's (a plain loop, never a
// block). Integer values, so the default goal (speed) cannot round them
// differently; par_overlap_serial_acc.xc is the float version.
#import "Stdio.xc"
#import "Par.xc"
u32 w[8];
u32 buf[300];
u32 ref[300];
// A loop around a counted inner loop (the shape that runs as lanes), and a map.
void nest(pointer op, pointer ip, u32 n)
    {
    u32* outp = (u32*)op;
    u32* inp = (u32*)ip;
    for (u32 i in 0..n)
        {
        u32 s = inp[i];
        for (u32 j in 0..8)
            s = s * (u32)3 + w[j];
        outp[i] = s;
        }
    }
void nestPlain(pointer op, pointer ip, u32 n)
    {
    u32* outp = (u32*)op;
    u32* inp = (u32*)ip;
    for (u32 i in 0..n) : serial
        {
        u32 s = inp[i];
        for (u32 j in 0..8)
            s = s * (u32)3 + w[j];
        outp[i] = s;
        }
    }
void mapit(pointer op, pointer ip, u32 n)
    {
    u32* outp = (u32*)op;
    u32* inp = (u32*)ip;
    for (u32 i in 0..n)
        outp[i] = inp[i] * (u32)2 + (u32)1;
    }
void mapPlain(pointer op, pointer ip, u32 n)
    {
    u32* outp = (u32*)op;
    u32* inp = (u32*)ip;
    for (u32 i in 0..n) : serial
        outp[i] = inp[i] * (u32)2 + (u32)1;
    }
// A par block the program wrote, with the same body as nest.
void written(pointer op, pointer ip, u32 n)
    {
    u32* outp = (u32*)op;
    u32* inp = (u32*)ip;
    par
        {
        for (u32 i in 0..n)
            {
            u32 s = inp[i];
            for (u32 j in 0..8)
                s = s * (u32)3 + w[j];
            outp[i] = s;
            }
        }
    }
void fill(u32* a)
    {
    for (u32 i in 0..300) : serial
        a[i] = (u32)(i % (u32)23) ;
    }
u32 hash(u32* a)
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
        w[k] = (u32)(k + (u32)1) ;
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
