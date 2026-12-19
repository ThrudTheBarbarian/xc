// learn.xc — whether each block's GPU runs defer, learned per block (#1692):
// two blocks run over and over, and defer-learn.sh checks that auto times
// both ways and keeps one for each, with the CPU's answers throughout.
//   lone:  written, then read straight away: nothing to overlap.
//   ahead: written, then the host works on its own a while before reading.
#import "Stdio.xc"
#import "Par.xc"

#define N (1024 * 1024)

u32 sum(f32* p, u32 n)
{
    u32 s = 0;
    for (u32 i = 0; i < n; i += 997)
        s = s * (u32)31 + (u32)(i32)p[i];
    return s;
}

i32 main(void)
{
    f32* a = new f32[N];
    f32* b = new f32[N];
    f32* c = new f32[N];
    f32* h = new f32[N];
    for (u32 i = 0; i < N; i++) { a[i] = (f32)(i % 1000); h[i] = 0.0f; }
    u32 s = 0;
    for (u32 r = 0; r < 40; r++)
    {
        f32 k = (f32)r;
        par defer_learn_lone { for (u32 i in 0..N) b[i] = a[i] * 2.0f + k; }
        s = s * (u32)31 + sum(b, N);
        par defer_learn_ahead { for (u32 i in 0..N) c[i] = a[i] * 0.5f - k; }
        for (u32 i = 0; i < N; i++)
            h[i] = h[i] * 0.5f + a[i];
        s = s * (u32)31 + sum(c, N) + sum(h, N);
    }
    Stdio.printf("%u\n", s);
    return 0;
}
