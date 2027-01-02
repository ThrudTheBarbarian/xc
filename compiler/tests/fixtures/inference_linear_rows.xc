// inference_linear_rows — Inference.linear under speed at every row count
// from 1 to 64, with f32, bf16 and f16 weights, against the order each size
// documents, bit for bit. Below 16 rows it is the 64 lanes (lane l the chain
// from +0.0 of the terms whose k is l modulo 64, the lanes then added in
// order). From 16 rows on arm64 (not iOS or Android) it is the matrix
// kernel's order, each output the chain in k order from +0.0 with each
// multiply fused into its add, whichever kernel computes it: the SME linear
// kernel's four tiles by one or two by two, or the matrix kernel's tiles.
// Elsewhere with a matrix kernel (x86-64) an output must lie within a
// rounding bound of the k-ordered chain, and where there is none it is the
// 64 lanes. The weights have 97 and 130 rows (blocks of 64 and a part one),
// and k is 300 (past whole blocks of the kernel's transpose) or 77 (odd,
// which a 16-bit weight leaves to the matrix kernel's tiles).
//xtc-na: xt6502, m68k, arm9 — tensors are not available on the 6502, and on the ST and the ARM9 the products outrun the simulator's time limit
#import "Stdio.xc"
#import "Inference.xc"

#if ARCH_arm64 && !OS_ios && !OS_android
f32 fmaf(f32 a, f32 b, f32 c);
#endif

u32 gSeed;

f32 rnd(void)
    {
    gSeed = gSeed * 1664525 + 1013904223;
    return (f32)(gSeed >> 8) / 16777216.0 - 0.5;
    }

bool same(f32 a, f32 b)
    {
    return *(u32*)&a == *(u32*)&b;
    }

f32 absf(f32 v)
    {
    return v < 0.0 ? 0.0 - v : v;
    }

// The order of x's row and a widened weight row: 0 the k-ordered chain, 1
// the 64 lanes, 2 the fused chain.
f32 chain(f32* xr, f32* wv, u64 kk, u32 order)
    {
    if (order == 1)
        {
        f32 acc[64];
        for (u64 l = 0; l < 64; l++) : serial
            acc[l] = 0.0;
        for (u64 k = 0; k < kk; k++) : serial
            acc[k % 64] = acc[k % 64] + xr[k] * wv[k];
        f32 s = 0.0;
        for (u64 l = 0; l < 64; l++) : serial
            s = s + acc[l];
        return s;
        }
    f32 s = 0.0;
#if ARCH_arm64 && !OS_ios && !OS_android
    if (order == 2)
        {
        for (u64 k = 0; k < kk; k++) : serial
            s = fmaf(xr[k], wv[k], s);
        return s;
        }
#endif
    for (u64 k = 0; k < kk; k++) : serial
        s = s + xr[k] * wv[k];
    return s;
    }

// Outputs of x [m, k] times a weight [n, k] (wt 0 f32, 1 bf16, 2 f16) under
// speed that miss their order (`order` as chain's; 3 the bound: further from
// the k-ordered chain than k units in the last place of the sum of the
// terms' magnitudes).
u32 run(u32 wt, u64 m, u64 n, u64 kk, u32 order)
    {
    tensor<f32, 2> x = new tensor<f32, 2>(m, kk);
    for (u64 i = 0; i < m; i++) : serial
        for (u64 k = 0; k < kk; k++) : serial
            x[i, k] = rnd();
    tensor<f32, 2> wf = new tensor<f32, 2>(n, kk);
    tensor<bf16, 2> wb = new tensor<bf16, 2>(n, kk);
    tensor<f16, 2> wh = new tensor<f16, 2>(n, kk);
    for (u64 j = 0; j < n; j++) : serial
        for (u64 k = 0; k < kk; k++) : serial
            {
            f32 v = rnd();
            if (wt == 1)
                {
                wb[j, k] = (bf16)v;
                v = (f32)wb[j, k];
                }
            else if (wt == 2)
                {
                wh[j, k] = (f16)v;
                v = (f32)wh[j, k];
                }
            wf[j, k] = v;
            }
    tensor<f32, 2> o = new tensor<f32, 2>(m, n);
    if (wt == 1)
        Inference.linear(o, x, wb, true);
    else if (wt == 2)
        Inference.linear(o, x, wh, true);
    else
        Inference.linear(o, x, wf, true);
    u32 bad = 0;
    f32* xr = new f32[kk];
    f32* wv = new f32[kk];
    for (u64 i = 0; i < m; i++) : serial
        {
        for (u64 k = 0; k < kk; k++) : serial
            xr[k] = x[i, k];
        for (u64 j = 0; j < n; j++) : serial
            {
            f32 mag = 0.0;
            for (u64 k = 0; k < kk; k++) : serial
                {
                wv[k] = wf[j, k];
                mag = mag + absf(xr[k] * wv[k]);
                }
            if (order < 3)
                {
                if (!same(chain(xr, wv, kk, order), o[i, j]))
                    bad++;
                }
            else if (absf(o[i, j] - chain(xr, wv, kk, 0)) > (f32)kk * mag * 1.2e-7)
                bad++;
            }
        }
    delete xr;
    delete wv;
    return bad;
    }

i32 main(void)
    {
    gSeed = 41;
#if ARCH_arm64 && !OS_ios && !OS_android
    u32 big = 2;
    bool kernel = true;
#elif ARCH_x86_64 && !OS_windows
    u32 big = 3;
    bool kernel = true;
#else
    u32 big = 1;
    bool kernel = false;
#endif
    for (u32 wt = 0; wt < 3; wt++) : serial
        {
        string name = wt == 1 ? "bf16" : (wt == 2 ? "f16" : "f32");
        u32 s = 0;
        u32 g = 0;
        i64 runs = 0;
        for (u64 m = 1; m <= 64; m++) : serial
            {
            u32 order = m < 16 ? (u32)1 : big;
            i64 before = ParGemm.gemmRuns();
            u32 bad = run(wt, m, 97, 300, order);
            if (m % 8 == 0 || m == 17 || m == 33 || m == 49)
                bad = bad + run(wt, m, 130, 77, order);
            runs = runs + ParGemm.gemmRuns() - before;
            if (m < 16)
                s = s + bad;
            else
                g = g + bad;
            }
        // 49 row counts from 16, 8 of them (and 17, 33, 49) twice
        bool took = (runs == (i64)(49 + 10)) == kernel;
        Stdio.printf("%s 1 to 15 rows: %u differ from the lanes; 16 to 64 rows: %u differ from the order, matrix path %s\n",
                     name, s, g, took ? "as expected" : "NOT as expected");
        }
    return 0;
    }
