//xtc-na: xt6502, m68k — 600 KB of bf16 operands is past the 6502's memory, and the 70x75x1100 product (K past one 1024 block) in soft float on the 68000 runs past its simulator's instruction cap
// matmul_bf16.xc — matrix products of bf16 values summed in f32 (#154): where
// the target has bf16 kernels (x86-64) each nest calls one, and under the
// default goal it must give the loop's answer bit for bit: products exact in
// f32, sums in k order, not fused, subnormals kept. The check is the same dot
// product written as one loop per element (no nest to recognise), compared
// by bits. Sizes with edge columns, signed zeros, subnormal values and
// products, large values whose sums round, and K = 0.
#import "Stdio.xc"

void mm(bf16* a, bf16* b, float* c, u32 m, u32 n, u32 kk)
    {
    for (u32 i = (u32)0; i < m; i++)
        for (u32 j = (u32)0; j < n; j++)
            {
            float s = 0.0;
            for (u32 k = (u32)0; k < kk; k++)
                s = s + (float)a[i * kk + k] * (float)b[k * n + j];
            c[i * n + j] = s;
            }
    }

// One element, k in order: the loop's own arithmetic.
float dotAt(bf16* a, bf16* b, u32 i, u32 j, u32 n, u32 kk)
    {
    float s = 0.0;
    u32 k = (u32)0;
    while (k < kk)
        {
        s = s + (float)a[i * kk + k] * (float)b[k * n + j];
        k = k + (u32)1;
        }
    return s;
    }

u32 gSeed;
bf16 nextValue(void)
    {
    gSeed = gSeed * (u32)1103515245 + (u32)12345;
    u32 r = (gSeed >> (u32)8) & (u32)65535;
    u32 kind = r & (u32)15;
    u16 bits;
    if (kind == (u32)0)
        bits = (u16)$8000;                       // -0
    else if (kind == (u32)1)
        bits = (u16)(r >> (u32)9);               // a subnormal (or +0)
    else if (kind == (u32)2)
        bits = (u16)($4F00 + (r >> (u32)10));    // large (about 2^31): sums round
    else
        bits = (u16)($3800 + ((r >> (u32)4) & (u32)$0FFF) + ((r & (u32)$8) != (u32)0 ? (u32)$8000 : (u32)0));
    return *(bf16*)&bits;
    }

i32 run(u32 M, u32 N, u32 K)
    {
    bf16* a = new bf16[M * K + (u32)1];
    bf16* b = new bf16[K * N + (u32)1];
    float* c = new float[M * N + (u32)1];
    for (u32 i = (u32)0; i < M * K; i++) a[i] = nextValue();
    for (u32 i = (u32)0; i < K * N; i++) b[i] = nextValue();
    mm(a, b, c, M, N, K);
    i32 bad = 0;
    u32 sum = (u32)0;
    for (u32 i = (u32)0; i < M; i++)
        for (u32 j = (u32)0; j < N; j++)
            {
            float want = dotAt(a, b, i, j, N, K);
            u32 got = *(u32*)&c[i * N + j];
            if (got != *(u32*)&want)
                bad = bad + 1;
            sum = sum * (u32)31 + got;
            }
    Stdio.printf("bf16 %ux%ux%u: %s %u\n", M, N, K, bad == 0 ? "ok" : "WRONG", sum);
    delete a;
    delete b;
    delete c;
    return bad;
    }

i32 main(void)
    {
    gSeed = (u32)2026;
    i32 bad = run((u32)5, (u32)37, (u32)19);
    bad = bad + run((u32)16, (u32)64, (u32)40);
    bad = bad + run((u32)70, (u32)75, (u32)1100);
    bad = bad + run((u32)4, (u32)20, (u32)0);
    return bad == 0 ? 0 : 1;
    }
