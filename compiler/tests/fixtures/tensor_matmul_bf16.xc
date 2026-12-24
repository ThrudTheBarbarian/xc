//xtc-na: xt6502 — tensors of bf16 past the 6502's memory
// tensor_matmul_bf16.xc — matmul of tensor<bf16, 2> into tensor<f32, 2>
// (#154): a.matmul(b) and c.matmul(a, b), each element compared by bits with
// the same dot product by hand (k in order, multiply then add), as the
// default goal keeps it exact. Where the target has bf16 kernels (x86-64)
// the products call them; everywhere else the loop runs.
#import "Stdio.xc"

u32 gSeed;
bf16 nextValue(void)
    {
    gSeed = gSeed * (u32)1103515245 + (u32)12345;
    u32 r = (gSeed >> (u32)8) & (u32)65535;
    u16 bits = (u16)($3800 + ((r >> (u32)4) & (u32)$0FFF) + ((r & (u32)$8) != (u32)0 ? (u32)$8000 : (u32)0));
    return *(bf16*)&bits;
    }

i32 check(u8* what, tensor<f32, 2> c, tensor<bf16, 2> a, tensor<bf16, 2> b, u64 m, u64 n, u64 kk)
    {
    i32 bad = 0;
    u32 sum = (u32)0;
    for (u64 i = 0; i < m; i++)
        for (u64 j = 0; j < n; j++)
            {
            float s = 0.0;
            u64 k = 0;
            while (k < kk)
                {
                s = s + (float)a[i, k] * (float)b[k, j];
                k = k + 1;
                }
            float got = c[i, j];
            if (*(u32*)&got != *(u32*)&s)
                bad = bad + 1;
            sum = sum * (u32)31 + *(u32*)&got;
            }
    Stdio.printf("%s %lux%lux%lu: %s %u\n", what, m, n, kk, bad == 0 ? "ok" : "WRONG", sum);
    return bad;
    }

i32 run(u64 m, u64 n, u64 kk)
    {
    tensor<bf16, 2> a = new tensor<bf16, 2>(m, kk);
    tensor<bf16, 2> b = new tensor<bf16, 2>(kk, n);
    for (u64 i = 0; i < m; i++)
        for (u64 k = 0; k < kk; k++)
            a[i, k] = nextValue();
    for (u64 k = 0; k < kk; k++)
        for (u64 j = 0; j < n; j++)
            b[k, j] = nextValue();
    i32 bad = 0;
    tensor<f32, 2> c = a.matmul(b);
    bad = bad + check("bf16", c, a, b, m, n, kk);
    tensor<f32, 2> d = new tensor<f32, 2>(m, n);
    d.matmul(a, b);
    bad = bad + check("bf16 into", d, a, b, m, n, kk);
    return bad;
    }

i32 main(void)
    {
    gSeed = (u32)2026;
    i32 bad = run(5, 37, 19);
    bad = bad + run(40, 70, 300);
    return bad == 0 ? 0 : 1;
    }
