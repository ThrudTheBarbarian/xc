// par_skinny_weights — ParGemm.skinnyW (#914), the skinny product behind
// Inference.linear: an f32 x [m, k] times the transpose of a weight [n, k] in
// f32, bf16 or f16, the output f32. Under accuracy every element must be the
// sum in k order from +0.0 of x times the widened weight, a multiply and an
// add each rounded; under speed, that sum in 64 lanes then the lanes in
// order. Both checked bit for bit, m up to 12 (eight rows a pass), k below
// and above 64 and not a multiple of it.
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

// The sum each order makes for row i of x and row j of the weight (`wv` its
// elements already widened).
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

// wt 0 f32, 1 bf16, 2 f16.
void run(u32 wt, u64 m, u64 n, u64 kk, bool lanes)
    {
    tensor<f32, 2> x = new tensor<f32, 2>(m, kk);
    tensor<f32, 2> wf = new tensor<f32, 2>(n, kk);
    tensor<bf16, 2> wb = new tensor<bf16, 2>(n, kk);
    tensor<f16, 2> wh = new tensor<f16, 2>(n, kk);
    tensor<f32, 2> o = new tensor<f32, 2>(m, n);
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
    pointer wp = wt == 1 ? wb.data() : (wt == 2 ? wh.data() : wf.data());
    ParGemm.skinnyW(wt, x.data(), 0, (i64)x.stride(0), 1, wp, 0, (i64)kk, 1,
                    o.data(), 0, (i64)o.stride(0), 1, (i64)m, (i64)n, (i64)kk, lanes ? (u32)1 : (u32)0);
    u32 bad = 0;
    f32* xr = new f32[kk];
    f32* wv = new f32[kk];
    for (u64 i = 0; i < m; i++) : serial
        for (u64 j = 0; j < n; j++) : serial
            {
            for (u64 k = 0; k < kk; k++) : serial
                {
                xr[k] = x[i, k];
                wv[k] = wf[j, k];
                }
            if (!same(chain(xr, wv, kk, lanes), o[i, j]))
                bad++;
            }
    delete xr;
    delete wv;
    string name = wt == 1 ? "bf16" : (wt == 2 ? "f16" : "f32");
    Stdio.printf("%s %s %ux%ux%u: %u differ\n", name, lanes ? "speed" : "accuracy", (u32)m, (u32)n, (u32)kk, bad);
    }

i32 main(void)
    {
    gSeed = 5;
    for (u32 wt = 0; wt < 3; wt++) : serial
        {
        run(wt, 1, 300, 517, false);
        run(wt, 1, 300, 517, true);
        run(wt, 5, 129, 1031, false);
        run(wt, 5, 129, 1031, true);
        run(wt, 12, 70, 40, false);
        run(wt, 12, 70, 40, true);
        }
    run(1, 1, 4100, 2048, false);
    run(1, 1, 4100, 2048, true);
    return 0;
    }
