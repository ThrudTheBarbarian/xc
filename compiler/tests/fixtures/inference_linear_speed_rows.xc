// inference_linear_speed_rows — Inference.linear's speed order on each side
// of 16 rows. At 15 rows every output must be, bit for bit, the 64 lanes
// (lane l the chain from +0.0 of the terms whose k is l modulo 64, the lanes
// then added in order); at 16 rows the product runs in the matrix kernel's
// tiles (the weight widened to f32), so each output must lie within a
// rounding bound of the k-ordered chain, and the matrix path must have run
// where the target has one. Under accuracy both stay the k-ordered chain bit
// for bit. f32, bf16 and f16 weights, as stored ([n, k]) and as the
// transpose of a [k, n] tensor.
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

f32 absf(f32 v)
    {
    return v < 0.0 ? 0.0 - v : v;
    }

// Outputs of x [m, k] times a weight [n, k] (wt 0 f32, 1 bf16, 2 f16; with
// `tview` the transpose of a [k, n] tensor) that miss: bits other than the
// order's (`exact`), or else further from the k-ordered chain than k units
// in the last place of the sum of the terms' magnitudes.
u32 run(u32 wt, u64 m, u64 n, u64 kk, bool speed, bool tview, bool exact)
    {
    tensor<f32, 2> x = new tensor<f32, 2>(m, kk);
    for (u64 i = 0; i < m; i++) : serial
        for (u64 k = 0; k < kk; k++) : serial
            x[i, k] = rnd();
    tensor<f32, 2> wf = new tensor<f32, 2>(n, kk);
    tensor<f32, 2> wtf = new tensor<f32, 2>(kk, n);
    tensor<bf16, 2> wb = new tensor<bf16, 2>(n, kk);
    tensor<bf16, 2> wtb = new tensor<bf16, 2>(kk, n);
    tensor<f16, 2> wh = new tensor<f16, 2>(n, kk);
    tensor<f16, 2> wth = new tensor<f16, 2>(kk, n);
    for (u64 j = 0; j < n; j++) : serial
        for (u64 k = 0; k < kk; k++) : serial
            {
            f32 v = rnd();
            wb[j, k] = (bf16)v;
            wtb[k, j] = (bf16)v;
            wh[j, k] = (f16)v;
            wth[k, j] = (f16)v;
            f32 e = wt == 1 ? (f32)wb[j, k] : (wt == 2 ? (f32)wh[j, k] : v);
            wf[j, k] = e;
            wtf[k, j] = e;
            }
    tensor<f32, 2> o = new tensor<f32, 2>(m, n);
    if (wt == 1)
        Inference.linear(o, x, tview ? wtb.transpose() : wb, speed);
    else if (wt == 2)
        Inference.linear(o, x, tview ? wth.transpose() : wh, speed);
    else
        Inference.linear(o, x, tview ? wtf.transpose() : wf, speed);
    u32 bad = 0;
    f32* xr = new f32[kk];
    f32* wv = new f32[kk];
    for (u64 i = 0; i < m; i++) : serial
        for (u64 j = 0; j < n; j++) : serial
            {
            f32 mag = 0.0;
            for (u64 k = 0; k < kk; k++) : serial
                {
                xr[k] = x[i, k];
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
    delete xr;
    delete wv;
    return bad;
    }

i32 main(void)
    {
    gSeed = 11;
#if (ARCH_arm64 && !OS_ios && !OS_android) || (ARCH_x86_64 && !OS_windows)
    bool kernel = true;
#else
    bool kernel = false;
#endif
    for (u32 wt = 0; wt < 3; wt++) : serial
        {
        string name = wt == 1 ? "bf16" : (wt == 2 ? "f16" : "f32");
        for (u32 tv = 0; tv < 2; tv++) : serial
            {
            u8* lay = tv == 1 ? "transposed" : "as stored";
            u32 a15 = run(wt, 15, 257, 300, false, tv == 1, true) + run(wt, 15, 96, 1030, false, tv == 1, true);
            u32 s15 = run(wt, 15, 257, 300, true, tv == 1, true) + run(wt, 15, 96, 1030, true, tv == 1, true);
            u32 a16 = run(wt, 16, 257, 300, false, tv == 1, true) + run(wt, 16, 96, 1030, false, tv == 1, true);
            i64 before = ParGemm.gemmRuns();
            u32 s16 = run(wt, 16, 257, 300, true, tv == 1, false) + run(wt, 16, 96, 1030, true, tv == 1, false);
            bool took = (ParGemm.gemmRuns() - before == (i64)2) == kernel;
            Stdio.printf("%s %s: 15 rows accuracy %u differ, speed %u differ from the lanes; 16 rows accuracy %u differ, speed %u outside the bound, matrix path %s\n",
                         name, lay, a15, s15, a16, s16, took ? "as expected" : "NOT as expected");
            }
        }
    return 0;
    }
