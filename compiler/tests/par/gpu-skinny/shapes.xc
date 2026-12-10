// Skinny products (at most 8 rows) of many shapes, as hashes of the
// result's bits: the GPU's skinny kernel must give the CPU's (#927).
u32 gSeed;
f32 rnd(void)
    {
    gSeed = gSeed * (u32)1664525 + (u32)1013904223;
    return (f32)(gSeed >> 8) / 16777216.0 - 0.5;
    }
u64 hash(tensor<f32, 2> c, u64 m, u64 n)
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
void one(u64 m, u64 kk, u64 n, bool trans)
    {
    tensor<f32, 2> a = new tensor<f32, 2>(m, kk);
    for (u64 i = (u64)0; i < m; i = i + (u64)1)
        for (u64 k = (u64)0; k < kk; k = k + (u64)1)
            a[i, k] = rnd();
    tensor<f32, 2> c = new tensor<f32, 2>(m, n);
    if (trans)
        {
        tensor<f32, 2> w = new tensor<f32, 2>(n, kk);
        for (u64 j = (u64)0; j < n; j = j + (u64)1)
            for (u64 k = (u64)0; k < kk; k = k + (u64)1)
                w[j, k] = rnd();
        c.matmul(a, w.transpose());
        }
    else
        {
        tensor<f32, 2> b = new tensor<f32, 2>(kk, n);
        for (u64 k = (u64)0; k < kk; k = k + (u64)1)
            for (u64 j = (u64)0; j < n; j = j + (u64)1)
                b[k, j] = rnd();
        c.matmul(a, b);
        }
    Stdio.printf("m=%u k=%u n=%u %s %016lx\n", (u32)m, (u32)kk, (u32)n, trans ? "wT" : "b ", hash(c, m, n));
    }
i32 main(void)
    {
    gSeed = (u32)7;
    u64 ks[4];
    ks[0] = (u64)1; ks[1] = (u64)17; ks[2] = (u64)1000; ks[3] = (u64)4099;
    u64 ns[3];
    ns[0] = (u64)5; ns[1] = (u64)300; ns[2] = (u64)2051;
    for (u64 m = (u64)1; m <= (u64)8; m = m + (u64)1)
        for (u32 ki = (u32)0; ki < (u32)4; ki = ki + (u32)1)
            for (u32 ni = (u32)0; ni < (u32)3; ni = ni + (u32)1)
                {
                one(m, ks[ki], ns[ni], false);
                one(m, ks[ki], ns[ni], true);
                }
    return 0;
    }
