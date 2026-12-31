// xcc runtime library.
//
// Copyright (C) 2026 ThrudTheBarbarian@compile-xc.org
//
// This file is part of the xcc runtime library: the code that is combined
// with a program when xcc compiles it. It is free software; you can
// redistribute it and/or modify it under the terms of the GNU General Public
// License as published by the Free Software Foundation, either version 3 of
// the License, or (at your option) any later version.
//
// Under Section 7 of GPL version 3, you are granted additional permissions
// described in the GCC Runtime Library Exception, version 3.1, as published
// by the Free Software Foundation -- see COPYING.RUNTIME in this directory's
// parent.
//
// The effect of that exception is the point: a program compiled by xcc
// contains parts of this file, and the exception is what leaves that program
// under whatever licence its author chooses, including a proprietary one.
//
// This file is distributed in the hope that it will be useful, but WITHOUT
// ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or
// FITNESS FOR A PARTICULAR PURPOSE.

// Qwen35.xc — a decoder for the Qwen3.5 text architecture (Qwen3.5 and
// Qwen3.6/3.8 checkpoints, model_type qwen3_5), one token at a time.
// ===========================================================================
//
//     Qwen35* m = Qwen35.load(String.withCString("Qwen3.8-27B"), 4096);
//     tensor<f32, 1> logits = m.step(token);      // [vocab]; the next position
//     u64 next = Inference.argmax(logits);
//
// The layers come in two kinds, named by config.json's `layer_types`:
//
//   full_attention    grouped-query attention with a KV cache: q and k each
//                     normalised per head (RMS), rotary embedding on the
//                     first part of each head, and the output multiplied by
//                     sigmoid(gate), the gate coming from q_proj beside q
//   linear_attention  a gated DeltaNet: a short causal convolution over q, k
//                     and v (with its state), a recurrent state per value
//                     head updated by the delta rule, and an RMS norm gated
//                     by silu(z)
//
// and each is followed by a SwiGLU MLP. Every RMS norm but the gated one
// multiplies by 1 + weight (the checkpoint stores the offset from 1).
//
// load() reads config.json (its text_config when the checkpoint is the
// multimodal one) and maps the safetensors shards listed by
// model.safetensors.index.json, or model.safetensors. The large weights stay
// in the files as bf16 and are widened to f32 element by element as each
// product reads them (Inference.linear); the norms, the convolution weights
// and the decay parameters are copied to f32. Everything is computed in f32.
//
// withWeights() takes config.json's text and weights already loaded, and
// loadResources() fetches the same files as Bundle resources (installed,
// cached, else fetched from a base URL and kept): the way a page loads a
// model, as a page has no files.
// Vision weights and the multi-token prediction head are not read.
//
// step(token) runs one position through every layer and returns the logits
// for the next one; prefill(ids) runs a whole prompt as a matrix of tokens
// through every layer and returns the logits for every position.
// logProbs(ids, lengths, promptLengths) computes log p(continuation | prompt)
// for a batch of right-padded prompts in one batched pass without sampling,
// and logProb(ids, promptLength) does one. reset() forgets every position.
//
// `speed` picks the order of every product: true (the default) asks linear
// for its speed order, false for the k-ordered chains. With speed false,
// prefill and logProbs give, row for row, the same bits as step. With speed
// true they do on blocks of fewer than 16 tokens; from 16 tokens the
// products run in the matrix kernel's order, and the results are within its
// rounding of step's.

#import "Inference.xc"
#import "Tensor.xc"
#import "JSON.xc"
#import "Files.xc"
#import "Bundle.xc"

// One decoder layer: its weights, and the state it carries between
// positions (the KV cache, or the convolution's inputs and the recurrent
// state).
class _Qwen35Layer
    {
    bool full;
    tensor<f32, 1> inNorm;
    tensor<f32, 1> postNorm;
    tensor<bf16, 2> gateProj;
    tensor<bf16, 2> upProj;
    tensor<bf16, 2> downProj;

    // full_attention
    tensor<bf16, 2> qProj;
    tensor<bf16, 2> kProj;
    tensor<bf16, 2> vProj;
    tensor<bf16, 2> oProj;
    tensor<f32, 1> qNorm;
    tensor<f32, 1> kNorm;
    KVCache* cache;

    // linear_attention
    tensor<bf16, 2> qkvProj;
    tensor<bf16, 2> zProj;
    tensor<bf16, 2> bProj;
    tensor<bf16, 2> aProj;
    tensor<bf16, 2> outProj;
    tensor<f32, 2> convWeight;
    tensor<f32, 1> decay;
    tensor<f32, 1> dtBias;
    tensor<f32, 1> norm;
    tensor<f32, 2> convState;
    tensor<f32, 3> state;
    }

class Qwen35
    {
    u64 hidden;
    u64 layerCount;
    u64 heads;
    u64 kvHeads;
    u64 headDim;
    u64 rotaryDim;
    u64 intermediate;
    u64 vocab;
    u64 keyHeads;
    u64 valueHeads;
    u64 keyDim;
    u64 valueDim;
    u64 convWidth;
    f32 eps;
    f32 theta;
    u64 capacity;
    bool speed;         // linear's speed order (the default), else the k-ordered chains
    u64 _position;
    Array* _layers;
    Map<String, Tensor>* _w;
    Map* _cfg;          // config.json's (text) configuration, while loading
    String* _prefix;
    tensor<bf16, 2> _embed;
    tensor<bf16, 2> _lmHead;
    tensor<f32, 1> _norm;

    // ── Loading ──────────────────────────────────────────────────────────

    static void _fail(String* dir, String* what) throws
        {
        String* m = String.withCString("qwen35: ");
        m.append(dir);
        m.appendCString(": ");
        m.append(what);
        throw new TensorError(m);
        }

    static Object* _get(Map* m, u8* key)
        {
        return m.get(String.withCString(key));
        }

    static Number* _num(String* dir, Map* m, u8* key) throws
        {
        Object* o = Qwen35._get(m, key);
        if (o == (Object*)0 || !o.className().equals(String.withCString("Number")))
            {
            String* w = String.withCString("config.json has no number '");
            w.appendCString(key);
            w.appendCString("'");
            Qwen35._fail(dir, w);
            }
        return (Number*)o;
        }

    static u64 _u64(String* dir, Map* m, u8* key) throws
        {
        Number* n = Qwen35._num(dir, m, key);
        return n.asU64();
        }

    Tensor* _tensor(String* dir, String* name) throws
        {
        Tensor* t = _w.get(name);
        if (t == (Tensor*)0)
            {
            String* w = String.withCString("no tensor '");
            w.append(name);
            w.appendCString("'");
            Qwen35._fail(dir, w);
            }
        return t;
        }

    String* _name(u64 layer, u8* part)
        {
        String* s = String.withString(_prefix);
        s.appendCString("layers.");
        s.append(String.withU64(layer));
        s.appendCString(".");
        s.appendCString(part);
        return s;
        }

    // A matrix that stays in the file: bf16 [rows, cols].
    tensor<bf16, 2> _matrix(String* dir, String* name, u64 rows, u64 cols) throws
        {
        Tensor* t = _tensor(dir, name);
        if (!t.dtype().equals(String.withCString("BF16")) || t.rank() != 2 || t.shape(0) != rows || t.shape(1) != cols)
            {
            String* w = String.withCString("tensor '");
            w.append(name);
            w.appendCString("' is not BF16 [");
            w.append(String.withU64(rows));
            w.appendCString(", ");
            w.append(String.withU64(cols));
            w.appendCString("]");
            Qwen35._fail(dir, w);
            }
        return t.as<bf16, 2>();
        }

    // A vector copied to f32, from BF16 or F32, plus `add` (1 for the norms
    // stored as an offset from 1).
    tensor<f32, 1> _vector(String* dir, String* name, u64 n, f32 add) throws
        {
        Tensor* t = _tensor(dir, name);
        tensor<f32, 1> v = new tensor<f32, 1>(n);
        bool bf = t.dtype().equals(String.withCString("BF16"));
        bool f = t.dtype().equals(String.withCString("F32"));
        if ((!bf && !f) || t.count() != n || t.rank() < 1 || t.rank() > 3 || !t.isContiguous())
            {
            String* w = String.withCString("tensor '");
            w.append(name);
            w.appendCString("' is not BF16 or F32 with ");
            w.append(String.withU64(n));
            w.appendCString(" elements in rows");
            Qwen35._fail(dir, w);
            }
        // A vector, or a [channels, 1, width] convolution weight read whole.
        if (bf && t.rank() == 1)
            v[..] = t.as<bf16, 1>() + add;
        else if (bf && t.rank() == 2)
            v[..] = t.as<bf16, 2>().view(n) + add;
        else if (bf)
            v[..] = t.as<bf16, 3>().view(n) + add;
        else if (t.rank() == 1)
            v[..] = t.as<f32, 1>() + add;
        else if (t.rank() == 2)
            v[..] = t.as<f32, 2>().view(n) + add;
        else
            v[..] = t.as<f32, 3>().view(n) + add;
        return v;
        }

    static Qwen35* load(String* dir, u64 capacity) throws
        {
        String* cfgText = Files.readText(dir.appendingPathComponent(String.withCString("config.json")));
        if (cfgText == (String*)0)
            Qwen35._fail(dir, String.withCString("config.json cannot be read"));
        Qwen35* m = Qwen35._configured(dir, cfgText, capacity);

        // The shards: every file the index names, or the one file.
        m._w = new Map();
        String* idxText = Files.readText(dir.appendingPathComponent(String.withCString("model.safetensors.index.json")));
        if (idxText != (String*)0)
            {
            Array* files = Qwen35._shards(dir, idxText);
            for (u64 i = 0; i < files.count(); i++)
                Qwen35._merge(m._w, Tensor.load(dir.appendingPathComponent((String*)files.get(i))));
            }
        else
            m._w = Tensor.load(dir.appendingPathComponent(String.withCString("model.safetensors")));
        m._finish(dir);
        return m;
        }

    // A model from the text of its config.json and its weights already
    // loaded (Tensor.load of each shard, merged into one map): load() without
    // the files, for weights that came another way.
    static Qwen35* withWeights(String* config, Map<String, Tensor>* weights, u64 capacity) throws
        {
        String* where = String.withCString("(the weights given)");
        Qwen35* m = Qwen35._configured(where, config, capacity);
        m._w = weights;
        m._finish(where);
        return m;
        }

    // The same checkpoint as Bundle resources: config.json, then
    // model.safetensors.index.json and the shards it names (or
    // model.safetensors), each the bundle's installed resource, else its
    // cached copy, else fetched from baseUrl + "/" + its file name and kept
    // (Bundle.dataForResourceWithSourceUrl). The way to load a model in a
    // browser, where a page has no files; the same on every target. `done`
    // gets the model and null, or null and why not: where the answers come
    // (a fetch answers when its transport does), so the program waits for it
    // as it waits for a fetch.
    static void loadResources(Bundle* b, String* baseUrl, u64 capacity, block done void(Qwen35*, String*))
        {
        _Qwen35Fetch* f = new _Qwen35Fetch();
        f.bundle = b;
        f.base = baseUrl;
        f.capacity = capacity;
        f.done = done;
        f.weights = new Map();
        f.fetch(String.withCString("config.json"), (u32)0);
        }

    // The shard files an index's weight_map names, each once, in order.
    static Array* _shards(String* where, String* idxText) throws
        {
        Map* wm = (Map*)Qwen35._get((Map*)JSON.parse(idxText), "weight_map");
        if (wm == (Map*)0)
            Qwen35._fail(where, String.withCString("model.safetensors.index.json has no weight_map"));
        Map* seen = new Map();
        Array* files = new Array();
        Array* vals = wm.allValues();
        for (u64 i = 0; i < vals.count(); i++)
            {
            String* f = (String*)vals.get(i);
            if (seen.get(f) != (Object*)0)
                continue;
            seen.set(f, f);
            files.add(f);
            }
        return files;
        }

    static void _merge(Map<String, Tensor>* into, Map<String, Tensor>* part)
        {
        Array* ks = part.allKeys();
        for (u64 j = 0; j < ks.count(); j++)
            {
            String* k = (String*)ks.get(j);
            into.set(k, part.get(k));
            }
        }

    // config.json's text read into a model's sizes (its text_config when the
    // checkpoint is the multimodal one); the weights come after.
    static Qwen35* _configured(String* dir, String* cfgText, u64 capacity) throws
        {
        Map* cfg = (Map*)JSON.parse(cfgText);
        Object* tc = Qwen35._get(cfg, "text_config");
        if (tc != (Object*)0)
            cfg = (Map*)tc;
        Qwen35* m = new Qwen35();
        m.hidden = Qwen35._u64(dir, cfg, "hidden_size");
        m.layerCount = Qwen35._u64(dir, cfg, "num_hidden_layers");
        m.heads = Qwen35._u64(dir, cfg, "num_attention_heads");
        m.kvHeads = Qwen35._u64(dir, cfg, "num_key_value_heads");
        m.headDim = Qwen35._u64(dir, cfg, "head_dim");
        m.intermediate = Qwen35._u64(dir, cfg, "intermediate_size");
        m.vocab = Qwen35._u64(dir, cfg, "vocab_size");
        m.keyHeads = Qwen35._u64(dir, cfg, "linear_num_key_heads");
        m.valueHeads = Qwen35._u64(dir, cfg, "linear_num_value_heads");
        m.keyDim = Qwen35._u64(dir, cfg, "linear_key_head_dim");
        m.valueDim = Qwen35._u64(dir, cfg, "linear_value_head_dim");
        m.convWidth = Qwen35._u64(dir, cfg, "linear_conv_kernel_dim");
        m.eps = (f32)Qwen35._num(dir, cfg, "rms_norm_eps").asDouble();
        Map* rope = cfg;
        Object* rp = Qwen35._get(cfg, "rope_parameters");
        if (rp != (Object*)0)
            rope = (Map*)rp;
        m.theta = (f32)Qwen35._num(dir, rope, "rope_theta").asDouble();
        f64 partial = 1.0;
        if (Qwen35._get(rope, "partial_rotary_factor") != (Object*)0)
            partial = Qwen35._num(dir, rope, "partial_rotary_factor").asDouble();
        m.rotaryDim = (u64)((f64)m.headDim * partial);
        m.capacity = capacity;
        m.speed = true;
        if (m.kvHeads == 0 || m.heads % m.kvHeads != 0 || m.keyHeads == 0 || m.valueHeads % m.keyHeads != 0 || m.convWidth == 0)
            Qwen35._fail(dir, String.withCString("config.json's head counts do not divide"));
        m._cfg = cfg;
        return m;
        }

    // The weights in _w: the prefix they use, then every layer's.
    void _finish(String* dir) throws
        {
        _prefix = String.withCString("model.language_model.");
        if (_w.get(String.withCString("model.language_model.embed_tokens.weight")) == (Tensor*)0)
            _prefix = String.withCString("model.");
        _read(dir, _cfg);
        }

    void _read(String* dir, Map* cfg) throws
        {
        String* en = String.withString(_prefix);
        en.appendCString("embed_tokens.weight");
        _embed = _matrix(dir, en, vocab, hidden);
        if (_w.get(String.withCString("lm_head.weight")) != (Tensor*)0)
            _lmHead = _matrix(dir, String.withCString("lm_head.weight"), vocab, hidden);
        else
            _lmHead = _embed;
        String* nn = String.withString(_prefix);
        nn.appendCString("norm.weight");
        _norm = _vector(dir, nn, hidden, 1.0);
        Array* types = (Array*)Qwen35._get(cfg, "layer_types");
        if (types == (Array*)0 || types.count() != layerCount)
            Qwen35._fail(dir, String.withCString("config.json's layer_types does not name every layer"));
        _layers = new Array();
        u64 kd = keyHeads * keyDim;
        u64 vd = valueHeads * valueDim;
        u64 conv = 2 * kd + vd;
        for (u64 i = 0; i < layerCount; i++)
            {
            _Qwen35Layer* L = new _Qwen35Layer();
            String* kind = (String*)types.get(i);
            L.full = kind.equals(String.withCString("full_attention"));
            if (!L.full && !kind.equals(String.withCString("linear_attention")))
                Qwen35._fail(dir, String.withCString("a layer type is neither full_attention nor linear_attention"));
            L.inNorm = _vector(dir, _name(i, "input_layernorm.weight"), hidden, 1.0);
            L.postNorm = _vector(dir, _name(i, "post_attention_layernorm.weight"), hidden, 1.0);
            L.gateProj = _matrix(dir, _name(i, "mlp.gate_proj.weight"), intermediate, hidden);
            L.upProj = _matrix(dir, _name(i, "mlp.up_proj.weight"), intermediate, hidden);
            L.downProj = _matrix(dir, _name(i, "mlp.down_proj.weight"), hidden, intermediate);
            if (L.full)
                {
                L.qProj = _matrix(dir, _name(i, "self_attn.q_proj.weight"), heads * headDim * 2, hidden);
                L.kProj = _matrix(dir, _name(i, "self_attn.k_proj.weight"), kvHeads * headDim, hidden);
                L.vProj = _matrix(dir, _name(i, "self_attn.v_proj.weight"), kvHeads * headDim, hidden);
                L.oProj = _matrix(dir, _name(i, "self_attn.o_proj.weight"), hidden, heads * headDim);
                L.qNorm = _vector(dir, _name(i, "self_attn.q_norm.weight"), headDim, 1.0);
                L.kNorm = _vector(dir, _name(i, "self_attn.k_norm.weight"), headDim, 1.0);
                L.cache = KVCache.withCapacity(kvHeads, capacity, headDim);
                }
            else
                {
                L.qkvProj = _matrix(dir, _name(i, "linear_attn.in_proj_qkv.weight"), conv, hidden);
                L.zProj = _matrix(dir, _name(i, "linear_attn.in_proj_z.weight"), vd, hidden);
                L.bProj = _matrix(dir, _name(i, "linear_attn.in_proj_b.weight"), valueHeads, hidden);
                L.aProj = _matrix(dir, _name(i, "linear_attn.in_proj_a.weight"), valueHeads, hidden);
                L.outProj = _matrix(dir, _name(i, "linear_attn.out_proj.weight"), hidden, vd);
                tensor<f32, 1> cw = _vector(dir, _name(i, "linear_attn.conv1d.weight"), conv * convWidth, 0.0);
                L.convWeight = cw.view(conv, convWidth);
                // The decay rate -exp(A_log), as the layer computes it.
                tensor<f32, 1> alog = _vector(dir, _name(i, "linear_attn.A_log"), valueHeads, 0.0);
                L.decay = new tensor<f32, 1>(valueHeads);
                for (u64 h = 0; h < valueHeads; h++)
                    L.decay[h] = -Math.exp(alog[h]);
                L.dtBias = _vector(dir, _name(i, "linear_attn.dt_bias"), valueHeads, 0.0);
                L.norm = _vector(dir, _name(i, "linear_attn.norm.weight"), valueDim, 0.0);
                L.convState = new tensor<f32, 2>(conv, convWidth - 1);
                L.state = new tensor<f32, 3>(valueHeads, keyDim, valueDim);
                }
            _layers.add(L);
            }
        _position = 0;
        }

    // ── Decoding ─────────────────────────────────────────────────────────

    u64 position(void)
        {
        return _position;
        }

    // Forget every position: empty caches and zero states.
    void reset(void)
        {
        for (u64 i = 0; i < layerCount; i++)
            {
            _Qwen35Layer* L = (_Qwen35Layer*)_layers.get(i);
            if (L.full)
                L.cache.truncate(0);
            else
                {
                L.convState[.., ..] = 0.0;
                L.state[.., .., ..] = 0.0;
                }
            }
        _position = 0;
        }

    tensor<f32, 2> _attention(_Qwen35Layer* L, tensor<f32, 2> x)
        {
        u64 d = headDim;
        // q_proj gives each head its query and then its gate.
        tensor<f32, 2> qg = Inference.linear(x, L.qProj, speed).view(heads, 2 * d);
        tensor<f32, 2> q = Inference.rmsNorm(qg[.., 0..d], L.qNorm, eps);
        tensor<f32, 2> k = Inference.rmsNorm(Inference.linear(x, L.kProj, speed).view(kvHeads, d), L.kNorm, eps);
        tensor<f32, 2> v = Inference.linear(x, L.vProj, speed).view(kvHeads, d);
        tensor<f32, 3> q3 = q.view(heads, 1, d);
        tensor<f32, 3> k3 = k.view(kvHeads, 1, d);
        Inference.ropeHalves(q3, _position, theta, rotaryDim);
        Inference.ropeHalves(k3, _position, theta, rotaryDim);
        L.cache.append(k3, v.view(kvHeads, 1, d));
        tensor<f32, 3> o = Inference.attention(q3, L.cache.keys(), L.cache.values(), true);
        tensor<f32, 2> gated = o.view(heads, d) * Inference.sigmoid(qg[.., d..2 * d]);
        return Inference.linear(gated.view(1, heads * d), L.oProj, speed);
        }

    tensor<f32, 2> _deltaNet(_Qwen35Layer* L, tensor<f32, 2> x)
        {
        u64 kd = keyHeads * keyDim;
        u64 vd = valueHeads * valueDim;
        tensor<f32, 2> mixed = Inference.linear(x, L.qkvProj, speed);
        tensor<f32, 2> z = Inference.linear(x, L.zProj, speed);
        tensor<f32, 2> b = Inference.linear(x, L.bProj, speed);
        tensor<f32, 2> a = Inference.linear(x, L.aProj, speed);
        tensor<f32, 2> conv = Inference.silu(Inference.causalConv(mixed, L.convWeight, L.convState));
        tensor<f32, 1> c = conv[0, ..];
        tensor<f32, 2> q = Inference.l2Norm(c[0..kd].view(keyHeads, keyDim), 0.000001);
        q = q / Math.sqrt((f32)keyDim);
        tensor<f32, 2> k = Inference.l2Norm(c[kd..2 * kd].view(keyHeads, keyDim), 0.000001);
        tensor<f32, 2> v = c[2 * kd..2 * kd + vd].view(valueHeads, valueDim);
        tensor<f32, 2> beta = Inference.sigmoid(b);
        // g = -exp(A_log) * softplus(a + dt_bias); softplus(t) = t past 20.
        tensor<f32, 1> g = new tensor<f32, 1>(valueHeads);
        for (u64 h = 0; h < valueHeads; h++)
            {
            f32 t = a[0, h] + L.dtBias[h];
            f32 sp = t;
            if (t <= 20.0)
                sp = (f32)Math.ln(1.0 + Math.exp((f64)t));
            g[h] = L.decay[h] * sp;
            }
        tensor<f32, 2> o = Inference.deltaRule(q, k, v, g, beta[0, ..], L.state);
        o = Inference.rmsNormGated(o, L.norm, z.view(valueHeads, valueDim), eps);
        return Inference.linear(o.view(1, vd), L.outProj, speed);
        }

    // One position: the token's embedding through every layer, and the
    // logits [vocab] for the next position.
    tensor<f32, 1> step(u64 token)
        {
        tensor<i32, 1> ids = new tensor<i32, 1>(1);
        ids[0] = (i32)token;
        tensor<f32, 2> h = Inference.embedding(_embed, ids);
        for (u64 i = 0; i < layerCount; i++)
            {
            _Qwen35Layer* L = (_Qwen35Layer*)_layers.get(i);
            tensor<f32, 2> x = Inference.rmsNorm(h, L.inNorm, eps);
            tensor<f32, 2> y;
            if (L.full)
                y = _attention(L, x);
            else
                y = _deltaNet(L, x);
            h = h + y;
            x = Inference.rmsNorm(h, L.postNorm, eps);
            tensor<f32, 2> act = Inference.swiglu(Inference.linear(x, L.gateProj, speed), Inference.linear(x, L.upProj, speed));
            h = h + Inference.linear(act, L.downProj, speed);
            }
        _position++;
        tensor<f32, 2> logits = Inference.linear(Inference.rmsNorm(h, _norm, eps), _lmHead, speed);
        return logits[0, ..];
        }

    // A block of n positions through a full-attention layer: every position
    // of the block at once, appended to the layer's cache.
    tensor<f32, 2> _attentionBlock(_Qwen35Layer* L, tensor<f32, 2> x)
        {
        u64 n = x.shape(0);
        u64 d = headDim;
        tensor<f32, 2> qg = Inference.linear(x, L.qProj, speed);
        tensor<f32, 4> qg4 = qg.view(n, heads, 2, d);
        tensor<f32, 2> q = Inference.rmsNorm(qg4[.., .., 0, ..].reshape(n * heads, d), L.qNorm, eps);
        tensor<f32, 3> q3 = q.view(n, heads, d).permute(1, 0, 2);
        tensor<f32, 3> k3 = Inference.rmsNorm(Inference.linear(x, L.kProj, speed).view(n * kvHeads, d), L.kNorm, eps).view(n, kvHeads, d).permute(1, 0, 2);
        tensor<f32, 3> v3 = Inference.linear(x, L.vProj, speed).view(n, kvHeads, d).permute(1, 0, 2);
        Inference.ropeHalves(q3, _position, theta, rotaryDim);
        Inference.ropeHalves(k3, _position, theta, rotaryDim);
        L.cache.append(k3, v3);
        tensor<f32, 3> o = Inference.attention(q3, L.cache.keys(), L.cache.values(), true);
        // The gate in [n, heads, d], and the product in that layout, so the
        // rows go to o_proj without a copy.
        tensor<f32, 3> gate = Inference.sigmoid(qg4[.., .., 1, ..].reshape(n * heads, d)).view(n, heads, d);
        tensor<f32, 3> gated = o.permute(1, 0, 2) * gate;
        return Inference.linear(gated.reshape(n, heads * d), L.oProj, speed);
        }

    // A block of n positions through a linear-attention (DeltaNet) layer:
    // the convolution over the block with its state, then the delta rule
    // over the block with the recurrent state.
    tensor<f32, 2> _deltaNetBlock(_Qwen35Layer* L, tensor<f32, 2> x)
        {
        u64 n = x.shape(0);
        u64 kd = keyHeads * keyDim;
        u64 vd = valueHeads * valueDim;
        tensor<f32, 2> mixed = Inference.linear(x, L.qkvProj, speed);
        tensor<f32, 2> z = Inference.linear(x, L.zProj, speed);
        tensor<f32, 2> b = Inference.linear(x, L.bProj, speed);
        tensor<f32, 2> a = Inference.linear(x, L.aProj, speed);
        tensor<f32, 2> c = Inference.silu(Inference.causalConv(mixed, L.convWeight, L.convState));
        tensor<f32, 2> q = Inference.l2Norm(c[.., 0..kd].reshape(n * keyHeads, keyDim), 0.000001);
        q = q / Math.sqrt((f32)keyDim);
        tensor<f32, 2> k = Inference.l2Norm(c[.., kd..2 * kd].reshape(n * keyHeads, keyDim), 0.000001);
        tensor<f32, 2> v = c[.., 2 * kd..2 * kd + vd].reshape(n * valueHeads, valueDim);
        tensor<f32, 2> beta = Inference.sigmoid(b);
        tensor<f32, 2> g = new tensor<f32, 2>(n, valueHeads);
        for (u64 s = 0; s < n; s++)
            for (u64 hh = 0; hh < valueHeads; hh++)
                {
                f32 t = a[s, hh] + L.dtBias[hh];
                f32 sp = t;
                if (t <= 20.0)
                    sp = (f32)Math.ln(1.0 + Math.exp((f64)t));
                g[s, hh] = L.decay[hh] * sp;
                }
        tensor<f32, 3> o3 = Inference.deltaRule(q.view(n, keyHeads, keyDim), k.view(n, keyHeads, keyDim), v.view(n, valueHeads, valueDim), g, beta, L.state);
        tensor<f32, 2> o = Inference.rmsNormGated(o3.view(n * valueHeads, valueDim), L.norm, z.view(n * valueHeads, valueDim), eps);
        return Inference.linear(o.view(n, vd), L.outProj, speed);
        }

    // A whole prompt in one pass: the tokens at the next positions as a
    // matrix through every layer, continuing from the current position (the
    // KV caches and the DeltaNet states carry on, and position advances by
    // ids' length). Returns the logits [n, vocab], row i for the token after
    // ids[i]; row n - 1 is what step would return for the last token (the
    // same bits with speed false, or with speed true below 16 tokens).
    tensor<f32, 2> prefill(tensor<i32, 1> ids)
        {
        u64 n = ids.shape(0);
        if (n == 0)
            return new tensor<f32, 2>(0, vocab);
        tensor<f32, 2> h = Inference.embedding(_embed, ids);
        for (u64 i = 0; i < layerCount; i++)
            {
            _Qwen35Layer* L = (_Qwen35Layer*)_layers.get(i);
            tensor<f32, 2> x = Inference.rmsNorm(h, L.inNorm, eps);
            tensor<f32, 2> y;
            if (L.full)
                y = _attentionBlock(L, x);
            else
                y = _deltaNetBlock(L, x);
            h = h + y;
            x = Inference.rmsNorm(h, L.postNorm, eps);
            tensor<f32, 2> act = Inference.swiglu(Inference.linear(x, L.gateProj, speed), Inference.linear(x, L.upProj, speed));
            h = h + Inference.linear(act, L.downProj, speed);
            }
        _position = _position + n;
        return Inference.linear(Inference.rmsNorm(h, _norm, eps), _lmHead, speed);
        }

    // Conditional log-probabilities of continuations after prompts, for a
    // batch of right-padded sequences in one pass. ids is [batch, width];
    // lengths[b] is the tokens of row b (its first lengths[b] entries, the
    // rest ignored), promptLengths[b] how many of them are the prompt (0
    // when the row is empty, else at least 1 and at most lengths[b]). out[b]
    // is the sum, from +0.0 in token order, of the log-probability of each
    // continuation token ids[b, j] (j from promptLengths[b] to lengths[b] - 1)
    // given ids[b, 0..j-1]: Inference.logProb on the row's logits at position
    // j - 1. The pass starts each row at position 0 with state of its own,
    // and leaves the model's position and caches untouched. The tokens of all
    // the rows are laid out one row after the other, compact, so no padding
    // goes through the products; the padded forms of attention, causalConv
    // and deltaRule see the rows in their own places.
    tensor<f32, 1> logProbs(tensor<i32, 2> ids, tensor<i32, 1> lengths, tensor<i32, 1> promptLengths)
        {
        u8* op = "Qwen35.logProbs";
        u64 batch = ids.shape(0);
        u64 width = ids.shape(1);
        _xt_inf_dim(op, "lengths", "elements", lengths.shape(0), "ids", batch);
        _xt_inf_dim(op, "promptLengths", "elements", promptLengths.shape(0), "ids", batch);
        i32* lp = lengths.data();
        u64 lst = lengths.stride(0);
        i32* pl = promptLengths.data();
        u64 pst = promptLengths.stride(0);
        u64 count = 0;
        u64 total = 0;
        for (u64 b = 0; b < batch; b++)
            {
            i32 ln = lp[b * lst];
            i32 pn = pl[b * pst];
            if (ln < 0 || (u64)ln > width)
                _xt_inf_fail(op, "sequence ", b, " has ", (u64)ln, " positions, more than the ids give");
            if (pn < 0 || pn > ln || (ln > 0 && pn == 0))
                _xt_inf_fail(op, "the prompt length of sequence ", b, " is ", (u64)pn, " tokens, not between 1 and the sequence's length");
            count = count + (u64)(ln - pn);
            total = total + (u64)ln;
            }
        tensor<f32, 1> out = new tensor<f32, 1>(batch);
        out[..] = 0.0;
        if (batch == 0 || count == 0)
            return out;
        // The valid tokens, one row each, rows in sequence order.
        tensor<i32, 1> flat = new tensor<i32, 1>(total);
        tensor<i32, 1> pos = new tensor<i32, 1>(total);
        u64 r = 0;
        for (u64 b = 0; b < batch; b++)
            {
            u64 n = (u64)lp[b * lst];
            for (u64 s = 0; s < n; s++)
                {
                flat[r] = ids[b, s];
                pos[r] = (i32)s;
                r++;
                }
            }
        tensor<f32, 2> h = Inference.embedding(_embed, flat);
        for (u64 li = 0; li < layerCount; li++)
            {
            _Qwen35Layer* L = (_Qwen35Layer*)_layers.get(li);
            tensor<f32, 2> x = Inference.rmsNorm(h, L.inNorm, eps);
            tensor<f32, 2> y;
            if (L.full)
                {
                u64 d = headDim;
                tensor<f32, 2> qg = Inference.linear(x, L.qProj, speed);
                tensor<f32, 3> qg4 = qg.view(total, heads, 2 * d);
                tensor<f32, 2> qn = Inference.rmsNorm(qg4[.., .., 0..d].reshape(total * heads, d), L.qNorm, eps);
                tensor<f32, 3> q3 = qn.view(total, heads, d).permute(1, 0, 2);
                Inference.ropeHalves(q3, pos, theta, rotaryDim);
                tensor<f32, 2> kn = Inference.rmsNorm(Inference.linear(x, L.kProj, speed).view(total * kvHeads, d), L.kNorm, eps);
                tensor<f32, 3> k3 = kn.view(total, kvHeads, d).permute(1, 0, 2);
                Inference.ropeHalves(k3, pos, theta, rotaryDim);
                tensor<f32, 2> vflat = Inference.linear(x, L.vProj, speed);
                tensor<f32, 4> qp = new tensor<f32, 4>(batch, heads, width, d);
                tensor<f32, 4> kp = new tensor<f32, 4>(batch, kvHeads, d, width);
                tensor<f32, 4> vp = new tensor<f32, 4>(batch, kvHeads, width, d);
                f32* qpp = qp.data();
                u64 qs0 = qp.stride(0);
                u64 qs1 = qp.stride(1);
                u64 qs2 = qp.stride(2);
                u64 qs3 = qp.stride(3);
                f32* q3p = q3.data();
                u64 q3h = q3.stride(0);
                u64 q3r = q3.stride(1);
                u64 q3t = q3.stride(2);
                f32* kpp = kp.data();
                u64 ks0 = kp.stride(0);
                u64 ks1 = kp.stride(1);
                u64 ks2 = kp.stride(2);
                u64 ks3 = kp.stride(3);
                f32* k3p = k3.data();
                u64 k3h = k3.stride(0);
                u64 k3r = k3.stride(1);
                u64 k3t = k3.stride(2);
                f32* vpp = vp.data();
                u64 vs0 = vp.stride(0);
                u64 vs1 = vp.stride(1);
                u64 vs2 = vp.stride(2);
                u64 vs3 = vp.stride(3);
                f32* vfp = vflat.data();
                u64 vfr = vflat.stride(0);
                u64 vfc = vflat.stride(1);
                r = 0;
                for (u64 b = 0; b < batch; b++)
                    {
                    u64 n = (u64)lp[b * lst];
                    for (u64 s = 0; s < n; s++)
                        {
                        for (u64 hh = 0; hh < heads; hh++)
                            for (u64 t = 0; t < d; t++)
                                qpp[b * qs0 + hh * qs1 + s * qs2 + t * qs3] = q3p[hh * q3h + r * q3r + t * q3t];
                        for (u64 hh = 0; hh < kvHeads; hh++)
                            for (u64 t = 0; t < d; t++)
                                {
                                kpp[b * ks0 + hh * ks1 + t * ks2 + s * ks3] = k3p[hh * k3h + r * k3r + t * k3t];
                                vpp[b * vs0 + hh * vs1 + s * vs2 + t * vs3] = vfp[r * vfr + (hh * d + t) * vfc];
                                }
                        r++;
                        }
                    }
                tensor<f32, 4> o = Inference.attention(qp, kp.permute(0, 1, 3, 2), vp, lengths, true);
                tensor<f32, 3> oc = new tensor<f32, 3>(total, heads, d);
                f32* oo = o.data();
                u64 os0 = o.stride(0);
                u64 os1 = o.stride(1);
                u64 os2 = o.stride(2);
                u64 os3 = o.stride(3);
                f32* ocp = oc.data();
                u64 ocr = oc.stride(0);
                u64 och = oc.stride(1);
                u64 oct = oc.stride(2);
                r = 0;
                for (u64 b = 0; b < batch; b++)
                    {
                    u64 n = (u64)lp[b * lst];
                    for (u64 s = 0; s < n; s++)
                        {
                        for (u64 hh = 0; hh < heads; hh++)
                            for (u64 t = 0; t < d; t++)
                                ocp[r * ocr + hh * och + t * oct] = oo[b * os0 + hh * os1 + s * os2 + t * os3];
                        r++;
                        }
                    }
                tensor<f32, 2> gs = Inference.sigmoid(qg4[.., .., d..2 * d].reshape(total * heads, d));
                tensor<f32, 3> gate = gs.view(total, heads, d);
                tensor<f32, 3> gated = oc * gate;
                y = Inference.linear(gated.reshape(total, heads * d), L.oProj, speed);
                }
            else
                {
                u64 kd = keyHeads * keyDim;
                u64 vd = valueHeads * valueDim;
                u64 conv = 2 * kd + vd;
                tensor<f32, 2> mixed = Inference.linear(x, L.qkvProj, speed);
                tensor<f32, 2> z = Inference.linear(x, L.zProj, speed);
                tensor<f32, 2> bproj = Inference.linear(x, L.bProj, speed);
                tensor<f32, 2> aproj = Inference.linear(x, L.aProj, speed);
                tensor<f32, 3> mx = new tensor<f32, 3>(batch, width, conv);
                f32* mxp = mx.data();
                u64 mxs0 = mx.stride(0);
                u64 mxs1 = mx.stride(1);
                u64 mxs2 = mx.stride(2);
                f32* mixp = mixed.data();
                u64 mixr = mixed.stride(0);
                u64 mixc = mixed.stride(1);
                r = 0;
                for (u64 b = 0; b < batch; b++)
                    {
                    u64 n = (u64)lp[b * lst];
                    for (u64 s = 0; s < n; s++)
                        {
                        for (u64 c = 0; c < conv; c++)
                            mxp[b * mxs0 + s * mxs1 + c * mxs2] = mixp[r * mixr + c * mixc];
                        r++;
                        }
                    }
                tensor<f32, 3> cs = new tensor<f32, 3>(batch, conv, convWidth - 1);
                cs[.., .., ..] = 0.0;
                tensor<f32, 3> cv = Inference.causalConv(mx, L.convWeight, cs, lengths);
                tensor<f32, 2> c = new tensor<f32, 2>(total, conv);
                f32* cvp = cv.data();
                u64 cvs0 = cv.stride(0);
                u64 cvs1 = cv.stride(1);
                u64 cvs2 = cv.stride(2);
                f32* cp = c.data();
                u64 cr = c.stride(0);
                u64 cc = c.stride(1);
                r = 0;
                for (u64 b = 0; b < batch; b++)
                    {
                    u64 n = (u64)lp[b * lst];
                    for (u64 s = 0; s < n; s++)
                        {
                        for (u64 ch = 0; ch < conv; ch++)
                            cp[r * cr + ch * cc] = cvp[b * cvs0 + s * cvs1 + ch * cvs2];
                        r++;
                        }
                    }
                c = Inference.silu(c);
                tensor<f32, 2> qflat = Inference.l2Norm(c[.., 0..kd].reshape(total * keyHeads, keyDim), 0.000001);
                qflat = qflat / Math.sqrt((f32)keyDim);
                tensor<f32, 2> kflat = Inference.l2Norm(c[.., kd..2 * kd].reshape(total * keyHeads, keyDim), 0.000001);
                tensor<f32, 2> vflat = c[.., 2 * kd..2 * kd + vd].reshape(total * valueHeads, valueDim);
                tensor<f32, 2> beta = Inference.sigmoid(bproj);
                tensor<f32, 2> gf = new tensor<f32, 2>(total, valueHeads);
                for (u64 q = 0; q < total; q++)
                    for (u64 hh = 0; hh < valueHeads; hh++)
                        {
                        f32 t = aproj[q, hh] + L.dtBias[hh];
                        f32 sp = t;
                        if (t <= 20.0)
                            sp = (f32)Math.ln(1.0 + Math.exp((f64)t));
                        gf[q, hh] = L.decay[hh] * sp;
                        }
                tensor<f32, 4> qp = new tensor<f32, 4>(batch, width, keyHeads, keyDim);
                tensor<f32, 4> kp = new tensor<f32, 4>(batch, width, keyHeads, keyDim);
                tensor<f32, 4> vp = new tensor<f32, 4>(batch, width, valueHeads, valueDim);
                tensor<f32, 3> gp = new tensor<f32, 3>(batch, width, valueHeads);
                tensor<f32, 3> bp = new tensor<f32, 3>(batch, width, valueHeads);
                f32* qpp = qp.data();
                u64 qs0 = qp.stride(0);
                u64 qs1 = qp.stride(1);
                u64 qs2 = qp.stride(2);
                u64 qs3 = qp.stride(3);
                f32* kpp = kp.data();
                u64 ks0 = kp.stride(0);
                u64 ks1 = kp.stride(1);
                u64 ks2 = kp.stride(2);
                u64 ks3 = kp.stride(3);
                f32* vpp = vp.data();
                u64 vs0 = vp.stride(0);
                u64 vs1 = vp.stride(1);
                u64 vs2 = vp.stride(2);
                u64 vs3 = vp.stride(3);
                f32* qfp = qflat.data();
                u64 qfr = qflat.stride(0);
                u64 qfc = qflat.stride(1);
                f32* kfp = kflat.data();
                u64 kfr = kflat.stride(0);
                u64 kfc = kflat.stride(1);
                f32* vfp = vflat.data();
                u64 vfr = vflat.stride(0);
                u64 vfc = vflat.stride(1);
                f32* gpp = gp.data();
                u64 gs0 = gp.stride(0);
                u64 gs1 = gp.stride(1);
                u64 gs2 = gp.stride(2);
                f32* bpp = bp.data();
                u64 bs0 = bp.stride(0);
                u64 bs1 = bp.stride(1);
                u64 bs2 = bp.stride(2);
                f32* gfp = gf.data();
                u64 gfr = gf.stride(0);
                u64 gfc = gf.stride(1);
                f32* btp = beta.data();
                u64 btr = beta.stride(0);
                u64 btc = beta.stride(1);
                r = 0;
                for (u64 b = 0; b < batch; b++)
                    {
                    u64 n = (u64)lp[b * lst];
                    for (u64 s = 0; s < n; s++)
                        {
                        for (u64 hh = 0; hh < keyHeads; hh++)
                            for (u64 t = 0; t < keyDim; t++)
                                {
                                qpp[b * qs0 + s * qs1 + hh * qs2 + t * qs3] = qfp[(r * keyHeads + hh) * qfr + t * qfc];
                                kpp[b * ks0 + s * ks1 + hh * ks2 + t * ks3] = kfp[(r * keyHeads + hh) * kfr + t * kfc];
                                }
                        for (u64 hh = 0; hh < valueHeads; hh++)
                            {
                            for (u64 t = 0; t < valueDim; t++)
                                vpp[b * vs0 + s * vs1 + hh * vs2 + t * vs3] = vfp[(r * valueHeads + hh) * vfr + t * vfc];
                            gpp[b * gs0 + s * gs1 + hh * gs2] = gfp[r * gfr + hh * gfc];
                            bpp[b * bs0 + s * bs1 + hh * bs2] = btp[r * btr + hh * btc];
                            }
                        r++;
                        }
                    }
                tensor<f32, 4> st = new tensor<f32, 4>(batch, valueHeads, keyDim, valueDim);
                st[.., .., .., ..] = 0.0;
                tensor<f32, 4> o4 = Inference.deltaRule(qp, kp, vp, gp, bp, lengths, st);
                tensor<f32, 2> oc = new tensor<f32, 2>(total * valueHeads, valueDim);
                f32* oo = o4.data();
                u64 os0 = o4.stride(0);
                u64 os1 = o4.stride(1);
                u64 os2 = o4.stride(2);
                u64 os3 = o4.stride(3);
                f32* ocp = oc.data();
                u64 ocr = oc.stride(0);
                u64 occ = oc.stride(1);
                r = 0;
                for (u64 b = 0; b < batch; b++)
                    {
                    u64 n = (u64)lp[b * lst];
                    for (u64 s = 0; s < n; s++)
                        {
                        for (u64 hh = 0; hh < valueHeads; hh++)
                            for (u64 t = 0; t < valueDim; t++)
                                ocp[(r * valueHeads + hh) * ocr + t * occ] = oo[b * os0 + s * os1 + hh * os2 + t * os3];
                        r++;
                        }
                    }
                tensor<f32, 2> o = Inference.rmsNormGated(oc, L.norm, z.view(total * valueHeads, valueDim), eps);
                y = Inference.linear(o.view(total, vd), L.outProj, speed);
                }
            h = h + y;
            x = Inference.rmsNorm(h, L.postNorm, eps);
            tensor<f32, 2> act = Inference.swiglu(Inference.linear(x, L.gateProj, speed), Inference.linear(x, L.upProj, speed));
            h = h + Inference.linear(act, L.downProj, speed);
            }
        tensor<f32, 2> hn = Inference.rmsNorm(h, _norm, eps);
        tensor<f32, 2> pick = new tensor<f32, 2>(count, hidden);
        tensor<i32, 1> targ = new tensor<i32, 1>(count);
        u64 at = 0;
        u64 base = 0;
        for (u64 b = 0; b < batch; b++)
            {
            i32 ln = lp[b * lst];
            i32 pn = pl[b * pst];
            for (i32 j = pn; j < ln; j++)
                {
                u64 src = base + (u64)(j - 1);
                for (u64 k = 0; k < hidden; k++)
                    pick[at, k] = hn[src, k];
                targ[at] = ids[b, (u64)j];
                at++;
                }
            base = base + (u64)ln;
            }
        tensor<f32, 2> logits = Inference.linear(pick, _lmHead, speed);
        tensor<f32, 1> prob = Inference.logProb(logits, targ);
        at = 0;
        for (u64 b = 0; b < batch; b++)
            {
            i32 ln = lp[b * lst];
            i32 pn = pl[b * pst];
            f32 s = 0.0;
            for (i32 j = pn; j < ln; j++)
                {
                s = s + prob[at];
                at++;
                }
            out[b] = s;
            }
        return out;
        }

    // The conditional log-probability of ids[promptLength..] after
    // ids[0..promptLength), for one sequence, as logProbs with one row.
    f32 logProb(tensor<i32, 1> ids, u64 promptLength)
        {
        u64 n = ids.shape(0);
        if (promptLength > n)
            _xt_inf_fail("Qwen35.logProb", "the prompt has ", promptLength, " tokens, more than the sequence's ", n, "");
        tensor<i32, 2> ids2 = ids.view(1, n);
        tensor<i32, 1> lens = new tensor<i32, 1>(1);
        lens[0] = (i32)n;
        tensor<i32, 1> plen = new tensor<i32, 1>(1);
        plen[0] = (i32)promptLength;
        tensor<f32, 1> o = logProbs(ids2, lens, plen);
        return o[0];
        }
    }

// ═══════════════════════════════════════════════════════════════════════════
// _Qwen35Fetch — Qwen35.loadResources's files, one after another: config.json
// (stage 0), the index (1), then each shard (2 on). Each answer starts the
// next request; the last builds the model and calls `done`.
// ═══════════════════════════════════════════════════════════════════════════

class _Qwen35Fetch
    {
    Bundle* bundle;
    String* base;
    u64 capacity;
    block done void(Qwen35*, String*);
    String* config;
    Array* files;
    Map<String, Tensor>* weights;

    // The resource for `file` (name.ext): installed, cached, or fetched.
    void fetch(String* file, u32 stage)
        {
        u32 dot = (u32)0;
        u32 n = file.byteLength();
        u8* c = file.cString();
        for (u32 i = (u32)0; i < n; i = i + (u32)1)
            if (c[i] == (u8)'.')
                dot = i;
        String* name = String.withBytes(c, dot);
        String* ext = String.withBytes(c + dot + (u32)1, n - dot - (u32)1);
        String* url = base.appending(String.withCString("/")).appending(file);
        _Qwen35Fetch* f = self;
        bundle.dataForResourceWithSourceUrl(name, ext, url, block void(u32 status, Data* d) {
            f.answered(file, stage, status, d);
            });
        }

    void fail(String* file, String* what)
        {
        String* m = String.withCString("qwen35: ");
        m.append(base);
        m.appendCString("/");
        m.append(file);
        m.appendCString(": ");
        m.append(what);
        done((Qwen35*)0, m);
        }

    void answered(String* file, u32 stage, u32 status, Data* d)
        {
        // The index alone may be missing: the checkpoint is then one file.
        if (stage == (u32)1 && status == (u32)404)
            {
            files = new Array();
            files.add(String.withCString("model.safetensors"));
            fetch((String*)files.get(0), (u32)2);
            return;
            }
        if (status != (u32)200 || d == (Data*)0)
            {
            String* w = status == (u32)0 ? String.withCString("cannot be fetched")
                                         : String.withFormat("cannot be fetched (HTTP %u)", status);
            fail(file, w);
            return;
            }
        try
            {
            if (stage == (u32)0)
                {
                config = String.withBytes(d.bytes(), d.length());
                fetch(String.withCString("model.safetensors.index.json"), (u32)1);
                return;
                }
            if (stage == (u32)1)
                {
                files = Qwen35._shards(base, String.withBytes(d.bytes(), d.length()));
                if (files.count() == 0)
                    {
                    fail(file, String.withCString("the weight_map names no file"));
                    return;
                    }
                fetch((String*)files.get(0), (u32)2);
                return;
                }
            Qwen35._merge(weights, Tensor.load(d, file));
            u64 next = (u64)(stage - (u32)1);
            if (next < files.count())
                {
                fetch((String*)files.get(next), stage + (u32)1);
                return;
                }
            Qwen35* m = Qwen35.withWeights(config, weights, capacity);
            done(m, (String*)0);
            }
        catch (TensorError e)
            {
            done((Qwen35*)0, e.message());
            }
        catch (JSONError e)
            {
            fail(file, e.message());
            }
        }
    }
