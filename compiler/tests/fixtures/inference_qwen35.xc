// inference_qwen35.xc — Qwen35, the decoder of the Qwen3.5 architecture, on a
// small synthetic model: two gated DeltaNet layers and one attention layer,
// with weights made here from a fixed seed and written as a checkpoint
// (config.json in the multimodal layout, two safetensors shards and their
// index). Qwen35.load reads it back, and every check runs in both orders.
// With speed false, every position's logits are checked bit for bit against
// a plain scalar implementation of the same forward pass below, written from
// the architecture with the operations of Inference spelled out as loops
// (linear as the k-ordered chain). Then greedy decoding against the
// reference's argmax, reset() giving the same logits again, prefill() of a
// prompt (and of a block after a step, and of 20 positions) row for row
// against step(), logProb() and a batched logProbs() of padded prompts
// against the plain loop over the step() logits (and the batch leaving the
// model's position and state alone), all bit for bit. With speed true (the
// default), the reference's linear is the 64 lanes and blocks below 16
// tokens stay bit for bit; the 20-position prefill and the batch of 20
// tokens run the matrix kernel's order and must be within a bound.
// Files go in tmp/qwen35/ (ignored by git) and are overwritten on every run.
//xtc-na: xt6502, m68k, arm9 — a tensor value is wider than the 16 bytes xt6502 returns by value; on the ST the tiny model at -O0 runs past the simulator's two billion instructions; arm9 has no network, and Qwen35 loads its weights through Bundle's URL fetch
#import "Stdio.xc"
#import "Qwen35.xc"

// The model's sizes: rows of 96 cover linear's 64 lanes and a tail.
#define HID 96
#define INTER 80
#define VOCAB 61
#define HEADS 4
#define KVH 2
#define HD 16
#define RD 8
#define KH 2
#define VH 6
#define DK 8
#define DV 8
#define CW 4
#define KD (KH * DK)
#define VD (VH * DV)
#define CONV (2 * KD + VD)
#define THETA 10000.0
#define STEPS 12

u32 gSeed;
f32 EPS = 0.000001;

f32 rnd(void)
    {
    gSeed = gSeed * 1664525 + 1013904223;
    return (f32)(gSeed >> 8) / 16777216.0 - 0.5;
    }

bool same(f32 x, f32 y)
    {
    return *(u32*)&x == *(u32*)&y;
    }

// ── The checkpoint ───────────────────────────────────────────────────────

Map<String, Tensor>* gShard;
Map<String, String>* gIndex;
String* gPrefix;
String* gFile;

void put(u8* name, Tensor* t, bool top)
    {
    String* n = String.withCString(top ? "" : gPrefix.cString());
    n.appendCString(name);
    gShard.set(n, t);
    gIndex.set(n, gFile);
    }

tensor<bf16, 2> mat(u8* name, u64 rows, u64 cols, f32 k)
    {
    tensor<bf16, 2> t = new tensor<bf16, 2>(rows, cols);
    for (u64 i = 0; i < rows; i++) : serial
        for (u64 j = 0; j < cols; j++) : serial
            t[i, j] = (bf16)(rnd() * k);
    put(name, Tensor.of(t), false);
    return t;
    }

tensor<bf16, 1> vec(u8* name, u64 n, f32 base, f32 k)
    {
    tensor<bf16, 1> t = new tensor<bf16, 1>(n);
    for (u64 i = 0; i < n; i++) : serial
        t[i] = (bf16)(base + rnd() * k);
    put(name, Tensor.of(t), false);
    return t;
    }

u8* lname(u32 layer, u8* part)
    {
    String* s = String.withCString("layers.");
    s.append(String.withU64((u64)layer));
    s.appendCString(".");
    s.appendCString(part);
    return s.copyCString();
    }

// Each layer's weights, kept for the reference.
class W
    {
    bool full;
    tensor<bf16, 1> inNorm;
    tensor<bf16, 1> postNorm;
    tensor<bf16, 2> gate;
    tensor<bf16, 2> up;
    tensor<bf16, 2> down;
    tensor<bf16, 2> q;
    tensor<bf16, 2> k;
    tensor<bf16, 2> v;
    tensor<bf16, 2> o;
    tensor<bf16, 1> qn;
    tensor<bf16, 1> kn;
    tensor<bf16, 2> qkv;
    tensor<bf16, 2> z;
    tensor<bf16, 2> b;
    tensor<bf16, 2> a;
    tensor<bf16, 2> out;
    tensor<bf16, 3> conv;
    tensor<bf16, 1> alog;
    tensor<bf16, 1> dt;
    tensor<bf16, 1> norm;
    }

W* gL[3];
tensor<bf16, 2> gEmbed;
tensor<bf16, 2> gHead;
tensor<bf16, 1> gNorm;

void makeLayer(u32 i, bool full)
    {
    W* w = new W();
    w.full = full;
    w.inNorm = vec(lname(i, "input_layernorm.weight"), HID, 0.0, 0.4);
    w.postNorm = vec(lname(i, "post_attention_layernorm.weight"), HID, 0.0, 0.4);
    if (full)
        {
        w.q = mat(lname(i, "self_attn.q_proj.weight"), HEADS * HD * 2, HID, 0.4);
        w.k = mat(lname(i, "self_attn.k_proj.weight"), KVH * HD, HID, 0.4);
        w.v = mat(lname(i, "self_attn.v_proj.weight"), KVH * HD, HID, 0.4);
        w.o = mat(lname(i, "self_attn.o_proj.weight"), HID, HEADS * HD, 0.4);
        w.qn = vec(lname(i, "self_attn.q_norm.weight"), HD, 0.0, 0.4);
        w.kn = vec(lname(i, "self_attn.k_norm.weight"), HD, 0.0, 0.4);
        }
    else
        {
        w.qkv = mat(lname(i, "linear_attn.in_proj_qkv.weight"), CONV, HID, 0.4);
        w.z = mat(lname(i, "linear_attn.in_proj_z.weight"), VD, HID, 0.4);
        w.b = mat(lname(i, "linear_attn.in_proj_b.weight"), VH, HID, 0.4);
        w.a = mat(lname(i, "linear_attn.in_proj_a.weight"), VH, HID, 0.4);
        w.out = mat(lname(i, "linear_attn.out_proj.weight"), HID, VD, 0.4);
        w.conv = new tensor<bf16, 3>(CONV, 1, CW);
        for (u64 c = 0; c < CONV; c++) : serial
            for (u64 j = 0; j < CW; j++) : serial
                w.conv[c, 0, j] = (bf16)(rnd() * 1.2);
        put(lname(i, "linear_attn.conv1d.weight"), Tensor.of(w.conv), false);
        w.alog = vec(lname(i, "linear_attn.A_log"), VH, 0.0, 3.0);
        w.dt = vec(lname(i, "linear_attn.dt_bias"), VH, 0.0, 2.0);
        w.norm = vec(lname(i, "linear_attn.norm.weight"), DV, 1.0, 0.4);
        }
    w.gate = mat(lname(i, "mlp.gate_proj.weight"), INTER, HID, 0.4);
    w.up = mat(lname(i, "mlp.up_proj.weight"), INTER, HID, 0.4);
    w.down = mat(lname(i, "mlp.down_proj.weight"), HID, INTER, 0.4);
    gL[i] = w;
    }

u8* gConfig = "{\"architectures\":[\"Qwen3_5ForConditionalGeneration\"],\"model_type\":\"qwen3_5\",\n"
    "\"text_config\":{\"hidden_size\":96,\"intermediate_size\":80,\"num_hidden_layers\":3,\n"
    "\"num_attention_heads\":4,\"num_key_value_heads\":2,\"head_dim\":16,\"vocab_size\":61,\n"
    "\"linear_num_key_heads\":2,\"linear_num_value_heads\":6,\"linear_key_head_dim\":8,\n"
    "\"linear_value_head_dim\":8,\"linear_conv_kernel_dim\":4,\"rms_norm_eps\":1e-06,\n"
    "\"layer_types\":[\"linear_attention\",\"linear_attention\",\"full_attention\"],\n"
    "\"rope_parameters\":{\"rope_theta\":10000,\"partial_rotary_factor\":0.5,\"rope_type\":\"default\"}}}\n";

bool writeModel(void)
    {
    Files.createDirectory(String.withCString("tmp"));
    Files.createDirectory(String.withCString("tmp/qwen35"));
    gPrefix = String.withCString("model.language_model.");
    gIndex = new Map();
    gShard = new Map();
    gFile = String.withCString("model-00001-of-00002.safetensors");
    gEmbed = mat("embed_tokens.weight", VOCAB, HID, 2.0);
    makeLayer(0, false);
    makeLayer(1, false);
    try
        {
        Tensor.save(gShard, "tmp/qwen35/model-00001-of-00002.safetensors");
        gShard = new Map();
        gFile = String.withCString("model-00002-of-00002.safetensors");
        makeLayer(2, true);
        gNorm = vec("norm.weight", HID, 0.0, 0.4);
        gHead = new tensor<bf16, 2>(VOCAB, HID);
        for (u64 i = 0; i < VOCAB; i++) : serial
            for (u64 j = 0; j < HID; j++) : serial
                gHead[i, j] = (bf16)(rnd() * 0.5);
        put("lm_head.weight", Tensor.of(gHead), true);
        // An unused vision tensor, as the multimodal checkpoints have.
        put("model.visual.patch_embed.proj.weight", Tensor.of(new tensor<bf16, 2>(2, 2)), true);
        Tensor.save(gShard, "tmp/qwen35/model-00002-of-00002.safetensors");
        }
    catch (TensorError e)
        {
        Stdio.printf("save: %s\n", e.message().cString());
        return false;
        }
    String* idx = String.withCString("{\"metadata\":{},\"weight_map\":{");
    Array* ks = gIndex.allKeys();
    for (u64 i = 0; i < ks.count(); i++) : serial
        {
        String* k = (String*)ks.get(i);
        if (i > 0)
            idx.appendCString(",");
        idx.appendCString("\"");
        idx.append(k);
        idx.appendCString("\":\"");
        idx.append(gIndex.get(k));
        idx.appendCString("\"");
        }
    idx.appendCString("}}");
    return Files.writeText(String.withCString("tmp/qwen35/model.safetensors.index.json"), idx)
        && Files.writeText(String.withCString("tmp/qwen35/config.json"), String.withCString(gConfig));
    }

// ── The reference: the forward pass in scalar loops ──────────────────────

// out[n] = x times w^T, w [n, k]: the k-ordered chain (linear's order with
// speed false), or with gLanes linear's 64 lanes (its speed order below 16
// rows).
bool gLanes;

void rlin(f32* out, f32* x, tensor<bf16, 2> w)
    {
    u64 k = w.shape(1);
    f32 acc[64];
    for (u64 o = 0; o < w.shape(0); o++) : serial
        {
        f32 s = 0.0;
        if (gLanes)
            {
            for (u64 l = 0; l < 64; l++) : serial
                acc[l] = 0.0;
            for (u64 j = 0; j < k; j++) : serial
                acc[j % 64] = acc[j % 64] + x[j] * (f32)w[o, j];
            for (u64 l = 0; l < 64; l++) : serial
                s = s + acc[l];
            }
        else
            for (u64 j = 0; j < k; j++) : serial
                s = s + x[j] * (f32)w[o, j];
        out[o] = s;
        }
    }

// RMS norm of x[0..n) with weight w + add (1 for the norms stored as the
// offset from 1: the weight is widened, then 1 added, in f32).
void rrms(f32* out, f32* x, u64 n, tensor<bf16, 1> w, f32 add)
    {
    f32 ss = 0.0;
    for (u64 k = 0; k < n; k++) : serial
        ss = ss + x[k] * x[k];
    f32 r = 1.0 / Math.sqrt(ss / (f32)n + EPS);
    for (u64 k = 0; k < n; k++) : serial
        {
        f32 wk = (f32)w[k] + add;
        out[k] = x[k] * r * wk;
        }
    }

f32 rsilu(f32 x)
    {
    return x / (1.0 + Math.exp(-x));
    }

f32 rsigmoid(f32 x)
    {
    return 1.0 / (1.0 + Math.exp(-x));
    }

// The state the reference carries.
f32 gConv[2 * CONV * (CW - 1)];
f32 gS[2 * VH * DK * DV];
f32 gK[STEPS * KVH * HD];
f32 gV[STEPS * KVH * HD];
u64 gPos;

void rreset(void)
    {
    for (u64 i = 0; i < 2 * CONV * (CW - 1); i++) : serial
        gConv[i] = 0.0;
    for (u64 i = 0; i < 2 * VH * DK * DV; i++) : serial
        gS[i] = 0.0;
    gPos = 0;
    }

void rdelta(u32 li, f32* x, f32* y)
    {
    W* w = gL[li];
    f32 mixed[CONV];
    f32 z[VD];
    f32 b[VH];
    f32 a[VH];
    rlin(&mixed[0], x, w.qkv);
    rlin(&z[0], x, w.z);
    rlin(&b[0], x, w.b);
    rlin(&a[0], x, w.a);
    f32 c[CONV];
    for (u64 ch = 0; ch < CONV; ch++) : serial
        {
        f32* st = &gConv[(li * CONV + ch) * (CW - 1)];
        f32 acc = 0.0;
        for (u64 j = 0; j < CW - 1; j++) : serial
            acc = acc + st[j] * (f32)w.conv[ch, 0, j];
        acc = acc + mixed[ch] * (f32)w.conv[ch, 0, CW - 1];
        for (u64 j = 0; j + 1 < CW - 1; j++) : serial
            st[j] = st[j + 1];
        st[CW - 2] = mixed[ch];
        c[ch] = rsilu(acc);
        }
    // q and k: each head divided by its length, q then by sqrt(dk).
    f32 q[KD];
    f32 k[KD];
    for (u64 h = 0; h < KH; h++) : serial
        {
        f32 sq = 0.0;
        f32 sk = 0.0;
        for (u64 i = 0; i < DK; i++) : serial
            {
            f32 qi = c[h * DK + i];
            f32 ki = c[KD + h * DK + i];
            sq = sq + qi * qi;
            sk = sk + ki * ki;
            }
        f32 rq = 1.0 / Math.sqrt(sq + EPS);
        f32 rk = 1.0 / Math.sqrt(sk + EPS);
        for (u64 i = 0; i < DK; i++) : serial
            {
            f32 qn = c[h * DK + i] * rq;
            q[h * DK + i] = qn / Math.sqrt((f32)DK);
            k[h * DK + i] = c[KD + h * DK + i] * rk;
            }
        }
    f32 o[VD];
    for (u64 h = 0; h < VH; h++) : serial
        {
        u64 kq = h / (VH / KH);
        f32 t = a[h] + (f32)w.dt[h];
        f32 sp = t;
        if (t <= 20.0)
            sp = (f32)Math.ln(1.0 + Math.exp((f64)t));
        f32 decay = -Math.exp((f32)w.alog[h]);
        f32 g = decay * sp;
        f32 beta = rsigmoid(b[h]);
        f32 e = Math.exp(g);
        f32* S = &gS[(li * VH + h) * DK * DV];
        f32 kv[DV];
        for (u64 i = 0; i < DK * DV; i++) : serial
            S[i] = S[i] * e;
        for (u64 j = 0; j < DV; j++) : serial
            {
            f32 s = 0.0;
            for (u64 i = 0; i < DK; i++) : serial
                s = s + S[i * DV + j] * k[kq * DK + i];
            kv[j] = s;
            }
        f32 d[DV];
        for (u64 j = 0; j < DV; j++) : serial
            d[j] = (c[2 * KD + h * DV + j] - kv[j]) * beta;
        for (u64 i = 0; i < DK; i++) : serial
            for (u64 j = 0; j < DV; j++) : serial
                S[i * DV + j] = S[i * DV + j] + k[kq * DK + i] * d[j];
        for (u64 j = 0; j < DV; j++) : serial
            {
            f32 s = 0.0;
            for (u64 i = 0; i < DK; i++) : serial
                s = s + S[i * DV + j] * q[kq * DK + i];
            o[h * DV + j] = s;
            }
        // The gated norm over the head.
        f32 ss = 0.0;
        for (u64 j = 0; j < DV; j++) : serial
            ss = ss + o[h * DV + j] * o[h * DV + j];
        f32 r = 1.0 / Math.sqrt(ss / (f32)DV + EPS);
        for (u64 j = 0; j < DV; j++) : serial
            {
            f32 zz = z[h * DV + j];
            o[h * DV + j] = o[h * DV + j] * r * (f32)w.norm[j] * (zz / (1.0 + Math.exp(-zz)));
            }
        }
    rlin(y, &o[0], w.out);
    }

void rrope(f32* v, u64 pos)
    {
    for (u64 p = 0; p < RD / 2; p++) : serial
        {
        f32 inv = 1.0 / Math.pow((f32)THETA, (f32)(2 * p) / (f32)RD);
        f32 angle = (f32)(i32)pos * inv;
        f32 c = Math.cos(angle);
        f32 s = Math.sin(angle);
        f32 a = v[p];
        f32 b = v[p + RD / 2];
        v[p] = a * c - b * s;
        v[p + RD / 2] = a * s + b * c;
        }
    }

void rattn(f32* x, f32* y)
    {
    W* w = gL[2];
    f32 qg[HEADS * HD * 2];
    f32 kk[KVH * HD];
    f32 vv[KVH * HD];
    rlin(&qg[0], x, w.q);
    rlin(&kk[0], x, w.k);
    rlin(&vv[0], x, w.v);
    f32 q[HEADS * HD];
    for (u64 h = 0; h < HEADS; h++) : serial
        {
        rrms(&q[h * HD], &qg[h * 2 * HD], HD, w.qn, 1.0);
        rrope(&q[h * HD], gPos);
        }
    for (u64 h = 0; h < KVH; h++) : serial
        {
        rrms(&gK[(gPos * KVH + h) * HD], &kk[h * HD], HD, w.kn, 1.0);
        rrope(&gK[(gPos * KVH + h) * HD], gPos);
        for (u64 t = 0; t < HD; t++) : serial
            gV[(gPos * KVH + h) * HD + t] = vv[h * HD + t];
        }
    u64 n = gPos + 1;
    f32 scale = 1.0 / Math.sqrt((f32)HD);
    f32 o[HEADS * HD];
    f32 s[STEPS];
    for (u64 h = 0; h < HEADS; h++) : serial
        {
        u64 g = h / (HEADS / KVH);
        for (u64 j = 0; j < n; j++) : serial
            {
            f32 dot = 0.0;
            for (u64 t = 0; t < HD; t++) : serial
                dot = dot + q[h * HD + t] * gK[(j * KVH + g) * HD + t];
            s[j] = dot * scale;
            }
        f32 m = s[0];
        for (u64 j = 0; j < n; j++) : serial
            if (s[j] > m)
                m = s[j];
        f32 sum = 0.0;
        for (u64 j = 0; j < n; j++) : serial
            {
            s[j] = Math.exp(s[j] - m);
            sum = sum + s[j];
            }
        for (u64 j = 0; j < n; j++) : serial
            s[j] = s[j] / sum;
        for (u64 t = 0; t < HD; t++) : serial
            {
            f32 acc = 0.0;
            for (u64 j = 0; j < n; j++) : serial
                acc = acc + s[j] * gV[(j * KVH + g) * HD + t];
            o[h * HD + t] = acc * rsigmoid(qg[h * 2 * HD + HD + t]);
            }
        }
    rlin(y, &o[0], w.o);
    }

void rstep(u64 token, f32* logits)
    {
    f32 h[HID];
    f32 x[HID];
    f32 y[HID];
    for (u64 i = 0; i < HID; i++) : serial
        h[i] = (f32)gEmbed[token, i];
    for (u32 li = 0; li < 3; li++) : serial
        {
        W* w = gL[li];
        rrms(&x[0], &h[0], HID, w.inNorm, 1.0);
        if (w.full)
            rattn(&x[0], &y[0]);
        else
            rdelta(li, &x[0], &y[0]);
        for (u64 i = 0; i < HID; i++) : serial
            h[i] = h[i] + y[i];
        rrms(&x[0], &h[0], HID, w.postNorm, 1.0);
        f32 g[INTER];
        f32 u[INTER];
        rlin(&g[0], &x[0], w.gate);
        rlin(&u[0], &x[0], w.up);
        for (u64 i = 0; i < INTER; i++) : serial
            g[i] = g[i] / (1.0 + Math.exp(-g[i])) * u[i];
        rlin(&y[0], &g[0], w.down);
        for (u64 i = 0; i < HID; i++) : serial
            h[i] = h[i] + y[i];
        }
    gPos++;
    rrms(&x[0], &h[0], HID, gNorm, 1.0);
    rlin(logits, &x[0], gHead);
    }

u64 rargmax(f32* l)
    {
    u64 best = 0;
    for (u64 i = 1; i < VOCAB; i++) : serial
        if (l[i] > l[best])
            best = i;
    return best;
    }

// The conditional log-probability of token `id` under logits `l`, as the
// plain loop of logSoftmax computes it.
f32 rlogp(tensor<f32, 1> l, u64 id)
    {
    f32 m = l[0];
    for (u64 j = 1; j < VOCAB; j++) : serial
        if (l[j] > m)
            m = l[j];
    f32 sum = 0.0;
    for (u64 j = 0; j < VOCAB; j++) : serial
        sum = sum + Math.exp(l[j] - m);
    return (l[id] - m) - Math.ln(sum);
    }

u32 differ(tensor<f32, 1> a, f32* b)
    {
    u32 bad = 0;
    for (u64 i = 0; i < VOCAB; i++) : serial
        if (!same(a[i], b[i]))
            bad++;
    return bad;
    }


// With speed, a block of 16 tokens or more runs its products in the matrix
// kernel's order: its results must be within TOL of the sequential ones,
// relative to 1 + the value's magnitude. The two orders differ by a few
// units in 1e-5 on this model; a wrong product differs by whole units.
#define TOL 0.001
#define LONG 20
#define CAP 24

f32 absf(f32 v)
    {
    return v < 0.0 ? 0.0 - v : v;
    }

bool near(f32 got, f32 want)
    {
    return absf(got - want) <= TOL * (1.0 + absf(want));
    }

// Logits that miss: bits other than want's (`exact`), or else further than TOL.
u32 miss(f32 got, f32 want, bool exact)
    {
    if (exact)
        return same(got, want) ? 0 : 1;
    return near(got, want) ? 0 : 1;
    }

// Every check in one order: m.speed false (every result bit for bit, the
// reference in k-ordered chains) or true (the reference in 64 lanes, blocks
// below 16 tokens bit for bit, blocks of 16 or more within TOL).
void run(Qwen35* m, bool speed)
    {
    u8* tag = speed ? "speed" : "accuracy";
    m.speed = speed;
    m.reset();
    rreset();
    gLanes = speed;

    // Four prompt tokens, then greedy decoding, each position against the
    // reference.
    u64 prompt[4] = {7, 42, 3, 60};
    f32 want[VOCAB];
    u32 bad = 0;
    u32 ids = 0;
    u64 token = prompt[0];
    tensor<f32, 2> first = new tensor<f32, 2>(STEPS, VOCAB);
    for (u64 p = 0; p < STEPS; p++) : serial
        {
        tensor<f32, 1> l = m.step(token);
        rstep(token, &want[0]);
        bad = bad + differ(l, &want[0]);
        first[p, ..] = l;
        u64 next = Inference.argmax(l);
        if (next != rargmax(&want[0]))
            ids++;
        token = p + 1 < 4 ? prompt[p + 1] : next;
        }
    Stdio.printf("%s: %d positions: %u logits differ, %u greedy ids differ\n", tag, STEPS, bad, ids);

    // reset() and the same positions again: the same logits.
    m.reset();
    bad = 0;
    token = prompt[0];
    for (u64 p = 0; p < STEPS; p++) : serial
        {
        tensor<f32, 1> l = m.step(token);
        for (u64 i = 0; i < VOCAB; i++) : serial
            if (!same(l[i], first[p, i]))
                bad++;
        token = p + 1 < 4 ? prompt[p + 1] : Inference.argmax(l);
        }
    Stdio.printf("%s: after reset: %u logits differ, position %d\n", tag, bad, (i32)m.position());

    // prefill: a block of tokens in one pass, against step one at a time.
    u64 toks[8] = {7, 42, 3, 60, 9, 11, 4, 20};
    tensor<f32, 2> wantSeq = new tensor<f32, 2>(8, VOCAB);
    m.reset();
    for (u64 p = 0; p < 8; p++) : serial
        wantSeq[p, ..] = m.step(toks[p]);
    tensor<i32, 1> idsAll = new tensor<i32, 1>(8);
    for (u64 p = 0; p < 8; p++) : serial
        idsAll[p] = (i32)toks[p];
    m.reset();
    tensor<f32, 2> gotBlock = m.prefill(idsAll);
    u32 pbad = 0;
    for (u64 p = 0; p < 8; p++) : serial
        for (u64 i = 0; i < VOCAB; i++) : serial
            if (!same(gotBlock[p, i], wantSeq[p, i]))
                pbad++;
    Stdio.printf("%s: prefill 8 positions: %u logits differ, position %d\n", tag, pbad, (i32)m.position());
    // prefill continuing after a step.
    m.reset();
    m.step(toks[0]);
    tensor<i32, 1> rest = new tensor<i32, 1>(7);
    for (u64 p = 0; p < 7; p++) : serial
        rest[p] = (i32)toks[p + 1];
    tensor<f32, 2> gotRest = m.prefill(rest);
    u32 pbad2 = 0;
    for (u64 p = 0; p < 7; p++) : serial
        for (u64 i = 0; i < VOCAB; i++) : serial
            if (!same(gotRest[p, i], wantSeq[p + 1, i]))
                pbad2++;
    Stdio.printf("%s: prefill after a step: %u logits differ, position %d\n", tag, pbad2, (i32)m.position());
    // An empty prefill changes nothing.
    m.reset();
    tensor<i32, 1> none = new tensor<i32, 1>(0);
    tensor<f32, 2> noLogits = m.prefill(none);
    Stdio.printf("%s: prefill 0 positions: rows %d, vocabulary %d, position %d\n", tag, (i32)noLogits.shape(0), (i32)noLogits.shape(1), (i32)m.position());
    // A block of LONG tokens, past 16: bit for bit under accuracy, within
    // TOL with speed.
    tensor<i32, 1> idsLong = new tensor<i32, 1>(LONG);
    tensor<f32, 2> wantLong = new tensor<f32, 2>(LONG, VOCAB);
    m.reset();
    for (u64 p = 0; p < LONG; p++) : serial
        {
        idsLong[p] = (i32)((p * 13 + 7) % VOCAB);
        wantLong[p, ..] = m.step((u64)idsLong[p]);
        }
    m.reset();
    tensor<f32, 2> gotLong = m.prefill(idsLong);
    u32 lgbad = 0;
    for (u64 p = 0; p < LONG; p++) : serial
        for (u64 i = 0; i < VOCAB; i++) : serial
            lgbad = lgbad + miss(gotLong[p, i], wantLong[p, i], !speed);
    Stdio.printf("%s: prefill %d positions: %u logits %s, position %d\n", tag, LONG, lgbad, speed ? "outside the bound" : "differ", (i32)m.position());

    // Conditional log-probabilities: one prompt (8 tokens, bit for bit)
    // against the plain loop over the sequential logits, then a batch of five
    // (four with continuations, one empty row; 20 tokens in all) against
    // those and a single call, and the batch leaves the model's position and
    // state alone.
    f32 wantP3 = 0.0;
    for (u64 j = 3; j < 8; j++) : serial
        wantP3 = wantP3 + rlogp(wantSeq[j - 1, ..], toks[j]);
    f32 wantP5 = 0.0;
    for (u64 j = 5; j < 8; j++) : serial
        wantP5 = wantP5 + rlogp(wantSeq[j - 1, ..], toks[j]);
    f32 gotP3 = m.logProb(idsAll, 3);
    f32 gotP5 = m.logProb(idsAll, 5);
    Stdio.printf("%s: logProb prompt 3: %u differ, prompt 5: %u differ\n", tag, same(gotP3, wantP3) ? 0 : 1, same(gotP5, wantP5) ? 0 : 1);
    tensor<i32, 2> idsB = new tensor<i32, 2>(5, 8);
    for (u64 b = 0; b < 5; b++) : serial
        for (u64 s = 0; s < 8; s++) : serial
            idsB[b, s] = 999;
    for (u64 s = 0; s < 8; s++) : serial
        idsB[0, s] = (i32)toks[s];
    for (u64 s = 0; s < 5; s++) : serial
        idsB[1, s] = (i32)toks[s];
    for (u64 s = 0; s < 6; s++) : serial
        idsB[2, s] = (i32)toks[s];
    idsB[3, 0] = (i32)toks[0];
    tensor<i32, 1> lenB = new tensor<i32, 1>(5);
    lenB[0] = 8;
    lenB[1] = 5;
    lenB[2] = 6;
    lenB[3] = 1;
    lenB[4] = 0;
    tensor<i32, 1> prB = new tensor<i32, 1>(5);
    prB[0] = 3;
    prB[1] = 5;
    prB[2] = 1;
    prB[3] = 1;
    prB[4] = 0;
    m.reset();
    m.step(toks[0]);
    u64 posBefore = m.position();
    tensor<f32, 1> batchLP = m.logProbs(idsB, lenB, prB);
    f32 wantP1 = 0.0;
    for (u64 j = 1; j < 6; j++) : serial
        wantP1 = wantP1 + rlogp(wantSeq[j - 1, ..], toks[j]);
    u32 lbad = miss(batchLP[0], wantP3, !speed) + miss(batchLP[2], wantP1, !speed);
    if (!same(batchLP[1], 0.0))
        lbad++;
    if (!same(batchLP[3], 0.0))
        lbad++;
    if (!same(batchLP[4], 0.0))
        lbad++;
    tensor<i32, 1> six = new tensor<i32, 1>(6);
    for (u64 s = 0; s < 6; s++) : serial
        six[s] = (i32)toks[s];
    f32 gotP1 = m.logProb(six, 1);
    u32 oneBad = miss(batchLP[2], gotP1, !speed);
    u32 stBad = m.position() == posBefore ? 0 : 1;
    tensor<f32, 1> afterLP = m.step(toks[1]);
    for (u64 i = 0; i < VOCAB; i++) : serial
        if (!same(afterLP[i], wantSeq[1, i]))
            stBad++;
    Stdio.printf("%s: logProbs batch of 5: %u %s; single call: %u %s; state: %u differ\n", tag,
                 lbad, speed ? "outside the bound" : "differ", oneBad, speed ? "outside the bound" : "differ", stBad);
    }

i32 main(void)
    {
    gSeed = 2024;
    if (!writeModel())
        {
        Stdio.printf("the checkpoint could not be written\n");
        return 1;
        }
    Qwen35* m;
    try
        {
        m = Qwen35.load(String.withCString("tmp/qwen35"), CAP);
        }
    catch (TensorError e)
        {
        Stdio.printf("load: %s\n", e.message().cString());
        return 1;
        }
    Stdio.printf("loaded: %d layers, hidden %d, vocabulary %d, rotary %d of %d, speed %d\n", (i32)m.layerCount, (i32)m.hidden, (i32)m.vocab, (i32)m.rotaryDim, (i32)m.headDim, m.speed ? 1 : 0);
    run(m, false);
    run(m, true);
    return 0;
    }
