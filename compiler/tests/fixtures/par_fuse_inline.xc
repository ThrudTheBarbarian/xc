// Blocks next to each other only once small methods and functions are
// inlined (#147): a Vec chain, two array functions, and a pair that stays
// apart (the second reads a neighbour's element of what the first writes).
#import "Stdio.xc"
#import "Par.xc"
#define N 100003
class Vec
{
    float* d;
    u32 n;
    void init(u32 len) { n = len; d = new float[len]; }
    Vec* mul(float s) { Vec* r = new Vec(n); float* rd = r.d; float* sd = d; u32 m = n; par { for (u32 i in 0..m) rd[i] = sd[i] * s; } return r; }
    Vec* add(Vec* o) { Vec* r = new Vec(n); float* rd = r.d; float* sd = d; float* od = o.d; u32 m = n; par { for (u32 i in 0..m) rd[i] = sd[i] + od[i]; } return r; }
}
void scale(float* dst, float* src, u32 n, float k) { par { for (u32 i in 0..n) dst[i] = src[i] * k; } }
void offset(float* dst, float* src, u32 n, float c) { par { for (u32 i in 0..n) dst[i] = src[i] + c; } }
void shift(float* dst, float* src, u32 n) { par { for (u32 i in 0..n) dst[i] = src[i] + 3.0; } }
void smooth(float* dst, float* src, u32 n) { par { for (u32 i in 0..n) dst[i] = src[i] + src[i + 1]; } }
float total(float* a, u32 n)
{
    float s = 0.0;
    for (u32 i = 0; i < n; i++) : serial
        s = s + a[i];
    return s;
}
i32 main(void)
{
    Vec* a = new Vec(N);
    Vec* b = new Vec(N);
    for (u32 i = 0; i < N; i++) : serial
        {
        a.d[i] = (float)(i % 13);
        b.d[i] = 1.0;
        }
    Vec* c = a.mul(2.0).add(b);
    Stdio.printf("vec %.1f\n", total(c.d, N));
    float* x = new float[N + 1];
    float* t = new float[N + 1];
    float* y = new float[N + 1];
    for (u32 i = 0; i < N + 1; i++) : serial
        x[i] = (float)(i % 101);
    scale(t, x, N, 2.0);
    offset(y, t, N, 1.0);
    Stdio.printf("pair %.1f\n", total(y, N));
    // The pair again, inside a loop of the program's: still one block.
    for (u32 r = 0; r < 3; r++) : serial
        {
        scale(t, x, N, 2.0);
        offset(y, t, N, 1.0);
        }
    Stdio.printf("again %.1f\n", total(y, N));
    t[N] = 0.0;
    shift(t, x, N - 1);
    smooth(y, t, N - 1);
    Stdio.printf("apart %.1f\n", total(y, N - 1));
    return 0;
}
