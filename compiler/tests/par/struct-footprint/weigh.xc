// A block over an array of structs with no GPU form (double on Apple GPUs; a
// static x86-64 program has none): its two arrays are apart, so it runs in
// parallel on the CPU (the struct array's footprint, #146 follow-up).
#import "Stdio.xc"
#import "Par.xc"
#define N 1000000
struct Q { double m; float x; float vx; i32 id; i32 pad; }
i32 main(void)
    {
    Q* qs = new Q[N];
    i32* out = new i32[N];
    for (u32 i = 0; i < N; i++) { qs[i].m = (double)(i % 13); qs[i].x = (float)(i % 100); qs[i].vx = 1.0f; qs[i].id = (i32)i; qs[i].pad = 0; }
    par weigh
    {
        for (u32 i in 0..N)
            out[i] = (i32)(qs[i].m * 2.0) + qs[i].id;
    }
    i64 s = 0;
    for (u32 i = 0; i < N; i++) s = s + (i64)out[i];
    Stdio.printf("%lld\n", s);
    return 0;
    }
