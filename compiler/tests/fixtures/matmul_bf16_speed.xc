//xtc-na: xt6502, m68k — 600 KB of bf16 operands is past the 6502's memory, and the 70x75x1101 product in soft float on the 68000 runs past its simulator's instruction cap
// matmul_bf16_speed.xc — bf16 matrix products summed in f32 under
// :goal(speed) (#154). Where the target has bf16 kernels (x86-64) the nest
// calls the `_fast` one, which may take AMX or AVX512-BF16: they add a pair's
// (AMX: a row's) products in their own order and flush subnormals, so each
// result is checked against the f64 sum within f32 accumulation's bound,
// K * 2^-23 * the sum of |products|, not by bits. Normal values only (signs
// mixed), sizes with edge rows, columns and an odd K, and K = 0.
#import "Stdio.xc"

void mm(bf16* a, bf16* b, float* c, u32 m, u32 n, u32 kk)
    {
    for (u32 i = (u32)0; i < m; i++) :goal(speed)
        for (u32 j = (u32)0; j < n; j++)
            {
            float s = 0.0;
            for (u32 k = (u32)0; k < kk; k++)
                s = s + (float)a[i * kk + k] * (float)b[k * n + j];
            c[i * n + j] = s;
            }
    }

u32 gSeed;
bf16 nextValue(void)
    {
    gSeed = gSeed * (u32)1103515245 + (u32)12345;
    u32 r = (gSeed >> (u32)8) & (u32)65535;
    u16 bits = (u16)($3800 + ((r >> (u32)4) & (u32)$0FFF) + ((r & (u32)$8) != (u32)0 ? (u32)$8000 : (u32)0));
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
    for (u32 i = (u32)0; i < M; i++)
        for (u32 j = (u32)0; j < N; j++)
            {
            double want = 0.0d;
            double mag = 0.0d;
            for (u32 k = (u32)0; k < K; k++)
                {
                double p = (double)(float)a[i * K + k] * (double)(float)b[k * N + j];
                want = want + p;
                mag = mag + (p < 0.0d ? -p : p);
                }
            double err = (double)c[i * N + j] - want;
            if (err < 0.0d)
                err = -err;
            if (err > (double)(K + (u32)1) * mag / 8388608.0d + 1.0e-30d)
                bad = bad + 1;
            }
    Stdio.printf("bf16 speed %ux%ux%u: %s\n", M, N, K, bad == 0 ? "ok" : "WRONG");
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
    bad = bad + run((u32)70, (u32)75, (u32)1101);
    bad = bad + run((u32)4, (u32)20, (u32)0);
    return bad == 0 ? 0 : 1;
    }
