// inference_ops.xc — Inference, KVCache, Sampler and SeededRandom. Every
// operation is checked bit for bit against a plain scalar loop that does the
// same operations in the same order, read through the tensors' own indexing:
// rmsNorm (f32, f16 and bf16 weights, rows of length 1, in place, a strided
// x), softmax (rows of length 1, in place, a transposed x), silu and swiglu,
// both rotary layouts (full and partial rotary dimensions, explicit and
// counted positions), attention (grouped-query ratios 1, 4 and 8, causal at
// seq 1 and seq > 1, unmasked, a non-contiguous destination, an explicit
// scale), the KV cache (appended in pieces, decode against prefill), the
// embedding gather (f32, f16 and bf16 tables), argmax, the PCG32 reference
// numbers, and sampling (temperature 0, top-k, top-p at and around its
// boundaries, ties, a long run of draws against the reference). The large
// cases are big enough for the expressions and products to be par blocks,
// so the check holds wherever par runs them.
//xtc-na: xt6502, m68k — a tensor value is wider than the 16 bytes xt6502 returns by value; on the ST the decode-size attention cases (32 heads over 300 cached positions) run past the simulator's two billion instructions, after every earlier case matches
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
    for (u64 h = 0; h < t.shape(0); h++) : serial
        for (u64 i = 0; i < t.shape(1); i++) : serial
            for (u64 j = 0; j < t.shape(2); j++) : serial
                t[h, i, j] = rnd() * k;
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

// ── rmsNorm ──────────────────────────────────────────────────────────────

tensor<f32, 2> refRms(tensor<f32, 2> x, tensor<f32, 1> w, f32 eps)
    {
    u64 n = x.shape(1);
    tensor<f32, 2> o = new tensor<f32, 2>(x.shape(0), n);
    for (u64 i = 0; i < x.shape(0); i++) : serial
        {
        f32 ss = 0.0;
        for (u64 k = 0; k < n; k++) :goal(accuracy)
            ss = ss + x[i, k] * x[i, k];
        f32 r = 1.0 / Math.sqrt(ss / (f32)n + eps);
        for (u64 k = 0; k < n; k++) :goal(accuracy)
            o[i, k] = x[i, k] * r * w[k];
        }
    return o;
    }

void rms(u64 rows, u64 n)
    {
    tensor<f32, 2> x = new tensor<f32, 2>(rows, n);
    fill2(x, 4.0);
    tensor<f32, 1> w = new tensor<f32, 1>(n);
    tensor<f16, 1> wh = new tensor<f16, 1>(n);
    tensor<bf16, 1> wb = new tensor<bf16, 1>(n);
    for (u64 k = 0; k < n; k++) : serial
        {
        wh[k] = (f16)(1.0 + rnd());
        wb[k] = (bf16)(1.0 + rnd());
        }
    for (u64 k = 0; k < n; k++) : serial
        w[k] = (f32)wh[k];
    u32 bad = differ2(Inference.rmsNorm(x, w, 0.00001), refRms(x, w, 0.00001));
    bad = bad + differ2(Inference.rmsNorm(x, wh, 0.00001), refRms(x, w, 0.00001));
    for (u64 k = 0; k < n; k++) : serial
        w[k] = (f32)wb[k];
    bad = bad + differ2(Inference.rmsNorm(x, wb, 0.000001), refRms(x, w, 0.000001));
    // In place, and from a transposed (strided) x.
    tensor<f32, 2> want = refRms(x, w, 0.25);
    tensor<f32, 2> y = x.copy();
    Inference.rmsNorm(y, y, w, 0.25);
    bad = bad + differ2(y, want);
    tensor<f32, 2> xt = new tensor<f32, 2>(n, rows);
    xt.transpose()[.., ..] = x;
    bad = bad + differ2(Inference.rmsNorm(xt.transpose(), w, 0.25), want);
    Stdio.printf("rmsNorm %ux%u: %u differ\n", (u32)rows, (u32)n, bad);
    }

// ── softmax ──────────────────────────────────────────────────────────────

tensor<f32, 2> refSoftmax(tensor<f32, 2> x)
    {
    u64 n = x.shape(1);
    tensor<f32, 2> o = new tensor<f32, 2>(x.shape(0), n);
    for (u64 i = 0; i < x.shape(0); i++) : serial
        {
        f32 m = x[i, 0];
        for (u64 j = 1; j < n; j++) : serial
            if (x[i, j] > m)
                m = x[i, j];
        f32 s = 0.0;
        for (u64 j = 0; j < n; j++) :goal(accuracy)
            {
            o[i, j] = Math.exp(x[i, j] - m);
            s = s + o[i, j];
            }
        for (u64 j = 0; j < n; j++) : serial
            o[i, j] = o[i, j] / s;
        }
    return o;
    }

void softmax(u64 rows, u64 n)
    {
    tensor<f32, 2> x = new tensor<f32, 2>(rows, n);
    fill2(x, 20.0);
    tensor<f32, 2> want = refSoftmax(x);
    u32 bad = differ2(Inference.softmax(x), want);
    tensor<f32, 2> y = x.copy();
    Inference.softmax(y, y);
    bad = bad + differ2(y, want);
    tensor<f32, 2> xt = new tensor<f32, 2>(n, rows);
    xt.transpose()[.., ..] = x;
    bad = bad + differ2(Inference.softmax(xt.transpose()), want);
    Stdio.printf("softmax %ux%u: %u differ\n", (u32)rows, (u32)n, bad);
    }

// ── silu, swiglu ─────────────────────────────────────────────────────────

void activations(u64 rows, u64 n)
    {
    tensor<f32, 2> g = new tensor<f32, 2>(rows, n);
    tensor<f32, 2> u = new tensor<f32, 2>(rows, n);
    fill2(g, 30.0);
    fill2(u, 2.0);
    g[0, 0] = -100.0;
    g[rows - 1, n - 1] = 100.0;
    tensor<f32, 2> s = Inference.silu(g);
    tensor<f32, 2> w = Inference.swiglu(g, u);
    tensor<f32, 2> s2 = new tensor<f32, 2>(rows, n);
    tensor<f32, 2> w2 = new tensor<f32, 2>(rows, n);
    Inference.silu(s2, g);
    Inference.swiglu(w2, g, u);
    u32 bad = 0;
    for (u64 i = 0; i < rows; i++) : serial
        for (u64 j = 0; j < n; j++) : serial
            {
            f32 x = g[i, j];
            f32 si = x / (1.0 + Math.exp(-x));
            f32 sw = x / (1.0 + Math.exp(-x)) * u[i, j];
            if (!same(s[i, j], si) || !same(s2[i, j], si))
                bad++;
            if (!same(w[i, j], sw) || !same(w2[i, j], sw))
                bad++;
            }
    Stdio.printf("silu, swiglu %ux%u: %u differ (silu(-100) %.1f, silu(100) %.1f)\n", (u32)rows, (u32)n, bad, s[0, 0],
                 s[rows - 1, n - 1]);
    }

// ── RoPE ─────────────────────────────────────────────────────────────────

// pairs: elements (2p, 2p + 1); otherwise (p, p + rd / 2).
tensor<f32, 3> refRope(tensor<f32, 3> x, tensor<i32, 1> pos, f32 theta, u64 rd, bool pairs)
    {
    tensor<f32, 3> o = x.copy();
    u64 half = rd / 2;
    for (u64 h = 0; h < x.shape(0); h++) : serial
        for (u64 i = 0; i < x.shape(1); i++) : serial
            for (u64 p = 0; p < half; p++) : serial
                {
                f32 inv = 1.0 / Math.pow(theta, (f32)(2 * p) / (f32)rd);
                f32 angle = (f32)pos[i] * inv;
                f32 c = Math.cos(angle);
                f32 s = Math.sin(angle);
                u64 ia = pairs ? 2 * p : p;
                u64 ib = pairs ? 2 * p + 1 : p + half;
                f32 a = x[h, i, ia];
                f32 b = x[h, i, ib];
                o[h, i, ia] = a * c - b * s;
                o[h, i, ib] = a * s + b * c;
                }
    return o;
    }

void rope(u64 heads, u64 seq, u64 d, u64 rd, u64 start)
    {
    tensor<f32, 3> x = new tensor<f32, 3>(heads, seq, d);
    fill3(x, 2.0);
    tensor<i32, 1> pos = Inference.positions(start, seq);
    pos[0] = (i32)start * 3 + 1;
    tensor<f32, 3> a = x.copy();
    tensor<f32, 3> b = x.copy();
    Inference.ropePairs(a, pos, 10000.0, rd);
    Inference.ropeHalves(b, pos, 500000.0, rd);
    u32 bad = differ3(a, refRope(x, pos, 10000.0, rd, true)) + differ3(b, refRope(x, pos, 500000.0, rd, false));
    // Counted positions, on a permuted view (seq, heads, d) -> (heads, seq, d).
    tensor<f32, 3> xs = new tensor<f32, 3>(seq, heads, d);
    tensor<f32, 3> v = xs.permute(1, 0, 2);
    v[.., .., ..] = x;
    Inference.ropeHalves(v, start, 10000.0, rd);
    bad = bad + differ3(v, refRope(x, Inference.positions(start, seq), 10000.0, rd, false));
    Stdio.printf("rope %ux%ux%u, rotary %u: %u differ\n", (u32)heads, (u32)seq, (u32)d, (u32)rd, bad);
    }

// ── Attention ────────────────────────────────────────────────────────────

tensor<f32, 3> refAttention(tensor<f32, 3> q, tensor<f32, 3> k, tensor<f32, 3> v, bool causal, f32 scale)
    {
    u64 heads = q.shape(0);
    u64 seq = q.shape(1);
    u64 d = q.shape(2);
    u64 kvLen = k.shape(1);
    u64 r = heads / k.shape(0);
    tensor<f32, 3> o = new tensor<f32, 3>(heads, seq, d);
    tensor<f32, 1> s = new tensor<f32, 1>(kvLen);
    for (u64 h = 0; h < heads; h++) : serial
        for (u64 i = 0; i < seq; i++) : serial
            {
            u64 g = h / r;
            u64 lim = causal ? kvLen - seq + i + 1 : kvLen;
            for (u64 j = 0; j < kvLen; j++) : serial
                {
                f32 dot = 0.0;
                for (u64 t = 0; t < d; t++) :goal(accuracy)
                    dot = dot + q[h, i, t] * k[g, j, t];
                s[j] = dot * scale;
                }
            f32 m = s[0];
            for (u64 j = 1; j < lim; j++) : serial
                if (s[j] > m)
                    m = s[j];
            f32 sum = 0.0;
            for (u64 j = 0; j < lim; j++) :goal(accuracy)
                {
                s[j] = Math.exp(s[j] - m);
                sum = sum + s[j];
                }
            for (u64 j = 0; j < lim; j++) : serial
                s[j] = s[j] / sum;
            for (u64 t = 0; t < d; t++) : serial
                {
                f32 acc = 0.0;
                for (u64 j = 0; j < lim; j++) :goal(accuracy)
                    acc = acc + s[j] * v[g, j, t];
                o[h, i, t] = acc;
                }
            }
    return o;
    }

void attention(u64 heads, u64 kvHeads, u64 seq, u64 kvLen, u64 d, bool causal)
    {
    tensor<f32, 3> q = new tensor<f32, 3>(heads, seq, d);
    tensor<f32, 3> k = new tensor<f32, 3>(kvHeads, kvLen, d);
    tensor<f32, 3> v = new tensor<f32, 3>(kvHeads, kvLen, d);
    fill3(q, 4.0);
    fill3(k, 4.0);
    fill3(v, 2.0);
    f32 scale = 1.0 / Math.sqrt((f32)d);
    tensor<f32, 3> want = refAttention(q, k, v, causal, scale);
    u32 bad = differ3(Inference.attention(q, k, v, causal), want);
    // Into a non-contiguous destination (every other row of a wider one),
    // with an explicit scale.
    tensor<f32, 3> wide = new tensor<f32, 3>(heads, seq, 2 * d);
    tensor<f32, 3> out = wide[.., .., 0..d];
    Inference.attention(out, q, k, v, causal, 0.125);
    bad = bad + differ3(out, refAttention(q, k, v, causal, 0.125));
    // Keys with a position stride of 1, values with an element stride other
    // than 1, queries permuted: every loop form of the kernel.
    tensor<f32, 3> kt = new tensor<f32, 3>(kvHeads, d, kvLen);
    tensor<f32, 3> vt = new tensor<f32, 3>(kvHeads, d, kvLen);
    tensor<f32, 3> qt = new tensor<f32, 3>(seq, heads, d);
    tensor<f32, 3> kv = kt.permute(0, 2, 1);
    tensor<f32, 3> vv = vt.permute(0, 2, 1);
    tensor<f32, 3> qv = qt.permute(1, 0, 2);
    kv[.., .., ..] = k;
    vv[.., .., ..] = v;
    qv[.., .., ..] = q;
    bad = bad + differ3(Inference.attention(qv, kv, vv, causal), want);
    Stdio.printf("attention heads %u/%u seq %u kv %u d %u%s: %u differ\n", (u32)heads, (u32)kvHeads, (u32)seq, (u32)kvLen, (u32)d,
                 causal ? " causal" : "", bad);
    }

// The cache filled by a prefill of `pre` positions and then one position at
// a time: each decode step's attention equals the reference over the keys
// so far, and the last equals a prefill of everything.
void cache(u64 heads, u64 kvHeads, u64 pre, u64 steps, u64 d)
    {
    u64 total = pre + steps;
    tensor<f32, 3> q = new tensor<f32, 3>(heads, total, d);
    tensor<f32, 3> k = new tensor<f32, 3>(kvHeads, total, d);
    tensor<f32, 3> v = new tensor<f32, 3>(kvHeads, total, d);
    fill3(q, 4.0);
    fill3(k, 4.0);
    fill3(v, 2.0);
    KVCache* c = KVCache.withCapacity(kvHeads, total + 3, d);
    c.append(k[.., 0..pre, ..], v[.., 0..pre, ..]);
    u32 bad = differ3(Inference.attention(q[.., 0..pre, ..], c.keys(), c.values(), true),
                      refAttention(q[.., 0..pre, ..], k[.., 0..pre, ..], v[.., 0..pre, ..], true, 1.0 / Math.sqrt((f32)d)));
    for (u64 t = pre; t < total; t++) : serial
        {
        c.append(k[.., t..t + 1, ..], v[.., t..t + 1, ..]);
        tensor<f32, 3> o = Inference.attention(q[.., t..t + 1, ..], c.keys(), c.values(), true);
        bad = bad + differ3(o, refAttention(q[.., t..t + 1, ..], k[.., 0..t + 1, ..], v[.., 0..t + 1, ..], true,
                                            1.0 / Math.sqrt((f32)d)));
        }
    tensor<f32, 3> full = Inference.attention(q, k, v, true);
    tensor<f32, 3> last = Inference.attention(q[.., total - 1..total, ..], c.keys(), c.values(), true);
    bad = bad + differ3(last, full[.., total - 1..total, ..]);
    // The keys are views of the cache's storage: no copy as it grows.
    tensor<f32, 3> ks = c.keys();
    bool shared = ks.data() == c.keys().data();
    c.truncate(pre);
    Stdio.printf("cache %u + %u steps: %u differ, length %u of %u after truncate, views shared %d\n", (u32)pre, (u32)steps, bad,
                 (u32)c.length(), (u32)c.capacity(), shared ? 1 : 0);
    }

// ── embedding ────────────────────────────────────────────────────────────

void embedding(u64 vocab, u64 dim, u64 n)
    {
    tensor<f32, 2> t = new tensor<f32, 2>(vocab, dim);
    tensor<f16, 2> th = new tensor<f16, 2>(vocab, dim);
    tensor<bf16, 2> tb = new tensor<bf16, 2>(vocab, dim);
    fill2(t, 8.0);
    for (u64 i = 0; i < vocab; i++) : serial
        for (u64 j = 0; j < dim; j++) : serial
            {
            th[i, j] = (f16)t[i, j];
            tb[i, j] = (bf16)t[i, j];
            }
    tensor<i32, 1> ids = new tensor<i32, 1>(n);
    for (u64 i = 0; i < n; i++) : serial
        ids[i] = (i32)((i * 7 + 3) % vocab);
    ids[0] = (i32)(vocab - 1);
    tensor<f32, 2> a = Inference.embedding(t, ids);
    tensor<f32, 2> b = Inference.embedding(th, ids);
    tensor<f32, 2> c = Inference.embedding(tb, ids);
    u32 bad = 0;
    for (u64 i = 0; i < n; i++) : serial
        for (u64 j = 0; j < dim; j++) : serial
            {
            u64 id = (u64)ids[i];
            if (!same(a[i, j], t[id, j]) || !same(b[i, j], (f32)th[id, j]) || !same(c[i, j], (f32)tb[id, j]))
                bad++;
            }
    Stdio.printf("embedding %u of %ux%u: %u differ\n", (u32)n, (u32)vocab, (u32)dim, bad);
    }

// ── Sampling ─────────────────────────────────────────────────────────────

// The reference PCG32 and sampler, written out again.
u64 gState;
u64 gInc;

u32 pcg(void)
    {
    u64 old = gState;
    gState = old * 6364136223846793005 + gInc;
    u32 x = (u32)(((old >> 18) ^ old) >> 27);
    u32 rot = (u32)(old >> 59);
    return (x >> rot) | (x << ((32 - rot) & 31));
    }

void pcgSeed(u64 seed, u64 stream)
    {
    gState = 0;
    gInc = stream * 2 + 1;
    pcg();
    gState = gState + seed;
    pcg();
    }

// Order ids[lo, n) by key, largest first, a tie to the lower id (a
// selection sort), or by id alone when byId.
void refOrder(tensor<f32, 1> key, tensor<u32, 1> ids, u64 n, bool byId)
    {
    for (u64 i = 0; i < n; i++) : serial
        {
        u64 b = i;
        for (u64 j = i + 1; j < n; j++) : serial
            {
            bool first = byId ? ids[j] < ids[b] : key[j] > key[b] || (key[j] == key[b] && ids[j] < ids[b]);
            if (first)
                b = j;
            }
        f32 tk = key[i];
        key[i] = key[b];
        key[b] = tk;
        u32 ti = ids[i];
        ids[i] = ids[b];
        ids[b] = ti;
        }
    }

// The sampler's steps written out again: candidates, top-k, softmax in id
// order, top-p, the draw. Returns the token; *kept gets the kept count.
u64 refSample(tensor<f32, 1> logits, f32 temp, u64 topK, f32 topP, u64* kept, bool draw)
    {
    u64 n = logits.shape(0);
    if (!(temp > 0.0))
        {
        *kept = 1;
        return Inference.argmax(logits);
        }
    tensor<f32, 1> z = new tensor<f32, 1>(n);
    tensor<u32, 1> id = new tensor<u32, 1>(n);
    u64 m = 0;
    for (u64 i = 0; i < n; i++) : serial
        if (logits[i] == logits[i])
            {
            z[m] = logits[i] / temp;
            id[m] = (u32)i;
            m++;
            }
    if (topK > 0 && topK < m)
        {
        refOrder(z, id, m, false);
        m = topK;
        refOrder(z, id, m, true);
        }
    f32 mx = z[0];
    for (u64 i = 1; i < m; i++) : serial
        if (z[i] > mx)
            mx = z[i];
    f32 s = 0.0;
    for (u64 i = 0; i < m; i++) :goal(accuracy)
        {
        z[i] = Math.exp(z[i] - mx);
        s = s + z[i];
        }
    for (u64 i = 0; i < m; i++) : serial
        z[i] = z[i] / s;
    u64 keep = m;
    if (!(topP >= 1.0))
        {
        refOrder(z, id, m, false);
        keep = 1;
        if (topP > 0.0)
            {
            f32 c = 0.0;
            for (u64 i = 0; i < m; i++) : serial
                {
                c = c + z[i];
                keep = i + 1;
                if (c >= topP)
                    break;
                }
            }
        refOrder(z, id, keep, true);
        }
    *kept = keep;
    if (!draw)
        return 0;
    f32 u = (f32)(pcg() >> 8) * 0.000000059604644775390625;
    f32 total = 0.0;
    for (u64 i = 0; i < keep; i++) :goal(accuracy)
        total = total + z[i];
    f32 t = u * total;
    f32 c = 0.0;
    for (u64 i = 0; i < keep; i++) : serial
        {
        c = c + z[i];
        if (t < c)
            return (u64)id[i];
        }
    return (u64)id[keep - 1];
    }

// filter's kept count against the reference's, for one setting.
u64 kept(Sampler* s, tensor<f32, 1> l, f32 temp, u64 topK, f32 topP)
    {
    s.setTemperature(temp);
    s.setTopK(topK);
    s.setTopP(topP);
    u64 n = s.filter(l);
    u64 want = 0;
    refSample(l, temp, topK, topP, &want, false);
    if (n != want)
        Stdio.printf("  kept %u, the reference %u (t %.2f k %u p %.3f)\n", (u32)n, (u32)want, temp, (u32)topK, topP);
    return n;
    }

void sampling(void)
    {
    SeededRandom* r = SeededRandom.withSeed(42, 54);
    Stdio.printf("pcg32(42, 54):");
    for (u32 i = 0; i < 6; i++) : serial
        Stdio.printf(" %08x", r.nextU32());
    Stdio.printf("\n");

    // Probabilities 1/2, 1/4, 1/8, 1/8 (exact), at ids 3, 0, 1, 2: the
    // logits ln of them plus a constant, the last two a tie.
    tensor<f32, 1> l = new tensor<f32, 1>(4);
    l[3] = 3.0;
    l[0] = 3.0 - Math.ln(2.0);
    l[1] = 3.0 - Math.ln(4.0);
    l[2] = 3.0 - Math.ln(4.0);
    Sampler* s = Sampler.withSeed(7);
    s.setTopP(1.0);
    s.filter(l);
    Stdio.printf("order:");
    for (u64 i = 0; i < s.count(); i++) : serial
        Stdio.printf(" %u (%.4f)", (u32)s.candidate(i), s.probability(i));
    Stdio.printf("\n");
    f32 p0 = s.probability(0);
    u64 k0 = kept(s, l, 1.0, 0, 0.0);
    u64 k1 = kept(s, l, 1.0, 0, 0.3);
    u64 k2 = kept(s, l, 1.0, 0, p0);
    u64 k3 = kept(s, l, 1.0, 0, 0.5000001);
    u64 k4 = kept(s, l, 1.0, 0, 0.74);
    u64 k5 = kept(s, l, 1.0, 0, 0.75);
    u64 k6 = kept(s, l, 1.0, 0, 0.9);
    u64 k7 = kept(s, l, 1.0, 0, 1.0);
    Stdio.printf("top-p kept: 0 -> %u, 0.3 -> %u, 0.5 -> %u, 0.5000001 -> %u, 0.74 -> %u, 0.75 -> %u, 0.9 -> %u, 1 -> %u\n",
                 (u32)k0, (u32)k1, (u32)k2, (u32)k3, (u32)k4, (u32)k5, (u32)k6, (u32)k7);
    k0 = kept(s, l, 1.0, 1, 1.0);
    k1 = kept(s, l, 1.0, 3, 1.0);
    u64 last = s.candidate(2);  // the three kept, in id order: 0 1 3
    k2 = kept(s, l, 1.0, 9, 1.0);
    k3 = kept(s, l, 1.0, 3, 0.8);
    Stdio.printf("top-k kept: 1 -> %u, 3 -> %u (last id %u), 9 -> %u; k 3 p 0.8 -> %u\n", (u32)k0, (u32)k1, (u32)last, (u32)k2,
                 (u32)k3);

    // Temperature 0 is the argmax, ties to the lower id, NaN passed over,
    // and draws no number.
    tensor<f32, 1> a = new tensor<f32, 1>(6);
    a[0] = 0.0 / 0.0;
    a[1] = 1.0;
    a[2] = 5.0;
    a[3] = 2.0;
    a[4] = 5.0;
    a[5] = -1.0;
    Sampler* z = Sampler.withSeed(99);
    z.setTemperature(0.0);
    u64 t0 = z.sample(a);
    u32 next = z.random().nextU32();
    u32 fresh = SeededRandom.withSeed(99).nextU32();
    Stdio.printf("argmax %u, temperature 0 -> %u, no draw %d\n", (u32)Inference.argmax(a), (u32)t0, next == fresh ? 1 : 0);

    // A long run against the reference: 200 draws from a 1000-token
    // vocabulary under several settings, with ties among the logits.
    u64 vocab = 1000;
    tensor<f32, 1> big = new tensor<f32, 1>(vocab);
    for (u64 i = 0; i < vocab; i++) : serial
        big[i] = (f32)((i32)((i * 37) % 101)) * 0.05 + rnd() * 0.001 * (f32)(i % 3);
    f32 temps[4] = {1.0, 0.7, 1.3, 0.0};
    u64 ks[4] = {0, 40, 0, 5};
    f32 ps[4] = {1.0, 0.9, 0.5, 0.9};
    for (u32 c = 0; c < 4; c++) : serial
        {
        Sampler* sm = Sampler.withSeed(1234 + c);
        sm.setTemperature(temps[c]);
        sm.setTopK(ks[c]);
        sm.setTopP(ps[c]);
        pcgSeed(1234 + c, 0);
        u32 bad = 0;
        u64 sum = 0;
        for (u32 i = 0; i < 200; i++) : serial
            {
            u64 kk = 0;
            u64 want = refSample(big, temps[c], ks[c], ps[c], &kk, true);
            u64 got = sm.sample(big);
            if (got != want)
                bad++;
            sum = sum + got;
            }
        Stdio.printf("draws t %.1f k %u p %.1f: %u differ, kept %u, token sum %u\n", temps[c], (u32)ks[c], ps[c], bad,
                     (u32)sm.count(), (u32)sum);
        }
    }

i32 main(void)
    {
    gSeed = 12345;
    rms(1, 1);
    rms(3, 1);
    rms(1, 7);
    rms(5, 96);
    rms(64, 1024);
    softmax(1, 1);
    softmax(4, 1);
    softmax(3, 17);
    softmax(64, 1024);
    activations(3, 5);
    activations(64, 1024);
    rope(2, 3, 8, 8, 0);
    rope(3, 4, 16, 8, 5);
    rope(2, 1, 10, 4, 4095);
    rope(4, 5, 12, 0, 1);
    rope(32, 16, 128, 128, 100);
    rope(32, 16, 128, 64, 7);
    attention(2, 2, 1, 1, 4, true);
    attention(4, 4, 3, 5, 8, false);
    attention(4, 1, 3, 5, 8, true);
    attention(8, 1, 1, 9, 16, true);
    attention(8, 2, 6, 6, 16, true);
    attention(6, 2, 5, 7, 12, true);
    attention(3, 1, 2, 2, 5, false);
    attention(8, 1, 4, 10, 8, true);
    attention(8, 2, 16, 64, 32, true);
    attention(32, 8, 1, 300, 64, true);
    cache(4, 1, 3, 4, 8);
    cache(8, 2, 20, 3, 32);
    embedding(10, 4, 3);
    embedding(300, 256, 200);
    sampling();
    Stdio.printf("storages alive %d\n", (i32)TensorStorage.live());
    return 0;
    }
