// Inference.linear with f32, bf16 and f16 weights, m = 1..8 rows and k and n
// with tails, in k order and in skinnyW's speed order (64 lanes), as hashes
// of the result's bits: the GPU's skinny kernels (their bf16 and f16 weights
// widened in the kernel) must give the CPU's (#927).
#import "Stdio.xc"
#import "Inference.xc"

u32 gSeed;
f32 rnd(void)
    {
    gSeed = gSeed * (u32)1664525 + (u32)1013904223;
    return (f32)(gSeed >> 8) / 16777216.0 - 0.5;
    }
u64 bitsHash(tensor<f32, 2> c, u64 m, u64 n)
    {
    u64 h = (u64)1469598103934665603;
    for (u64 i = (u64)0; i < m; i = i + (u64)1)
        for (u64 j = (u64)0; j < n; j = j + (u64)1)
            {
            f32 v = c[i, j];
            u32 b = *(u32*)&v;
            h = (h ^ (u64)b) * (u64)1099511628211;
            }
    return h;
    }
void one(u64 m, u64 k, u64 n)
    {
    tensor<f32, 2> x = new tensor<f32, 2>(m, k);
    for (u64 i = (u64)0; i < m; i = i + (u64)1)
        for (u64 j = (u64)0; j < k; j = j + (u64)1)
            x[i, j] = rnd();
    tensor<f32, 2> w32 = new tensor<f32, 2>(n, k);
    tensor<bf16, 2> wb = new tensor<bf16, 2>(n, k);
    tensor<f16, 2> wh = new tensor<f16, 2>(n, k);
    for (u64 o = (u64)0; o < n; o = o + (u64)1)
        for (u64 j = (u64)0; j < k; j = j + (u64)1)
            {
            f32 v = rnd();
            w32[o, j] = v;
            wb[o, j] = (bf16)v;
            wh[o, j] = (f16)v;
            }
    tensor<f32, 2> c = new tensor<f32, 2>(m, n);
    for (u32 sp = (u32)0; sp < (u32)2; sp = sp + (u32)1)
        {
        bool speed = sp == (u32)1;
        Inference.linear(c, x, w32, speed);
        u64 h0 = bitsHash(c, m, n);
        Inference.linear(c, x, wb, speed);
        u64 h1 = bitsHash(c, m, n);
        Inference.linear(c, x, wh, speed);
        u64 h2 = bitsHash(c, m, n);
        Stdio.printf("m=%u k=%u n=%u %s %016lx %016lx %016lx\n", (u32)m, (u32)k, (u32)n, speed ? "lanes" : "kord ", h0, h1, h2);
        }
    }
i32 main(void)
    {
    gSeed = (u32)11;
    u64 ks[3];
    ks[0] = (u64)1; ks[1] = (u64)67; ks[2] = (u64)1030;
    u64 ns[3];
    ns[0] = (u64)3; ns[1] = (u64)129; ns[2] = (u64)2050;
    for (u64 m = (u64)1; m <= (u64)8; m = m + (u64)1)
        for (u32 ki = (u32)0; ki < (u32)3; ki = ki + (u32)1)
            for (u32 ni = (u32)0; ni < (u32)3; ni = ni + (u32)1)
                one(m, ks[ki], ns[ni]);
    return 0;
    }
