// par_skinny_kernel — the skinny product's back-end kernel (#927), behind
// ParGemm.skinnyW and Inference.linear: every m from 1 to 8 (16 outputs a
// pass at m 1-2, 8 at m 3-4, 4 at m 5-8), outputs and k that do not fill a
// pass (k 0, 1, 3, 13, 517), f32, bf16 and f16 weights, both orders, an
// output whose rows are further apart than its width, an output with its
// columns apart (no kernel), and NaN, infinity and -0 among x and the
// weight. Every element must be the scalar loop's, bit for bit: under
// accuracy the sum in k order from +0.0 of x times the widened weight, a
// multiply and an add each rounded; under speed, that sum in 64 lanes then
// the lanes in order.
//xtc-na: xt6502, m68k, arm9, win64 — tensors are not available on the 6502, and on the ST the products outrun the simulator's time limit (#925); not yet run on win64, where ParGemm runs its loops
#import "Stdio.xc"
#import "Par.xc"
#import "ParGemm.xc"    // Par imports it only where it has kernels; wasm32 runs it too (#1363)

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
    u64 kb = kk - kk % 64;
    for (u64 k = 0; k < kb; k++) : serial
        acc[k % 64] = acc[k % 64] + xr[k] * wv[k];
    for (u64 k = kb; k < kk; k++) : serial
        acc[k - kb] = acc[k - kb] + xr[k] * wv[k];
    f32 s = 0.0;
    for (u64 l = 0; l < 64; l++) : serial
        s = s + acc[l];
    return s;
    }

// One product: wt 0 f32, 1 bf16, 2 f16; `oc` the output's column stride
// (1, or 2 for columns apart); `special` puts NaN, infinity and -0 among
// x and the weight. The number of elements that differ.
u32 run(u32 wt, u64 m, u64 n, u64 kk, bool lanes, u64 oc, bool special)
    {
    u64 kx = kk > 0 ? kk : 1;
    tensor<f32, 2> x = new tensor<f32, 2>(m, kx);
    tensor<f32, 2> wf = new tensor<f32, 2>(n, kx);
    tensor<bf16, 2> wb = new tensor<bf16, 2>(n, kx);
    tensor<f16, 2> wh = new tensor<f16, 2>(n, kx);
    // rows 3 elements further apart than the outputs need
    tensor<f32, 2> o = new tensor<f32, 2>(m, n * oc + 3);
    for (u64 i = 0; i < m; i++) : serial
        for (u64 k = 0; k < kk; k++) : serial
            x[i, k] = rnd();
    for (u64 j = 0; j < n; j++) : serial
        for (u64 k = 0; k < kk; k++) : serial
            {
            f32 v = rnd();
            wb[j, k] = (bf16)v;
            wh[j, k] = (f16)v;
            wf[j, k] = wt == 1 ? (f32)wb[j, k] : (wt == 2 ? (f32)wh[j, k] : v);
            }
    if (special && kk >= 3 && n >= 6)
        {
        f32 z = 0.0;
        f32 inf = 1.0 / z;
        f32 nan = z / z;
        x[0, 1] = nan;
        x[m - 1, 2] = -z;
        wf[1, 0] = inf;
        wf[2, 2] = nan;
        wf[5, 1] = -z;
        wb[1, 0] = (bf16)inf;
        wb[2, 2] = (bf16)nan;
        wb[5, 1] = (bf16)(-z);
        wh[1, 0] = (f16)inf;
        wh[2, 2] = (f16)nan;
        wh[5, 1] = (f16)(-z);
        for (u64 j = 0; j < n; j++) : serial
            for (u64 k = 0; k < 3; k++) : serial
                wf[j, k] = wt == 1 ? (f32)wb[j, k] : (wt == 2 ? (f32)wh[j, k] : wf[j, k]);
        }
    pointer wp = wt == 1 ? wb.data() : (wt == 2 ? wh.data() : wf.data());
    ParGemm.skinnyW(wt, x.data(), 0, (i64)x.stride(0), 1, wp, 0, (i64)kx, 1,
                    o.data(), 0, (i64)o.stride(0), (i64)oc, (i64)m, (i64)n, (i64)kk, lanes ? (u32)1 : (u32)0);
    u32 bad = 0;
    f32* xr = new f32[kx];
    f32* wv = new f32[kx];
    for (u64 i = 0; i < m; i++) : serial
        for (u64 j = 0; j < n; j++) : serial
            {
            for (u64 k = 0; k < kk; k++) : serial
                {
                xr[k] = x[i, k];
                wv[k] = wf[j, k];
                }
            if (!same(chain(xr, wv, kk, lanes), o[i, j * oc]))
                bad++;
            }
    delete xr;
    delete wv;
    return bad;
    }

i32 main(void)
    {
    gSeed = 7;
    u64 ks[5] = {0, 1, 3, 13, 517};
    for (u32 wt = 0; wt < 3; wt++) : serial
        for (u32 sp = 0; sp < 2; sp++) : serial
            {
            u32 bad = 0;
            u32 runs = 0;
            for (u64 m = 1; m <= 8; m++) : serial
                for (u32 ki = 0; ki < 5; ki++) : serial
                    {
                    bad = bad + run(wt, m, 37, ks[ki], sp == 1, 1, false);
                    runs++;
                    }
            string name = wt == 1 ? "bf16" : (wt == 2 ? "f16" : "f32");
            Stdio.printf("%s %s: %u products, %u differ\n", name, sp == 1 ? "speed" : "accuracy", runs, bad);
            }
    u32 bad = 0;
    for (u32 wt = 0; wt < 3; wt++) : serial
        for (u64 m = 1; m <= 8; m++) : serial
            {
            bad = bad + run(wt, m, 21, 29, false, 1, true);
            bad = bad + run(wt, m, 21, 29, false, 2, false);
            }
    Stdio.printf("specials and columns apart: %u differ\n", bad);
    return 0;
    }
