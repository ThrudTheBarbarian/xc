// Blocks fused across inlined methods with nothing left to check (#731):
// every array the first block writes is one the function allocated, and the
// second block's operand is another new object, or a parameter, made before
// the call. The fused block has no check before it and no copy as written.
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
Vec* axpb(Vec* a, float s, Vec* b) { return a.mul(s).add(b); }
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
    Stdio.printf("fresh %.1f\n", total(c.d, N));
    Vec* e = axpb(a, 3.0, b);
    Stdio.printf("passed %.1f\n", total(e.d, N));
    return 0;
}
