// inference_batch.xc — the batched forms of the Inference operations: a
// matrix of tokens through a layer. linear (f32, bf16 and f16 weights, both
// orders), rmsNorm, l2Norm, rmsNormGated, softmax, silu, swiglu and sigmoid
// over many rows against the same rows one at a time; logSoftmax and logProb
// against a plain loop over the row; attention on a causal block against the
// same positions one at a time, and with a KV cache prefix; batched
// attention, causalConv and deltaRule over sequences of different lengths
// against the same sequences run alone; deltaRule over a sequence against
// repeated one-position calls. Every comparison is bit for bit, but for
// linear's speed order from 16 rows (the matrix kernel's sums), which must
// be within a rounding bound of each row alone.
//xtc-na: xt6502, m68k — a tensor value is wider than the 16 bytes xt6502 returns by value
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

void fill3(tensor<f32, 3> t, f32 k)
    {
    for (u64 i = 0; i < t.shape(0); i++) : serial
        for (u64 j = 0; j < t.shape(1); j++) : serial
            for (u64 l = 0; l < t.shape(2); l++) : serial
                t[i, j, l] = rnd() * k;
    }

void fill4(tensor<f32, 4> t, f32 k)
    {
    for (u64 i = 0; i < t.shape(0); i++) : serial
        for (u64 j = 0; j < t.shape(1); j++) : serial
            for (u64 l = 0; l < t.shape(2); l++) : serial
                for (u64 m = 0; m < t.shape(3); m++) : serial
                    t[i, j, l, m] = rnd() * k;
    }

u32 differ2(tensor<f32, 2> a, tensor<f32, 2> b)
    {
    u32 bad = 0;
    for (u64 i = 0; i < a.shape(0); i++) : serial
        for (u64 j = 0; j < a.shape(1); j++) : serial
            if (!same(a[i, j], b[i, j]))
                bad++;
    return bad;
    }

u32 differ3(tensor<f32, 3> a, tensor<f32, 3> b)
    {
    u32 bad = 0;
    for (u64 i = 0; i < a.shape(0); i++) : serial
        for (u64 j = 0; j < a.shape(1); j++) : serial
            for (u64 l = 0; l < a.shape(2); l++) : serial
                if (!same(a[i, j, l], b[i, j, l]))
                    bad++;
    return bad;
    }

u32 differ4(tensor<f32, 4> a, tensor<f32, 4> b)
    {
    u32 bad = 0;
    for (u64 i = 0; i < a.shape(0); i++) : serial
        for (u64 j = 0; j < a.shape(1); j++) : serial
            for (u64 l = 0; l < a.shape(2); l++) : serial
                for (u64 m = 0; m < a.shape(3); m++) : serial
                    if (!same(a[i, j, l, m], b[i, j, l, m]))
                        bad++;
    return bad;
    }

// ── linear and the row operations ────────────────────────────────────────

f32 absf(f32 v)
    {
    return v < 0.0 ? 0.0 - v : v;
    }

// Outputs of a batch product that miss the same row alone: bits other than
// its (`exact`), or else further from it than k units in the last place of
// the sum of the terms' magnitudes (w the weight widened to f32).
u32 missRows(tensor<f32, 2> got, tensor<f32, 2> alone, u64 r, tensor<f32, 2> x, tensor<f32, 2> w, bool exact)
    {
    if (exact)
        return differ2(got[r..r + 1, ..], alone);
    u32 bad = 0;
    u64 k = x.shape(1);
    for (u64 o = 0; o < w.shape(0); o++) : serial
        {
        f32 mag = 0.0;
        for (u64 j = 0; j < k; j++) : serial
            mag = mag + absf(x[r, j] * w[o, j]);
        if (absf(got[r, o] - alone[0, o]) > (f32)k * mag * 1.2e-7)
            bad++;
        }
    return bad;
    }

// linear over `rows` rows against each row alone: bit for bit in the
// default order and in the speed order below 16 rows; from 16 rows the speed
// order runs the matrix kernel's sums, within a rounding bound of the row's
// 64 lanes.
void linearBatch(u64 rows, u64 k, u64 n, bool speed)
    {
    tensor<f32, 2> x = new tensor<f32, 2>(rows, k);
    fill2(x, 1.0);
    tensor<f32, 2> wf = new tensor<f32, 2>(n, k);
    fill2(wf, 0.2);
    tensor<bf16, 2> wb = new tensor<bf16, 2>(n, k);
    tensor<f32, 2> wbf = new tensor<f32, 2>(n, k);
    for (u64 i = 0; i < n; i++) : serial
        for (u64 j = 0; j < k; j++) : serial
            {
            wb[i, j] = (bf16)wf[i, j];
            wbf[i, j] = (f32)wb[i, j];
            }
    tensor<f16, 2> wh = new tensor<f16, 2>(n, k);
    tensor<f32, 2> whf = new tensor<f32, 2>(n, k);
    for (u64 i = 0; i < n; i++) : serial
        for (u64 j = 0; j < k; j++) : serial
            {
            wh[i, j] = (f16)wf[i, j];
            whf[i, j] = (f32)wh[i, j];
            }
    bool exact = !speed || rows < 16;
    u32 bad = 0;
    tensor<f32, 2> gf = Inference.linear(x, wf, speed);
    tensor<f32, 2> gb = Inference.linear(x, wb, speed);
    tensor<f32, 2> gh = Inference.linear(x, wh, speed);
    for (u64 r = 0; r < rows; r++) : serial
        {
        tensor<f32, 2> xr = new tensor<f32, 2>(1, k);
        xr[0, ..] = x[r, ..];
        bad = bad + missRows(gf, Inference.linear(xr, wf, speed), r, x, wf, exact);
        bad = bad + missRows(gb, Inference.linear(xr, wb, speed), r, x, wbf, exact);
        bad = bad + missRows(gh, Inference.linear(xr, wh, speed), r, x, whf, exact);
        }
    Stdio.printf("linear %ux%u by %u, speed %d: %u %s\n", (u32)rows, (u32)k, (u32)n, speed ? 1 : 0, bad, exact ? "differ" : "outside the bound");
    }

// One rows-by-n operation's batch result against its rows one at a time.
void rowOps(u64 rows, u64 n)
    {
    tensor<f32, 2> x = new tensor<f32, 2>(rows, n);
    fill2(x, 2.0);
    tensor<f32, 2> gate = new tensor<f32, 2>(rows, n);
    fill2(gate, 2.0);
    tensor<f32, 1> w = new tensor<f32, 1>(n);
    for (u64 j = 0; j < n; j++) : serial
        w[j] = rnd() + 1.0;
    u32 rmsBad = 0;
    u32 l2Bad = 0;
    u32 gatedBad = 0;
    u32 smBad = 0;
    u32 siBad = 0;
    u32 swBad = 0;
    u32 sgBad = 0;
    tensor<f32, 2> gRms = Inference.rmsNorm(x, w, 0.000001);
    tensor<f32, 2> gL2 = Inference.l2Norm(x, 0.000001);
    tensor<f32, 2> gGated = Inference.rmsNormGated(x, w, gate, 0.000001);
    tensor<f32, 2> gSm = Inference.softmax(x);
    tensor<f32, 2> gSi = Inference.silu(x);
    tensor<f32, 2> gSw = Inference.swiglu(gate, x);
    tensor<f32, 2> gSg = Inference.sigmoid(x);
    for (u64 r = 0; r < rows; r++) : serial
        {
        tensor<f32, 2> xr = x[r..r + 1, ..];
        tensor<f32, 2> gr = gate[r..r + 1, ..];
        rmsBad = rmsBad + differ2(gRms[r..r + 1, ..], Inference.rmsNorm(xr, w, 0.000001));
        l2Bad = l2Bad + differ2(gL2[r..r + 1, ..], Inference.l2Norm(xr, 0.000001));
        gatedBad = gatedBad + differ2(gGated[r..r + 1, ..], Inference.rmsNormGated(xr, w, gr, 0.000001));
        smBad = smBad + differ2(gSm[r..r + 1, ..], Inference.softmax(xr));
        siBad = siBad + differ2(gSi[r..r + 1, ..], Inference.silu(xr));
        swBad = swBad + differ2(gSw[r..r + 1, ..], Inference.swiglu(gr, xr));
        sgBad = sgBad + differ2(gSg[r..r + 1, ..], Inference.sigmoid(xr));
        }
    Stdio.printf("rows of %u by %u: rmsNorm %u, l2Norm %u, rmsNormGated %u, softmax %u, silu %u, swiglu %u, sigmoid %u differ\n",
                  (u32)rows, (u32)n, rmsBad, l2Bad, gatedBad, smBad, siBad, swBad, sgBad);
    }

// ── logSoftmax and logProb ───────────────────────────────────────────────

void logProbs(u64 rows, u64 vocab)
    {
    tensor<f32, 2> x = new tensor<f32, 2>(rows, vocab);
    fill2(x, 30.0);
    tensor<i32, 1> ids = new tensor<i32, 1>(rows);
    for (u64 i = 0; i < rows; i++) : serial
        ids[i] = (i32)((i * 17 + 5) % vocab);
    tensor<f32, 2> ls = Inference.logSoftmax(x);
    tensor<f32, 1> lp = Inference.logProb(x, ids);
    tensor<f32, 2> lsRow = new tensor<f32, 2>(1, vocab);
    u32 bad = 0;
    for (u64 i = 0; i < rows; i++) : serial
        {
        f32 m = x[i, 0];
        for (u64 j = 1; j < vocab; j++) : serial
            if (x[i, j] > m)
                m = x[i, j];
        f32 sum = 0.0;
        for (u64 j = 0; j < vocab; j++) : serial
            sum = sum + Math.exp(x[i, j] - m);
        f32 l = Math.ln(sum);
        for (u64 j = 0; j < vocab; j++) : serial
            if (!same(ls[i, j], (x[i, j] - m) - l))
                bad++;
        if (!same(lp[i], (x[i, ids[i]] - m) - l) || !same(lp[i], ls[i, ids[i]]))
            bad++;
        Inference.logSoftmax(lsRow, x[i..i + 1, ..]);
        bad = bad + differ2(lsRow, ls[i..i + 1, ..]);
        if (!same(Inference.logProb(x[i..i + 1, ..], ids[i..i + 1])[0], lp[i]))
            bad++;
        }
    Stdio.printf("logSoftmax and logProb %ux%u: %u differ\n", (u32)rows, (u32)vocab, bad);
    }

// ── attention ────────────────────────────────────────────────────────────

void attnBlock(u64 heads, u64 kvHeads, u64 seq, u64 d)
    {
    tensor<f32, 3> q = new tensor<f32, 3>(heads, seq, d);
    tensor<f32, 3> k = new tensor<f32, 3>(kvHeads, seq, d);
    tensor<f32, 3> v = new tensor<f32, 3>(kvHeads, seq, d);
    fill3(q, 1.0);
    fill3(k, 1.0);
    fill3(v, 1.0);
    tensor<f32, 3> block = Inference.attention(q, k, v, true);
    u32 bad = 0;
    for (u64 i = 0; i < seq; i++) : serial
        {
        tensor<f32, 3> step = Inference.attention(q[.., i..i + 1, ..], k[.., 0..i + 1, ..], v[.., 0..i + 1, ..], true);
        bad = bad + differ3(block[.., i..i + 1, ..], step);
        }
    Stdio.printf("attention causal block %u heads, %u kv heads, %u positions, d %u: %u differ\n",
                 (u32)heads, (u32)kvHeads, (u32)seq, (u32)d, bad);
    // The same block after four cached positions.
    KVCache* c1 = KVCache.withCapacity(kvHeads, seq + 4, d);
    KVCache* c2 = KVCache.withCapacity(kvHeads, seq + 4, d);
    tensor<f32, 3> k2 = new tensor<f32, 3>(kvHeads, seq, d);
    tensor<f32, 3> v2 = new tensor<f32, 3>(kvHeads, seq, d);
    fill3(k2, 1.0);
    fill3(v2, 1.0);
    tensor<f32, 3> q2 = new tensor<f32, 3>(heads, seq, d);
    fill3(q2, 1.0);
    c1.append(k[.., 0..4, ..], v[.., 0..4, ..]);
    c2.append(k[.., 0..4, ..], v[.., 0..4, ..]);
    c1.append(k2, v2);
    tensor<f32, 3> withPast = Inference.attention(q2, c1.keys(), c1.values(), true);
    u32 bad2 = 0;
    for (u64 i = 0; i < seq; i++) : serial
        {
        c2.append(k2[.., i..i + 1, ..], v2[.., i..i + 1, ..]);
        tensor<f32, 3> step = Inference.attention(q2[.., i..i + 1, ..], c2.keys(), c2.values(), true);
        bad2 = bad2 + differ3(withPast[.., i..i + 1, ..], step);
        }
    Stdio.printf("attention block after %u cached positions: %u differ\n", (u32)4, bad2);
    }

void attnBatch(u64 batch, u64 heads, u64 kvHeads, u64 seq, u64 d)
    {
    tensor<f32, 4> q = new tensor<f32, 4>(batch, heads, seq, d);
    tensor<f32, 4> k = new tensor<f32, 4>(batch, kvHeads, seq, d);
    tensor<f32, 4> v = new tensor<f32, 4>(batch, kvHeads, seq, d);
    fill4(q, 1.0);
    fill4(k, 1.0);
    fill4(v, 1.0);
    tensor<i32, 1> len = new tensor<i32, 1>(batch);
    len[0] = 3;
    len[1] = 1;
    len[2] = (i32)seq;
    if (batch > 3)
        len[3] = 2;
    tensor<f32, 4> got = Inference.attention(q, k, v, len, true);
    u32 bad = 0;
    for (u64 b = 0; b < batch; b++) : serial
        {
        u64 n = (u64)len[b];
        tensor<f32, 3> want = Inference.attention(q[b, .., 0..n, ..], k[b, .., 0..n, ..], v[b, .., 0..n, ..], true);
        bad = bad + differ3(got[b, .., 0..n, ..], want);
        for (u64 i = n; i < seq; i++) : serial
            for (u64 h = 0; h < heads; h++) : serial
                for (u64 l = 0; l < d; l++) : serial
                    if (!same(got[b, h, i, l], 0.0))
                        bad++;
        }
    Stdio.printf("attention batch %u x %u heads, %u kv heads, %u positions, d %u, causal: %u differ\n",
                 (u32)batch, (u32)heads, (u32)kvHeads, (u32)seq, (u32)d, bad);
    // Without the causal mask: every query of a sequence sees its first n keys.
    u64 kvLen = seq + 2;
    tensor<f32, 4> k2 = new tensor<f32, 4>(batch, kvHeads, kvLen, d);
    tensor<f32, 4> v2 = new tensor<f32, 4>(batch, kvHeads, kvLen, d);
    fill4(k2, 1.0);
    fill4(v2, 1.0);
    tensor<f32, 4> got2 = Inference.attention(q, k2, v2, len, false);
    u32 bad2 = 0;
    for (u64 b = 0; b < batch; b++) : serial
        {
        u64 n = (u64)len[b];
        tensor<f32, 3> want = Inference.attention(q[b, .., 0..n, ..], k2[b, .., 0..n, ..], v2[b, .., 0..n, ..], false);
        bad2 = bad2 + differ3(got2[b, .., 0..n, ..], want);
        }
    Stdio.printf("attention batch without a mask: %u differ\n", bad2);
    }

// ── causalConv ───────────────────────────────────────────────────────────

void convBatch(u64 batch, u64 seq, u64 ch, u64 width)
    {
    tensor<f32, 3> x = new tensor<f32, 3>(batch, seq, ch);
    fill3(x, 1.0);
    tensor<f32, 2> w = new tensor<f32, 2>(ch, width);
    fill2(w, 1.0);
    tensor<f32, 3> s0 = new tensor<f32, 3>(batch, ch, width - 1);
    fill3(s0, 1.0);
    tensor<f32, 3> sb = new tensor<f32, 3>(batch, ch, width - 1);
    sb[.., .., ..] = s0;
    tensor<i32, 1> len = new tensor<i32, 1>(batch);
    len[0] = (i32)seq;
    len[1] = 2;
    len[2] = 0;
    tensor<f32, 3> got = Inference.causalConv(x, w, sb, len);
    u32 bad = 0;
    for (u64 b = 0; b < batch; b++) : serial
        {
        u64 n = (u64)len[b];
        tensor<f32, 3> st = new tensor<f32, 3>(1, ch, width - 1);
        st[0, .., ..] = s0[b, .., ..];
        if (n > 0)
            {
            tensor<f32, 2> want = Inference.causalConv(x[b, 0..n, ..], w, st[0, .., ..]);
            bad = bad + differ2(got[b, 0..n, ..], want);
            }
        for (u64 i = n; i < seq; i++) : serial
            for (u64 c = 0; c < ch; c++) : serial
                if (!same(got[b, i, c], 0.0))
                    bad++;
        bad = bad + differ3(sb[b..b + 1, .., ..], st);
        }
    Stdio.printf("causalConv batch %u x %u positions, %u channels, width %u: %u differ\n",
                 (u32)batch, (u32)seq, (u32)ch, (u32)width, bad);
    }

// ── deltaRule ────────────────────────────────────────────────────────────

void deltaSeq(u64 kh, u64 vh, u64 dk, u64 dv, u64 seq)
    {
    tensor<f32, 3> q = new tensor<f32, 3>(seq, kh, dk);
    tensor<f32, 3> k = new tensor<f32, 3>(seq, kh, dk);
    tensor<f32, 3> v = new tensor<f32, 3>(seq, vh, dv);
    tensor<f32, 2> g = new tensor<f32, 2>(seq, vh);
    tensor<f32, 2> beta = new tensor<f32, 2>(seq, vh);
    fill3(q, 0.5);
    fill3(k, 0.5);
    fill3(v, 2.0);
    for (u64 p = 0; p < seq; p++) : serial
        for (u64 h = 0; h < vh; h++) : serial
            {
            g[p, h] = rnd() - 0.6;
            beta[p, h] = rnd() + 0.5;
            }
    tensor<f32, 3> s0 = new tensor<f32, 3>(vh, dk, dv);
    fill3(s0, 1.0);
    tensor<f32, 3> s1 = new tensor<f32, 3>(vh, dk, dv);
    s1[.., .., ..] = s0;
    tensor<f32, 3> s2 = new tensor<f32, 3>(vh, dk, dv);
    s2[.., .., ..] = s0;
    tensor<f32, 3> want = new tensor<f32, 3>(seq, vh, dv);
    for (u64 p = 0; p < seq; p++) : serial
        want[p, .., ..] = Inference.deltaRule(q[p, .., ..], k[p, .., ..], v[p, .., ..], g[p, ..], beta[p, ..], s1);
    tensor<f32, 3> got = Inference.deltaRule(q, k, v, g, beta, s2);
    u32 bad = differ3(got, want) + differ3(s2, s1);
    Stdio.printf("deltaRule sequence %u key heads, %u value heads, %ux%u, %u positions: %u differ\n",
                 (u32)kh, (u32)vh, (u32)dk, (u32)dv, (u32)seq, bad);
    }

void deltaBatch(u64 batch, u64 seq, u64 kh, u64 vh, u64 dk, u64 dv)
    {
    tensor<f32, 4> q = new tensor<f32, 4>(batch, seq, kh, dk);
    tensor<f32, 4> k = new tensor<f32, 4>(batch, seq, kh, dk);
    tensor<f32, 4> v = new tensor<f32, 4>(batch, seq, vh, dv);
    tensor<f32, 3> g = new tensor<f32, 3>(batch, seq, vh);
    tensor<f32, 3> beta = new tensor<f32, 3>(batch, seq, vh);
    fill4(q, 0.5);
    fill4(k, 0.5);
    fill4(v, 2.0);
    for (u64 b = 0; b < batch; b++) : serial
        for (u64 p = 0; p < seq; p++) : serial
            for (u64 h = 0; h < vh; h++) : serial
                {
                g[b, p, h] = rnd() - 0.6;
                beta[b, p, h] = rnd() + 0.5;
                }
    tensor<f32, 4> s0 = new tensor<f32, 4>(batch, vh, dk, dv);
    fill4(s0, 1.0);
    tensor<f32, 4> sb = new tensor<f32, 4>(batch, vh, dk, dv);
    sb[.., .., .., ..] = s0;
    tensor<i32, 1> len = new tensor<i32, 1>(batch);
    len[0] = (i32)seq;
    len[1] = 2;
    len[2] = 0;
    tensor<f32, 4> got = Inference.deltaRule(q, k, v, g, beta, len, sb);
    u32 bad = 0;
    for (u64 b = 0; b < batch; b++) : serial
        {
        u64 n = (u64)len[b];
        tensor<f32, 3> st = new tensor<f32, 3>(vh, dk, dv);
        st[.., .., ..] = s0[b, .., .., ..];
        for (u64 p = 0; p < n; p++) : serial
            {
            tensor<f32, 2> want = Inference.deltaRule(q[b, p, .., ..], k[b, p, .., ..], v[b, p, .., ..], g[b, p, ..], beta[b, p, ..], st);
            bad = bad + differ2(got[b, p, .., ..], want);
            }
        for (u64 p = n; p < seq; p++) : serial
            for (u64 h = 0; h < vh; h++) : serial
                for (u64 j = 0; j < dv; j++) : serial
                    if (!same(got[b, p, h, j], 0.0))
                        bad++;
        bad = bad + differ3(sb[b, .., .., ..], st);
        }
    Stdio.printf("deltaRule batch %u x %u positions, %u key heads, %u value heads, %ux%u: %u differ\n",
                 (u32)batch, (u32)seq, (u32)kh, (u32)vh, (u32)dk, (u32)dv, bad);
    }

i32 main(void)
    {
    gSeed = 777;
    linearBatch(5, 130, 33, false);
    linearBatch(5, 130, 33, true);
    linearBatch(3, 70, 17, true);
    linearBatch(20, 130, 33, false);
    linearBatch(20, 130, 33, true);
    rowOps(7, 45);
    rowOps(1, 45);
    logProbs(7, 61);
    attnBlock(4, 2, 6, 8);
    attnBatch(3, 4, 2, 5, 8);
    convBatch(3, 5, 7, 4);
    deltaSeq(2, 6, 8, 5, 4);
    deltaBatch(3, 4, 2, 4, 6, 5);
    return 0;
    }
