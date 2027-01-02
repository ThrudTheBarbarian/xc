// inference_swiglu — Inference.swigluLinear: swiglu(linear(x, gate),
// linear(x, up)) in one pass (#2213). Every output must be, bit for bit,
// what the three separate calls give (two Inference.linear, then
// Inference.swiglu), for f32, bf16 and f16 weights, under accuracy and
// speed: rows 1 to 15 (the plain loops' 8-row passes, the skinny kernel's
// blocks of 64 outputs and the 64 lanes) and 16 and more (the matrix kernel
// under speed, the loops under accuracy), n and k below, at and above the
// blocks' sizes and with tails. Also with the weights as transposed views,
// x a slice of wider rows, and out with a column stride other than 1. Where
// a fused path exists the run counter shows it ran: the skinny one
// (ParGemm.swigluW) below 16 rows, under accuracy at any size with the
// weights as stored and out's columns contiguous; the matrix one
// (ParGemm.swigluGemm) on arm64 at 16 rows and more under speed with the
// weights as stored (or x or out a view). Everything else runs the three
// calls.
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

// x [m, kk] of random f32; with `sx` a slice of rows kk + 3 wide.
tensor<f32, 2> mkx(u64 m, u64 kk, bool sx)
    {
    tensor<f32, 2> xb = new tensor<f32, 2>(m, kk + (sx ? 3 : 0));
    for (u64 i = 0; i < m; i++) : serial
        for (u64 j = 0; j < kk; j++) : serial
            xb[i, j] = rnd();
    return sx ? xb[.., ..kk] : xb;
    }

// The three calls: g = linear(x, gate), u = linear(x, up), swiglu(g, u).
void three(tensor<f32, 2> ref, tensor<f32, 2> x, tensor<f32, 2> gate, tensor<f32, 2> up, bool speed)
    {
    tensor<f32, 2> g = new tensor<f32, 2>(x.shape(0), gate.shape(0));
    tensor<f32, 2> u = new tensor<f32, 2>(x.shape(0), gate.shape(0));
    Inference.linear(g, x, gate, speed);
    Inference.linear(u, x, up, speed);
    Inference.swiglu(ref, g, u);
    }

void threeB(tensor<f32, 2> ref, tensor<f32, 2> x, tensor<bf16, 2> gate, tensor<bf16, 2> up, bool speed)
    {
    tensor<f32, 2> g = new tensor<f32, 2>(x.shape(0), gate.shape(0));
    tensor<f32, 2> u = new tensor<f32, 2>(x.shape(0), gate.shape(0));
    Inference.linear(g, x, gate, speed);
    Inference.linear(u, x, up, speed);
    Inference.swiglu(ref, g, u);
    }

void threeH(tensor<f32, 2> ref, tensor<f32, 2> x, tensor<f16, 2> gate, tensor<f16, 2> up, bool speed)
    {
    tensor<f32, 2> g = new tensor<f32, 2>(x.shape(0), gate.shape(0));
    tensor<f32, 2> u = new tensor<f32, 2>(x.shape(0), gate.shape(0));
    Inference.linear(g, x, gate, speed);
    Inference.linear(u, x, up, speed);
    Inference.swiglu(ref, g, u);
    }

u64 cmp(tensor<f32, 2> ref, tensor<f32, 2> got, tensor<f32, 2> out, tensor<f32, 2> got2, bool speed)
    {
    u64 bad = differ(ref, got) + differ(ref, out);
    if (!speed)
        bad = bad + differ(ref, got2);
    return bad;
    }

// mode 0: weights as stored, x and out contiguous; 1: transposed views of
// [kk, n] weights (a slice of rows n + 3 wide); 2: x a slice of wider rows;
// 3: out the transpose of an [n, m] tensor (columns not adjacent).
u64 checkF(u64 m, u64 n, u64 kk, bool speed, u32 mode)
    {
    tensor<f32, 2> x = mkx(m, kk, mode == 2);
    tensor<f32, 2> wg;
    tensor<f32, 2> wu;
    if (mode == 1)
        {
        tensor<f32, 2> bg = new tensor<f32, 2>(kk, n + 3);
        tensor<f32, 2> bu = new tensor<f32, 2>(kk, n + 3);
        for (u64 k = 0; k < kk; k++) : serial
            for (u64 j = 0; j < n + 3; j++) : serial
                {
                bg[k, j] = rnd();
                bu[k, j] = rnd();
                }
        wg = bg[.., ..n].transpose();
        wu = bu[.., ..n].transpose();
        }
    else
        {
        wg = new tensor<f32, 2>(n, kk);
        wu = new tensor<f32, 2>(n, kk);
        for (u64 j = 0; j < n; j++) : serial
            for (u64 k = 0; k < kk; k++) : serial
                {
                wg[j, k] = rnd();
                wu[j, k] = rnd();
                }
        }
    tensor<f32, 2> out = new tensor<f32, 2>(m, n);
    tensor<f32, 2> base = new tensor<f32, 2>(m, n);
    tensor<f32, 2> got = Inference.swigluLinear(x, wg, wu, speed);
    tensor<f32, 2> got2 = Inference.swigluLinear(x, wg, wu);
    if (mode == 3)
        {
        tensor<f32, 2> ot = new tensor<f32, 2>(n, m);
        out = ot.transpose();
        }
    Inference.swigluLinear(out, x, wg, wu, speed);
    three(base, x, wg, wu, speed);
    return cmp(base, got, out, got2, speed);
    }

u64 checkB(u64 m, u64 n, u64 kk, bool speed, u32 mode)
    {
    tensor<f32, 2> x = mkx(m, kk, mode == 2);
    tensor<bf16, 2> wg;
    tensor<bf16, 2> wu;
    if (mode == 1)
        {
        tensor<bf16, 2> bg = new tensor<bf16, 2>(kk, n + 3);
        tensor<bf16, 2> bu = new tensor<bf16, 2>(kk, n + 3);
        for (u64 k = 0; k < kk; k++) : serial
            for (u64 j = 0; j < n + 3; j++) : serial
                {
                bg[k, j] = (bf16)rnd();
                bu[k, j] = (bf16)rnd();
                }
        wg = bg[.., ..n].transpose();
        wu = bu[.., ..n].transpose();
        }
    else
        {
        wg = new tensor<bf16, 2>(n, kk);
        wu = new tensor<bf16, 2>(n, kk);
        for (u64 j = 0; j < n; j++) : serial
            for (u64 k = 0; k < kk; k++) : serial
                {
                wg[j, k] = (bf16)rnd();
                wu[j, k] = (bf16)rnd();
                }
        }
    tensor<f32, 2> out = new tensor<f32, 2>(m, n);
    tensor<f32, 2> base = new tensor<f32, 2>(m, n);
    tensor<f32, 2> got = Inference.swigluLinear(x, wg, wu, speed);
    tensor<f32, 2> got2 = Inference.swigluLinear(x, wg, wu);
    if (mode == 3)
        {
        tensor<f32, 2> ot = new tensor<f32, 2>(n, m);
        out = ot.transpose();
        }
    Inference.swigluLinear(out, x, wg, wu, speed);
    threeB(base, x, wg, wu, speed);
    return cmp(base, got, out, got2, speed);
    }

u64 checkH(u64 m, u64 n, u64 kk, bool speed, u32 mode)
    {
    tensor<f32, 2> x = mkx(m, kk, mode == 2);
    tensor<f16, 2> wg;
    tensor<f16, 2> wu;
    if (mode == 1)
        {
        tensor<f16, 2> bg = new tensor<f16, 2>(kk, n + 3);
        tensor<f16, 2> bu = new tensor<f16, 2>(kk, n + 3);
        for (u64 k = 0; k < kk; k++) : serial
            for (u64 j = 0; j < n + 3; j++) : serial
                {
                bg[k, j] = (f16)rnd();
                bu[k, j] = (f16)rnd();
                }
        wg = bg[.., ..n].transpose();
        wu = bu[.., ..n].transpose();
        }
    else
        {
        wg = new tensor<f16, 2>(n, kk);
        wu = new tensor<f16, 2>(n, kk);
        for (u64 j = 0; j < n; j++) : serial
            for (u64 k = 0; k < kk; k++) : serial
                {
                wg[j, k] = (f16)rnd();
                wu[j, k] = (f16)rnd();
                }
        }
    tensor<f32, 2> out = new tensor<f32, 2>(m, n);
    tensor<f32, 2> base = new tensor<f32, 2>(m, n);
    tensor<f32, 2> got = Inference.swigluLinear(x, wg, wu, speed);
    tensor<f32, 2> got2 = Inference.swigluLinear(x, wg, wu);
    if (mode == 3)
        {
        tensor<f32, 2> ot = new tensor<f32, 2>(n, m);
        out = ot.transpose();
        }
    Inference.swigluLinear(out, x, wg, wu, speed);
    threeH(base, x, wg, wu, speed);
    return cmp(base, got, out, got2, speed);
    }

u64 check(u32 wt, u64 m, u64 n, u64 kk, bool speed, u32 mode)
    {
    if (wt == 1)
        return checkB(m, n, kk, speed, mode);
    if (wt == 2)
        return checkH(m, n, kk, speed, mode);
    return checkF(m, n, kk, speed, mode);
    }

// A set of shapes through check(), summing the elements that differ.
u64 setA(u32 wt, bool speed, u32 mode, u64* ms, u32 nms, u64* ns, u32 nns, u64* ks, u32 nks)
    {
    u64 bad = 0;
    for (u32 a = 0; a < nms; a++) : serial
        for (u32 b = 0; b < nns; b++) : serial
            for (u32 c = 0; c < nks; c++) : serial
                bad = bad + check(wt, ms[a], ns[b], ks[c], speed, mode);
    return bad;
    }

i32 main(void)
    {
    gSeed = 23;
#if ARCH_arm64 && !OS_ios && !OS_android
    bool kernel = true;
#else
    bool kernel = false;
#endif
    // below 16 rows: 1 to 15 (the 8-row passes and the 64 lanes)
    u64 ms[7] = { 1, 2, 3, 4, 8, 9, 15 };
    // 16 rows and more: the matrix kernel under speed
    u64 mb[4] = { 16, 17, 33, 64 };
    // 1 is left out of the transposed groups: a [k, 1] weight transposed
    // is its own row-contiguous layout in memory
    u64 ns1[4] = { 7, 64, 65, 130 };
    u64 ns[5] = { 1, 7, 64, 65, 130 };
    u64 ks[5] = { 1, 5, 64, 141, 260 };
    u64 ksb[4] = { 5, 64, 141, 260 };
    // Each check makes three swigluLinear calls: got and out with `speed`,
    // and got2 (the overload without speed) always under accuracy. Per
    // group, the calls that should take a fused path:
    //   W (skinny): below 16 rows all three; at 16 rows and more the
    //     accuracy ones (three under accuracy, one under speed), where the
    //     weights are as stored (or x a view) and out's columns contiguous
    //     (out's columns are contiguous when m is 1, even transposed)
    //   G (matrix): arm64 only, under speed at 16 rows and more (two: got
    //     and out), weights as stored or x a view, out any view
    for (u32 wt = 0; wt < 3; wt++) : serial
        {
        string name = wt == 1 ? "bf16" : (wt == 2 ? "f16" : "f32");
        for (u32 sp = 0; sp < 2; sp++) : serial
            {
            bool speed = sp == 1;
            string spn = speed ? "speed" : "accuracy";
            // below 16 rows, weights as stored: the fused skinny path
            i64 w0 = ParGemm.swigluWRuns();
            i64 g0 = ParGemm.swigluGemmRuns();
            u64 bad = setA(wt, speed, 0, ms, 7, ns, 5, ks, 5);
            bool ok = ParGemm.swigluWRuns() - w0 == (i64)525 && ParGemm.swigluGemmRuns() - g0 == 0;
            Stdio.printf("%s %s, below 16 rows: %u differ, fused %s\n", name, spn, (u32)bad, ok ? "as expected" : "NOT as expected");
            // 16 rows and more, weights as stored
            w0 = ParGemm.swigluWRuns();
            g0 = ParGemm.swigluGemmRuns();
            bad = setA(wt, speed, 0, mb, 4, ns, 5, ks, 5);
            ok = ParGemm.swigluWRuns() - w0 == (speed ? (i64)100 : (i64)300)
                 && ParGemm.swigluGemmRuns() - g0 == ((speed && kernel) ? (i64)200 : (i64)0);
            Stdio.printf("%s %s, 16 rows and more: %u differ, matrix path %s\n", name, spn, (u32)bad, ok ? "as expected" : "NOT as expected");
            // transposed views of the weights: the three calls
            w0 = ParGemm.swigluWRuns();
            g0 = ParGemm.swigluGemmRuns();
            bad = setA(wt, speed, 1, mb, 4, ns1, 4, ksb, 4);
            ok = ParGemm.swigluWRuns() - w0 == 0 && ParGemm.swigluGemmRuns() - g0 == 0;
            Stdio.printf("%s %s, transposed weights: %u differ, fused %s\n", name, spn, (u32)bad, ok ? "as expected" : "NOT as expected");
            // x a slice of wider rows: the fused paths as for as stored
            w0 = ParGemm.swigluWRuns();
            g0 = ParGemm.swigluGemmRuns();
            bad = setA(wt, speed, 2, ms, 7, ns, 5, ks, 5) + setA(wt, speed, 2, mb, 4, ns, 5, ks, 5);
            ok = ParGemm.swigluWRuns() - w0 == (speed ? (i64)625 : (i64)825)
                 && ParGemm.swigluGemmRuns() - g0 == ((speed && kernel) ? (i64)200 : (i64)0);
            Stdio.printf("%s %s, strided x: %u differ, fused %s\n", name, spn, (u32)bad, ok ? "as expected" : "NOT as expected");
            // out's columns not adjacent: got and got2 write a fresh out,
            // so they fuse as usual; out itself is out's columns contiguous
            // only at m 1 (a one-element row's transpose is contiguous, and
            // below 16 rows there is no matrix path), and the matrix path
            // does not mind out's stride
            w0 = ParGemm.swigluWRuns();
            g0 = ParGemm.swigluGemmRuns();
            bad = setA(wt, speed, 3, ms, 7, ns, 5, ks, 5) + setA(wt, speed, 3, mb, 4, ns, 5, ks, 5);
            ok = ParGemm.swigluWRuns() - w0 == (speed ? (i64)475 : (i64)575)
                 && ParGemm.swigluGemmRuns() - g0 == ((speed && kernel) ? (i64)200 : (i64)0);
            Stdio.printf("%s %s, strided out: %u differ, fused %s\n", name, spn, (u32)bad, ok ? "as expected" : "NOT as expected");
            }
        }
    // the sizes of a model's MLP layer: gate and up [1024, 2048] bf16
    u64 ml[3] = { 1, 16, 64 };
    for (u32 sp = 0; sp < 2; sp++) : serial
        {
        bool speed = sp == 1;
        u64 bad = 0;
        for (u32 a = 0; a < 3; a++) : serial
            bad = bad + check(1, ml[a], 1024, 2048, speed, 0);
        Stdio.printf("layer sizes %s: %u differ\n", speed ? "speed" : "accuracy", (u32)bad);
        }
    return 0;
    }
