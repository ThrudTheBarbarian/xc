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
// for the next one; a prompt is fed with step() one token at a time. reset()
// forgets every position.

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
        tensor<f32, 2> qg = Inference.linear(x, L.qProj, true).view(heads, 2 * d);
        tensor<f32, 2> q = Inference.rmsNorm(qg[.., 0..d], L.qNorm, eps);
        tensor<f32, 2> k = Inference.rmsNorm(Inference.linear(x, L.kProj, true).view(kvHeads, d), L.kNorm, eps);
        tensor<f32, 2> v = Inference.linear(x, L.vProj, true).view(kvHeads, d);
        tensor<f32, 3> q3 = q.view(heads, 1, d);
        tensor<f32, 3> k3 = k.view(kvHeads, 1, d);
        Inference.ropeHalves(q3, _position, theta, rotaryDim);
        Inference.ropeHalves(k3, _position, theta, rotaryDim);
        L.cache.append(k3, v.view(kvHeads, 1, d));
        tensor<f32, 3> o = Inference.attention(q3, L.cache.keys(), L.cache.values(), true);
        tensor<f32, 2> gated = o.view(heads, d) * Inference.sigmoid(qg[.., d..2 * d]);
        return Inference.linear(gated.view(1, heads * d), L.oProj, true);
        }

    tensor<f32, 2> _deltaNet(_Qwen35Layer* L, tensor<f32, 2> x)
        {
        u64 kd = keyHeads * keyDim;
        u64 vd = valueHeads * valueDim;
        tensor<f32, 2> mixed = Inference.linear(x, L.qkvProj, true);
        tensor<f32, 2> z = Inference.linear(x, L.zProj, true);
        tensor<f32, 2> b = Inference.linear(x, L.bProj, true);
        tensor<f32, 2> a = Inference.linear(x, L.aProj, true);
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
        return Inference.linear(o.view(1, vd), L.outProj, true);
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
            tensor<f32, 2> act = Inference.swiglu(Inference.linear(x, L.gateProj, true), Inference.linear(x, L.upProj, true));
            h = h + Inference.linear(act, L.downProj, true);
            }
        _position++;
        tensor<f32, 2> logits = Inference.linear(Inference.rmsNorm(h, _norm, eps), _lmHead, true);
        return logits[0, ..];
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
