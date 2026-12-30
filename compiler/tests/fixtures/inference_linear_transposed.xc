// inference_linear_transposed — Inference.linear with a weight given as the
// transpose of a [k, n] tensor whose rows are contiguous (W.transpose()),
// which is read where it lies, along W's rows. Every output must be the bits
// of the same product with the weight copied first (W.transpose().copy(), a
// [n, k] weight with contiguous rows), in both orders (accuracy, and speed's
// 64 lanes), for f32, bf16 and f16 weights: rows 1 to 64, k and n below, at
// and above 64, W a slice of a wider tensor (row stride above n), and an
// output whose elements in a row are not adjacent.
//xtc-na: xt6502, m68k, arm9 — tensors are not available on the 6502, and on the ST and the ARM9 the products outrun the simulator's time limit
#import "Stdio.xc"
#import "Inference.xc"

u32 gSeed;

f32 rnd(void)
    {
    gSeed = gSeed * 1664525 + 1013904223;
    return (f32)(gSeed >> 8) / 16777216.0 - 0.5;
    }

// Elements of a and b whose bits differ.
u64 differ(tensor<f32, 2> a, tensor<f32, 2> b)
    {
    u64 bad = 0;
    for (u64 i = 0; i < a.shape(0); i++) : serial
        for (u64 j = 0; j < a.shape(1); j++) : serial
            {
            f32 u = a[i, j];
            f32 v = b[i, j];
            if (*(u32*)&u != *(u32*)&v)
                bad++;
            }
    return bad;
    }

// One product of x [m, k] and W [k, n] (a slice of [k, n + pad]); with `tout`
// the output is a transposed view. wt 0 f32, 1 bf16, 2 f16.
u64 check(u32 wt, u64 m, u64 k, u64 n, u64 pad, bool speed, bool tout)
    {
    tensor<f32, 2> x = new tensor<f32, 2>(m, k);
    for (u64 i = 0; i < m; i++) : serial
        for (u64 j = 0; j < k; j++) : serial
            x[i, j] = rnd();
    tensor<f32, 2> ref = new tensor<f32, 2>(m, n);
    tensor<f32, 2> ot = new tensor<f32, 2>(n, m);
    tensor<f32, 2> out = tout ? ot.transpose() : new tensor<f32, 2>(m, n);
    if (wt == 1)
        {
        tensor<bf16, 2> big = new tensor<bf16, 2>(k, n + pad);
        for (u64 j = 0; j < k; j++) : serial
            for (u64 o = 0; o < n + pad; o++) : serial
                big[j, o] = (bf16)rnd();
        tensor<bf16, 2> w = big[.., ..n];
        Inference.linear(out, x, w.transpose(), speed);
        Inference.linear(ref, x, w.transpose().copy(), speed);
        }
    else if (wt == 2)
        {
        tensor<f16, 2> big = new tensor<f16, 2>(k, n + pad);
        for (u64 j = 0; j < k; j++) : serial
            for (u64 o = 0; o < n + pad; o++) : serial
                big[j, o] = (f16)rnd();
        tensor<f16, 2> w = big[.., ..n];
        Inference.linear(out, x, w.transpose(), speed);
        Inference.linear(ref, x, w.transpose().copy(), speed);
        }
    else
        {
        tensor<f32, 2> big = new tensor<f32, 2>(k, n + pad);
        for (u64 j = 0; j < k; j++) : serial
            for (u64 o = 0; o < n + pad; o++) : serial
                big[j, o] = rnd();
        tensor<f32, 2> w = big[.., ..n];
        Inference.linear(out, x, w.transpose(), speed);
        Inference.linear(ref, x, w.transpose().copy(), speed);
        }
    return differ(out, ref);
    }

i32 main(void)
    {
    gSeed = 7;
    u64 ms[5] = { 1, 4, 10, 35, 64 };
    u64 ks[5] = { 1, 63, 64, 65, 130 };
    for (u32 wt = 0; wt < 3; wt++) : serial
        {
        string name = wt == 1 ? "bf16" : (wt == 2 ? "f16" : "f32");
        for (u32 sp = 0; sp < 2; sp++) : serial
            {
            u64 shapes = 0;
            u64 bad = 0;
            for (u32 a = 0; a < 5; a++) : serial
                for (u32 b = 0; b < 5; b++) : serial
                    for (u32 c = 0; c < 5; c++) : serial
                        {
                        bad = bad + check(wt, ms[a], ks[b], ks[c], (u64)((a + c) % 3), sp == 1, ((a + b + c) % 4) == 0);
                        shapes++;
                        }
            bad = bad + check(wt, 35, 1024, 2048, 0, sp == 1, false);
            bad = bad + check(wt, 64, 2048, 1024, 8, sp == 1, true);
            shapes = shapes + 2;
            Stdio.printf("%s %s: %u shapes, %u differ\n", name, sp == 1 ? "speed" : "accuracy", (u32)shapes, (u32)bad);
            }
        }
    return 0;
    }
