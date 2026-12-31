// inference_linear_kernels — Inference.linear at the sizes of a model's
// layers, through the CPU's kernels. Below 16 rows every output must be, bit
// for bit, the k-ordered chain under accuracy and the 64 lanes under speed
// (lane l the chain from +0.0 of the terms whose k is l modulo 64, the lanes
// then added in order), whether a kernel or the loops computed it: rows 1, 2,
// 4, 8 and 15, k and n 1024 and 2048 (bf16), and odd sizes past the kernels'
// blocks (every weight type). From 16 rows under speed the product is the
// matrix kernel's, so each output must lie within a rounding bound of the
// k-ordered chain, also with an output whose elements in a row are not
// adjacent, and the matrix path must have run where the target has one.
//xtc-na: xt6502, m68k, arm9 — tensors are not available on the 6502, and on the ST and the ARM9 the products outrun the simulator's time limit
#import "Stdio.xc"
#import "Inference.xc"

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

// The k-ordered chain, or the 64 lanes, of x's row and a widened weight row.
f32 chain(f32* xr, f32* wv, u64 kk, bool lanes)
    {
    if (!lanes)
        {
        f32 s = 0.0;
        for (u64 k = 0; k < kk; k++) : serial
            s = s + xr[k] * wv[k];
        return s;
        }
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

// Outputs of x [m, k] times a weight [n, k] (wt 0 f32, 1 bf16, 2 f16) that
// miss: below 16 rows (or under accuracy) bits other than the order's; from
// 16 rows under speed, further from the k-ordered chain than k units in the
// last place of the sum of the terms' magnitudes. With `tout` the output is
// the transpose of an [n, m] tensor.
u32 run(u32 wt, u64 m, u64 n, u64 kk, bool speed, bool tout)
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
    tensor<f32, 2> ot = new tensor<f32, 2>(n, m);
    tensor<f32, 2> o = tout ? ot.transpose() : new tensor<f32, 2>(m, n);
    if (wt == 1)
        Inference.linear(o, x, wb, speed);
    else if (wt == 2)
        Inference.linear(o, x, wh, speed);
    else
        Inference.linear(o, x, wf, speed);
    bool exact = !speed || m < 16;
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
            if (exact)
                {
                if (!same(chain(xr, wv, kk, speed), o[i, j]))
                    bad++;
                }
            else if (absf(o[i, j] - chain(xr, wv, kk, false)) > (f32)kk * mag * 1.2e-7)
                bad++;
            }
        }
    delete xr;
    delete wv;
    return bad;
    }

i32 main(void)
    {
    gSeed = 23;
#if (ARCH_arm64 && !OS_ios && !OS_android) || (ARCH_x86_64 && !OS_windows)
    bool kernel = true;
#else
    bool kernel = false;
#endif
    u64[5] rows;
    rows[0] = 1; rows[1] = 2; rows[2] = 4; rows[3] = 8; rows[4] = 15;
    // bf16 at a layer's sizes, below 16 rows: both orders
    u32 a = 0;
    u32 s = 0;
    for (u32 r = 0; r < 5; r++) : serial
        {
        a = a + run(1, rows[r], 1024, 1024, false, false) + run(1, rows[r], 2048, 1024, false, false)
              + run(1, rows[r], 1024, 2048, false, false);
        s = s + run(1, rows[r], 1024, 1024, true, false) + run(1, rows[r], 2048, 1024, true, false)
              + run(1, rows[r], 1024, 2048, true, false);
        }
    Stdio.printf("bf16 n, k 1024 and 2048, 1 to 15 rows: accuracy %u differ, speed %u differ from the lanes\n", a, s);
    for (u32 wt = 0; wt < 3; wt++) : serial
        {
        string name = wt == 1 ? "bf16" : (wt == 2 ? "f16" : "f32");
        // odd sizes: outputs past the kernels' passes, k past whole blocks
        a = 0;
        s = 0;
        for (u32 r = 0; r < 5; r++) : serial
            {
            a = a + run(wt, rows[r], 257, 300, false, false) + run(wt, rows[r], 7, 65, false, false)
                  + run(wt, rows[r], 97, 1030, false, false) + run(wt, rows[r], 3, 63, false, false);
            s = s + run(wt, rows[r], 257, 300, true, false) + run(wt, rows[r], 7, 65, true, false)
                  + run(wt, rows[r], 97, 1030, true, false) + run(wt, rows[r], 3, 63, true, false);
            }
        // 16 rows and more under speed: the matrix kernel
        i64 before = ParGemm.gemmRuns();
        u32 g = run(wt, 16, 1024, 2048, true, false) + run(wt, 17, 257, 300, true, false)
              + run(wt, 40, 97, 1030, true, false) + run(wt, 33, 130, 77, true, true);
        bool took = (ParGemm.gemmRuns() - before == (i64)4) == kernel;
        Stdio.printf("%s odd sizes, 1 to 15 rows: accuracy %u differ, speed %u differ from the lanes; 16 to 40 rows speed %u outside the bound, matrix path %s\n",
                     name, a, s, g, took ? "as expected" : "NOT as expected");
        }
    return 0;
    }
