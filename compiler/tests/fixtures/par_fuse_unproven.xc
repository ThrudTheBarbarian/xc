// Blocks fused across inlined methods that xcc cannot prove apart (#731):
// both write and read arrays reached through objects, which may be one
// array, so the fused block keeps the check before it and the copy as
// written. twice(c, c) passes one Vec as both: the answer is the same.
#import "Stdio.xc"
#import "Par.xc"
#define N 100003
class Vec
{
    float* d;
    u32 n;
    void init(u32 len) { n = len; d = new float[len]; }
    void scale(float s) { float* sd = d; u32 m = n; par { for (u32 i in 0..m) sd[i] = sd[i] * s; } }
    void plus(Vec* o) { float* sd = d; float* od = o.d; u32 m = n; par { for (u32 i in 0..m) sd[i] = sd[i] + od[i]; } }
}
void twice(Vec* a, Vec* b) { a.scale(2.0); a.plus(b); }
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
    Vec* c = new Vec(N);
    for (u32 i = 0; i < N; i++) : serial
        {
        a.d[i] = (float)(i % 13);
        b.d[i] = 1.0;
        c.d[i] = (float)(i % 7);
        }
    twice(a, b);
    Stdio.printf("two %.1f\n", total(a.d, N));
    twice(c, c);
    Stdio.printf("one %.1f\n", total(c.d, N));
    return 0;
}
