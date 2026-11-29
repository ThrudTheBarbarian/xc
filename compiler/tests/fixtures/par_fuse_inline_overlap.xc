// The check before a pair made adjacent (#147): h over x, which the first
// block writes (any argument), runs the two blocks as written; over w, as one.
#import "Stdio.xc"
#import "Par.xc"
#define N 4096
class H
{
    u32 n;
}
void keep(float* x, u32 n) { par { for (u32 i in 0..n) x[i] = x[i] * 1.0; } }
void plus(float* y, float* z, H* h) { u32 m = h.n; par { for (u32 i in 0..m) y[i] = z[i] + 1.0; } }
i32 main(i32 argc, u8** argv)
{
    float* x = new float[N];
    float* y = new float[N];
    float* z = new float[N];
    float* w = new float[N];
    for (u32 i = 0; i < N; i++) : serial
        z[i] = (float)(i % 7);
    // h over x (the first block writes it) when argc > 1, else over w.
    float* home = argc > 1 ? x : w;
    H* h = (H*)(void*)&home[64];
    h.n = N;
    keep(x, N);
    plus(y, z, h);
    float s = 0.0;
    for (u32 i = 0; i < N; i++) : serial
        s = s + y[i];
    Stdio.printf("%.1f %u\n", s, h.n);
    return 0;
}
