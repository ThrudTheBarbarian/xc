// inference_delta.xc — the Inference operations of a gated DeltaNet decoder
// (Qwen3.5, Qwen3-Next): linear with f32, f16 and bf16 weights, l2Norm,
// rmsNormGated, sigmoid, causalConv and deltaRule. Each is checked bit for
// bit against a plain scalar loop doing the same operations in the same
// order: linear (its k-ordered chain, and its 64 lanes with speed) over row
// lengths below, at and past 64, a strided and a transposed weight, a
// strided x, out over x; causalConv over a run of positions against the
// same positions one at a time, carrying its state;
// deltaRule with key-head ratios 1 and 3, a strided state, several steps.
// The large cases are big enough for the operations to run on threads.
//xtc-na: xt6502, m68k — a tensor value is wider than the 16 bytes xt6502 returns by value; on the ST the linear cases (4100 x 96 weights in four element types at once, about 6 MB) need more than its 4 MB (#925)
#import "Stdio.xc"
#import "Inference.xc"

u32 gSeed;

f32 rnd(void)
    {
    gSeed = gSeed * 1664525 + 1013904223;
    return (f32)(gSeed >> 8) / 16777216.0 - 0.5;
    }

bool same(f32 x, f32 y)
    {
    return *(u32*)&x == *(u32*)&y;
    }

void fill2(tensor<f32, 2> t, f32 k)
    {
    for (u64 i = 0; i < t.shape(0); i++) : serial
        for (u64 j = 0; j < t.shape(1); j++) : serial
            t[i, j] = rnd() * k;
    }

u32 differ2(tensor<f32, 2> a, tensor<f32, 2> b)
    {
    u32 bad = 0;
    if (a.shape(0) != b.shape(0) || a.shape(1) != b.shape(1))
        return 1000000;
    for (u64 i = 0; i < a.shape(0); i++) : serial
        for (u64 j = 0; j < a.shape(1); j++) : serial
            if (!same(a[i, j], b[i, j]))
                bad++;
    return bad;
    }

u32 differ3(tensor<f32, 3> a, tensor<f32, 3> b)
    {
    u32 bad = 0;
    for (u64 h = 0; h < a.shape(0); h++) : serial
        for (u64 i = 0; i < a.shape(1); i++) : serial
            for (u64 j = 0; j < a.shape(2); j++) : serial
                if (!same(a[h, i, j], b[h, i, j]))
                    bad++;
    return bad;
    }

// ── linear ───────────────────────────────────────────────────────────────

// w given as f32 (the widened weight): the k-ordered chain from +0.0
// (linear's default, accuracy).
tensor<f32, 2> refChain(tensor<f32, 2> x, tensor<f32, 2> w)
    {
    tensor<f32, 2> o = new tensor<f32, 2>(x.shape(0), w.shape(0));
    for (u64 r = 0; r < x.shape(0); r++) : serial
        for (u64 n = 0; n < w.shape(0); n++) : serial
            {
            f32 s = 0.0;
            for (u64 j = 0; j < x.shape(1); j++) : serial
                s = s + x[r, j] * w[n, j];
            o[r, n] = s;
            }
    return o;
    }

// w given as f32: 64 lanes, then the lanes in order (linear with speed).
tensor<f32, 2> refLinear(tensor<f32, 2> x, tensor<f32, 2> w)
    {
    u64 k = x.shape(1);
    tensor<f32, 2> o = new tensor<f32, 2>(x.shape(0), w.shape(0));
    f32 acc[64];
    for (u64 r = 0; r < x.shape(0); r++) : serial
        for (u64 n = 0; n < w.shape(0); n++) : serial
            {
            for (u64 l = 0; l < 64; l++) : serial
                acc[l] = 0.0;
            for (u64 j = 0; j < k; j++) : serial
                acc[j % 64] = acc[j % 64] + x[r, j] * w[n, j];
            f32 s = 0.0;
            for (u64 l = 0; l < 64; l++) : serial
                s = s + acc[l];
            o[r, n] = s;
            }
    return o;
    }

void linear(u64 rows, u64 n, u64 k)
    {
    tensor<f32, 2> x = new tensor<f32, 2>(rows, k);
    fill2(x, 2.0);
    tensor<f32, 2> w = new tensor<f32, 2>(n, k);
    tensor<f16, 2> wh = new tensor<f16, 2>(n, k);
    tensor<bf16, 2> wb = new tensor<bf16, 2>(n, k);
    tensor<f32, 2> wf = new tensor<f32, 2>(n, k);
    for (u64 i = 0; i < n; i++) : serial
        for (u64 j = 0; j < k; j++) : serial
            {
            w[i, j] = rnd();
            wh[i, j] = (f16)rnd();
            wb[i, j] = (bf16)rnd();
            }
    u32 bad = differ2(Inference.linear(x, w), refChain(x, w));
    bad = bad + differ2(Inference.linear(x, w, true), refLinear(x, w));
    wf[.., ..] = wh;
    bad = bad + differ2(Inference.linear(x, wh), refChain(x, wf));
    bad = bad + differ2(Inference.linear(x, wh, true), refLinear(x, wf));
    wf[.., ..] = wb;
    bad = bad + differ2(Inference.linear(x, wb, true), refLinear(x, wf));
    tensor<f32, 2> want = refChain(x, wf);
    bad = bad + differ2(Inference.linear(x, wb), want);
    // A strided x (a transposed copy), a weight with a wider row stride, a
    // transposed weight (columns apart), and out written over x.
    tensor<f32, 2> xt = new tensor<f32, 2>(k, rows);
    xt.transpose()[.., ..] = x;
    bad = bad + differ2(Inference.linear(xt.transpose(), wb), want);
    tensor<bf16, 2> wide = new tensor<bf16, 2>(n, k + 5);
    wide[.., 0..k] = wb;
    bad = bad + differ2(Inference.linear(x, wide[.., 0..k]), want);
    tensor<bf16, 2> wtt = new tensor<bf16, 2>(k, n);
    wtt.transpose()[.., ..] = wb;
    bad = bad + differ2(Inference.linear(x, wtt.transpose()), want);
    if (n <= k)
        {
        tensor<f32, 2> y = x.copy();
        Inference.linear(y[.., 0..n], y, wb);
        bad = bad + differ2(y[.., 0..n], want);
        }
    Stdio.printf("linear %ux%u by %u: %u differ\n", (u32)rows, (u32)k, (u32)n, bad);
    }

// ── l2Norm, rmsNormGated, sigmoid ────────────────────────────────────────

tensor<f32, 2> refL2(tensor<f32, 2> x, f32 eps)
    {
    tensor<f32, 2> o = new tensor<f32, 2>(x.shape(0), x.shape(1));
    for (u64 i = 0; i < x.shape(0); i++) : serial
        {
        f32 ss = 0.0;
        for (u64 k = 0; k < x.shape(1); k++) : serial
            ss = ss + x[i, k] * x[i, k];
        f32 r = 1.0 / Math.sqrt(ss + eps);
        for (u64 k = 0; k < x.shape(1); k++) : serial
            o[i, k] = x[i, k] * r;
        }
    return o;
    }

tensor<f32, 2> refGated(tensor<f32, 2> x, tensor<f32, 1> w, tensor<f32, 2> g, f32 eps)
    {
    u64 n = x.shape(1);
    tensor<f32, 2> o = new tensor<f32, 2>(x.shape(0), n);
    for (u64 i = 0; i < x.shape(0); i++) : serial
        {
        f32 ss = 0.0;
        for (u64 k = 0; k < n; k++) : serial
            ss = ss + x[i, k] * x[i, k];
        f32 r = 1.0 / Math.sqrt(ss / (f32)n + eps);
        for (u64 k = 0; k < n; k++) : serial
            {
            f32 z = g[i, k];
            o[i, k] = x[i, k] * r * w[k] * (z / (1.0 + Math.exp(-z)));
            }
        }
    return o;
    }

void norms(u64 rows, u64 n)
    {
    tensor<f32, 2> x = new tensor<f32, 2>(rows, n);
    tensor<f32, 2> g = new tensor<f32, 2>(rows, n);
    fill2(x, 3.0);
    fill2(g, 8.0);
    u32 bad = differ2(Inference.l2Norm(x, 0.000001), refL2(x, 0.000001));
    tensor<f32, 2> y = x.copy();
    Inference.l2Norm(y, y, 0.5);
    bad = bad + differ2(y, refL2(x, 0.5));
    tensor<f32, 2> xt = new tensor<f32, 2>(n, rows);
    xt.transpose()[.., ..] = x;
    bad = bad + differ2(Inference.l2Norm(xt.transpose(), 0.000001), refL2(x, 0.000001));
    Stdio.printf("l2Norm %ux%u: %u differ\n", (u32)rows, (u32)n, bad);

    tensor<f32, 1> w = new tensor<f32, 1>(n);
    tensor<bf16, 1> wb = new tensor<bf16, 1>(n);
    for (u64 k = 0; k < n; k++) : serial
        {
        wb[k] = (bf16)(1.0 + rnd());
        w[k] = (f32)wb[k];
        }
    bad = differ2(Inference.rmsNormGated(x, w, g, 0.000001), refGated(x, w, g, 0.000001));
    bad = bad + differ2(Inference.rmsNormGated(x, wb, g, 0.000001), refGated(x, w, g, 0.000001));
    tensor<f32, 2> y2 = x.copy();
    Inference.rmsNormGated(y2, y2, wb, g, 0.25);
    bad = bad + differ2(y2, refGated(x, w, g, 0.25));
    Stdio.printf("rmsNormGated %ux%u: %u differ\n", (u32)rows, (u32)n, bad);

    tensor<f32, 2> s = new tensor<f32, 2>(rows, n);
    for (u64 i = 0; i < rows; i++) : serial
        for (u64 k = 0; k < n; k++) : serial
            {
            f32 z = g[i, k];
            s[i, k] = 1.0 / (1.0 + Math.exp(-z));
            }
    bad = differ2(Inference.sigmoid(g), s);
    tensor<f32, 2> y3 = g.copy();
    Inference.sigmoid(y3, y3);
    bad = bad + differ2(y3, s);
    Stdio.printf("sigmoid %ux%u: %u differ\n", (u32)rows, (u32)n, bad);
    }

// ── causalConv ───────────────────────────────────────────────────────────

// Positions in order; st [ch, width - 1] is updated as the operation does.
tensor<f32, 2> refConv(tensor<f32, 2> x, tensor<f32, 2> w, tensor<f32, 2> st)
    {
    u64 ch = x.shape(1);
    u64 last = w.shape(1) - 1;
    tensor<f32, 2> o = new tensor<f32, 2>(x.shape(0), ch);
    for (u64 s = 0; s < x.shape(0); s++) : serial
        for (u64 c = 0; c < ch; c++) : serial
            {
            f32 a = 0.0;
            for (u64 j = 0; j < last; j++) : serial
                a = a + st[c, j] * w[c, j];
            a = a + x[s, c] * w[c, last];
            for (u64 j = 0; j + 1 < last; j++) : serial
                st[c, j] = st[c, j + 1];
            if (last > 0)
                st[c, last - 1] = x[s, c];
            o[s, c] = a;
            }
    return o;
    }

void conv(u64 seq, u64 ch, u64 width)
    {
    tensor<f32, 2> x = new tensor<f32, 2>(seq, ch);
    fill2(x, 2.0);
    tensor<bf16, 2> wb = new tensor<bf16, 2>(ch, width);
    tensor<f32, 2> w = new tensor<f32, 2>(ch, width);
    for (u64 c = 0; c < ch; c++) : serial
        for (u64 j = 0; j < width; j++) : serial
            {
            wb[c, j] = (bf16)rnd();
            w[c, j] = (f32)wb[c, j];
            }
    tensor<f32, 2> rs = new tensor<f32, 2>(ch, width - 1);
    tensor<f32, 2> want = refConv(x, w, rs);
    // The whole run at once, then one position at a time, then in place;
    // each from a zero state, each ending in the reference's state.
    tensor<f32, 2> st = new tensor<f32, 2>(ch, width - 1);
    u32 bad = differ2(Inference.causalConv(x, wb, st), want);
    bad = bad + differ2(st, rs);
    st[.., ..] = 0.0;
    tensor<f32, 2> o = new tensor<f32, 2>(seq, ch);
    for (u64 s = 0; s < seq; s++) : serial
        Inference.causalConv(o[s..s + 1, ..], x[s..s + 1, ..], w, st);
    bad = bad + differ2(o, want) + differ2(st, rs);
    st[.., ..] = 0.0;
    tensor<f32, 2> y = x.copy();
    Inference.causalConv(y, y, w, st);
    bad = bad + differ2(y, want) + differ2(st, rs);
    Stdio.printf("causalConv %u positions, %u channels, width %u: %u differ\n", (u32)seq, (u32)ch, (u32)width, bad);
    }

// ── deltaRule ────────────────────────────────────────────────────────────

void refDelta(tensor<f32, 2> o, tensor<f32, 2> q, tensor<f32, 2> k, tensor<f32, 2> v, tensor<f32, 1> g, tensor<f32, 1> beta, tensor<f32, 3> S)
    {
    u64 dk = k.shape(1);
    u64 dv = v.shape(1);
    u64 group = v.shape(0) / k.shape(0);
    f32 kv[256];
    f32 d[256];
    for (u64 h = 0; h < v.shape(0); h++) : serial
        {
        u64 kq = h / group;
        f32 e = Math.exp(g[h]);
        for (u64 i = 0; i < dk; i++) : serial
            for (u64 j = 0; j < dv; j++) : serial
                S[h, i, j] = S[h, i, j] * e;
        for (u64 j = 0; j < dv; j++) : serial
            {
            f32 a = 0.0;
            for (u64 i = 0; i < dk; i++) : serial
                a = a + S[h, i, j] * k[kq, i];
            kv[j] = a;
            }
        for (u64 j = 0; j < dv; j++) : serial
            d[j] = (v[h, j] - kv[j]) * beta[h];
        for (u64 i = 0; i < dk; i++) : serial
            for (u64 j = 0; j < dv; j++) : serial
                S[h, i, j] = S[h, i, j] + k[kq, i] * d[j];
        for (u64 j = 0; j < dv; j++) : serial
            {
            f32 a = 0.0;
            for (u64 i = 0; i < dk; i++) : serial
                a = a + S[h, i, j] * q[kq, i];
            o[h, j] = a;
            }
        }
    }

void delta(u64 kh, u64 vh, u64 dk, u64 dv, u32 steps)
    {
    tensor<f32, 3> s1 = new tensor<f32, 3>(vh, dk, dv);
    tensor<f32, 3> s2 = new tensor<f32, 3>(vh, dk, dv);
    // A strided state: [vh, dv, dk] seen through a permutation.
    tensor<f32, 3> s3 = new tensor<f32, 3>(vh, dv, dk);
    tensor<f32, 3> sp = s3.permute(0, 2, 1);
    u32 bad = 0;
    for (u32 t = 0; t < steps; t++) : serial
        {
        tensor<f32, 2> q = new tensor<f32, 2>(kh, dk);
        tensor<f32, 2> k = new tensor<f32, 2>(kh, dk);
        tensor<f32, 2> v = new tensor<f32, 2>(vh, dv);
        fill2(q, 0.5);
        fill2(k, 0.5);
        fill2(v, 2.0);
        tensor<f32, 1> g = new tensor<f32, 1>(vh);
        tensor<f32, 1> beta = new tensor<f32, 1>(vh);
        for (u64 h = 0; h < vh; h++) : serial
            {
            g[h] = rnd() - 0.6;
            beta[h] = rnd() + 0.5;
            }
        tensor<f32, 2> want = new tensor<f32, 2>(vh, dv);
        refDelta(want, q, k, v, g, beta, s1);
        bad = bad + differ2(Inference.deltaRule(q, k, v, g, beta, s2), want);
        tensor<f32, 2> o = new tensor<f32, 2>(dv, vh);
        Inference.deltaRule(o.transpose(), q, k, v, g, beta, sp);
        bad = bad + differ2(o.transpose(), want);
        }
    bad = bad + differ3(s2, s1) + differ3(sp, s1);
    Stdio.printf("deltaRule %u key heads, %u value heads, %ux%u, %u steps: %u differ\n", (u32)kh, (u32)vh, (u32)dk, (u32)dv, steps, bad);
    }

i32 main(void)
    {
    gSeed = 12345;
    linear(1, 7, 5);
    linear(1, 33, 64);
    linear(3, 17, 130);
    linear(1, 300, 200);
    linear(2, 4100, 96);
    norms(1, 1);
    norms(4, 37);
    norms(48, 128);
    conv(1, 5, 4);
    conv(7, 33, 4);
    conv(3, 4, 1);
    conv(5, 2050, 3);
    delta(1, 1, 1, 1, 1);
    delta(2, 6, 8, 5, 4);
    delta(4, 12, 32, 32, 3);
    delta(16, 48, 64, 64, 2);
    return 0;
    }
