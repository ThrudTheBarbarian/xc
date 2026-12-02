// A convolution: out[i] = sum over k of w[k] * x[i + k]. The outer loop runs
// as lanes, each lane's x[i + k] one element past the last's, so the lanes
// read x as one vector at &x[i + k]. Called with out apart from x, and with
// out overlapping x (each store then feeds a later item's read: the vector
// head's run-time check leaves that call to the scalar loop). The answers are
// the scalar loop's.
#import "Stdio.xc"

void conv(float* x, float* w, float* out, u32 n, u32 kk)
{
    for (u32 i = (u32)0; i < n; i++)
    {
        float s = 0.0f;
        for (u32 k = (u32)0; k < kk; k++)
            s = s + w[k] * x[i + k];
        out[i] = s;
    }
}

u32 fold(float* v, u32 n)
{
    u32 h = (u32)0;
    for (u32 i = (u32)0; i < n; i++)
        h = h * (u32)31 + (u32)(i32)(v[i] * 4.0f);
    return h;
}

i32 main(void)
{
    float* x = new float[300];
    float* w = new float[16];
    float* out = new float[300];
    for (u32 i = (u32)0; i < (u32)300; i++)
        x[i] = (float)((i * (u32)7) % (u32)11) * 0.5f;
    for (u32 k = (u32)0; k < (u32)16; k++)
        w[k] = (float)((k * (u32)5) % (u32)4) - 1.0f;
    conv(x, w, out, (u32)250, (u32)16);
    u32 a = fold(out, (u32)250);
    conv(x, w, x + 3, (u32)200, (u32)16);
    u32 b = fold(x, (u32)300);
    conv(x, w, out, (u32)250, (u32)0);
    u32 c = fold(out, (u32)250);
    Stdio.printf("%u %u %u\n", a, b, c);
    return 0;
}
