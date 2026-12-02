// An escape-time loop counted by a u64, with a bound known only at run time,
// storing each count: the outer-loop vectoriser runs it as lanes with the
// counter in 32 bits, under its head's guard that the bound is below 2^31
// (C++'s size_t loops have this shape). The answer is the scalar loop's.
#import "Stdio.xc"

#define W 64

void render(u32* counts, u64 n)
{
    for (u64 i = (u64)0; i < n; i = i + (u64)1)
    {
        float cx = (float)(i % (u64)W) * (3.0f / 64.0f) - 2.0f;
        float cy = (float)(i / (u64)W) * (3.0f / 64.0f) - 1.5f;
        float x = 0.0f;
        float y = 0.0f;
        u32 k = (u32)0;
        while (k < (u32)64 && x * x + y * y < 4.0f)
        {
            float xt = x * x - y * y + cx;
            y = 2.0f * x * y + cy;
            x = xt;
            k = k + (u32)1;
        }
        counts[i] = k;
    }
}

i32 main(void)
{
    u32* counts = new u32[W * W];
    u64 n = (u64)(W * W) - (u64)5;
    counts[n] = (u32)7;
    render(counts, n);
    u32 sum = (u32)0;
    for (u32 i in 0..(u32)(W * W))
        sum = sum + counts[i] * (i % (u32)7 + (u32)1);
    Stdio.printf("%u %u %u\n", sum, counts[0], counts[(u32)(W * W / 2 + W / 2)]);
    return 0;
}
