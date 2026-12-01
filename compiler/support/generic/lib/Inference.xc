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

// Inference.xc — the operations a transformer's forward pass and its
// sampling are made of, on tensor<T, R> values.
// ===========================================================================
//
//     tensor<f32, 2> h = Inference.rmsNorm(x, w, 1e-5);
//     Inference.ropeHalves(q, pos, 10000.0, 128);
//     cache.append(k, v);
//     tensor<f32, 3> o = Inference.attention(q, cache.keys(), cache.values(), true);
//     u64 token = sampler.sample(logits);
//
// Class Inference holds the operations, as static functions:
//
//     rmsNorm             over the last axis, with an f32, f16 or bf16 weight
//     ropePairs           rotary embedding, pairs (2i, 2i + 1) (GPT-J)
//     ropeHalves          rotary embedding, pairs (i, i + d/2) (GPT-NeoX)
//     softmax             over the last axis, the row's largest subtracted
//     silu, swiglu        silu(x) = x / (1 + exp(-x)); swiglu(g, u) = silu(g) * u
//     attention           scaled dot-product attention, grouped-query, causal
//     embedding           rows of a table gathered by token id
//     argmax              the first index of the largest logit
//
// KVCache keeps the keys and values of past positions in two preallocated
// tensors and hands out views of the filled part. Sampler draws a token from
// logits under temperature, top-k and top-p, with a SeededRandom (PCG32), so
// a seed gives the same tokens on every machine.
//
// ── Exactness ──────────────────────────────────────────────────────────────
//
// Under the default goal (accuracy) every operation gives, bit for bit, what
// the plain f32 loop in its comment gives on the same machine: the same
// operations, each rounded on its own, in the same order. The element-wise
// parts are tensor expressions, so they run where those run (the CPU's
// threads or a GPU) with the same bits; the row reductions (rmsNorm's sums,
// softmax) and attention run on the CPU's threads, each sum in index order.
// Under `#goal speed` the compiler may reorder and fuse those loops.

#import "Math.xc"
#import "TensorStorage.xc"
#import "TensorPar.xc"

// ── Reports ────────────────────────────────────────────────────────────────

// A shape an operation cannot take: report and stop, as the tensor checks
// do. The detail reads t1, a, t2, b, t3.
void _xt_inf_fail(u8* op, u8* t1, u64 a, u8* t2, u64 b, u8* t3)
{
    _xt_tensor_put("\n=== xcc: tensor shapes that ");
    _xt_tensor_put(op);
    _xt_tensor_put(" cannot take ===\n  ");
    _xt_tensor_put(t1);
    _xt_tensor_putNum(a);
    _xt_tensor_put(t2);
    _xt_tensor_putNum(b);
    _xt_tensor_put(t3);
    _xt_tensor_put("\n");
    _xt_tensor_stop();
}

// Dimension `what` of `name` is `got` where `other` has `want`.
void _xt_inf_dim(u8* op, u8* name, u8* what, u64 got, u8* other, u64 want)
{
    if (got == want)
        return;
    _xt_tensor_put("\n=== xcc: tensor shapes that ");
    _xt_tensor_put(op);
    _xt_tensor_put(" cannot take ===\n  ");
    _xt_tensor_put(name);
    _xt_tensor_put(" has ");
    _xt_tensor_putNum(got);
    _xt_tensor_put(" ");
    _xt_tensor_put(what);
    _xt_tensor_put(", but ");
    _xt_tensor_put(other);
    _xt_tensor_put(" has ");
    _xt_tensor_putNum(want);
    _xt_tensor_put("\n");
    _xt_tensor_stop();
}

// ── Row kernels ────────────────────────────────────────────────────────────
//
// Each work item is one row, read and written through its own strides, so
// any view will do. The CPU's threads take rows; within a row the loops run
// in index order.

// rmsNorm's scale for each row: 1 / sqrt(sum of squares / n + eps).
class _InfRmsRows : ParChunk
    {
    f32* x;
    u64 xr;
    u64 xc;
    f32* r;
    u64 n;
    f32 eps;

    void run(void)
        {
        f32* x_ = x;
        f32* r_ = r;
        u64 xr_ = xr;
        u64 xc_ = xc;
        u64 n_ = n;
        f32 eps_ = eps;
        for (i64 row = lo; row < hi; row++)
            {
            f32* xrow = x_ + (u64)row * xr_;
            f32 ss = 0.0;
            for (u64 k = 0; k < n_; k++)
                {
                f32 v = xrow[k * xc_];
                ss = ss + v * v;
                }
            f32 mean = ss / (f32)n_;
            r_[row] = 1.0 / Math.sqrt(mean + eps_);
            }
        }
    ParChunk* copyChunk(void)
        {
        _InfRmsRows* c = new _InfRmsRows();
        c.x = x;
        c.xr = xr;
        c.xc = xc;
        c.r = r;
        c.n = n;
        c.eps = eps;
        return (ParChunk*)c;
        }
    u8* parName(void)
        {
        return "Inference.rmsNorm";
        }
    }

// The softmax of each row: its largest element, the exponentials of the
// differences and their sum, then each divided by the sum. dst may be src.
class _InfSoftmaxRows : ParChunk
    {
    f32* src;
    u64 sr;
    u64 sc;
    f32* dst;
    u64 dr;
    u64 dc;
    u64 n;

    void run(void)
        {
        f32* src_ = src;
        f32* dst_ = dst;
        u64 sr_ = sr;
        u64 sc_ = sc;
        u64 dr_ = dr;
        u64 dc_ = dc;
        u64 n_ = n;
        for (i64 row = lo; row < hi; row++)
            {
            f32* a = src_ + (u64)row * sr_;
            f32* b = dst_ + (u64)row * dr_;
            f32 m = a[0];
            for (u64 j = 1; j < n_; j++)
                {
                f32 v = a[j * sc_];
                if (v > m)
                    m = v;
                }
            f32 sum = 0.0;
            for (u64 j = 0; j < n_; j++)
                {
                f32 e = Math.exp(a[j * sc_] - m);
                b[j * dc_] = e;
                sum = sum + e;
                }
            for (u64 j = 0; j < n_; j++)
                b[j * dc_] = b[j * dc_] / sum;
            }
        }
    ParChunk* copyChunk(void)
        {
        _InfSoftmaxRows* c = new _InfSoftmaxRows();
        c.src = src;
        c.sr = sr;
        c.sc = sc;
        c.dst = dst;
        c.dr = dr;
        c.dc = dc;
        c.n = n;
        return (ParChunk*)c;
        }
    u8* parName(void)
        {
        return "Inference.softmax";
        }
    }

// Attention for each query position of each group of heads that share a kv
// head: the scores against every key the position sees, their softmax, and
// the values weighted by it. Each loop that sums keeps its order: a score
// accumulates over t, an output element over j. With keys whose j stride is
// 1 (a KVCache's), the score loop runs along j for each t; with values whose
// t stride is 1, the output loop runs along t for each j: both are
// element-wise updates the vectoriser can take.
class _InfAttnRows : ParChunk
    {
    f32* q;
    u64 qh;
    u64 qs;
    u64 qt;
    f32* k;
    u64 kh;
    u64 kj;
    u64 kt;
    f32* v;
    u64 vh;
    u64 vj;
    u64 vt;
    f32* o;
    u64 oh;
    u64 os;
    u64 ot;
    u64 seq;
    u64 kvLen;
    u64 d;
    u64 group;
    f32 scale;
    u32 causal;

    void run(void)
        {
        // The fields as locals, so the loops keep them in registers.
        f32* q_ = q;
        f32* k_ = k;
        f32* v_ = v;
        f32* o_ = o;
        u64 qh_ = qh;
        u64 qs_ = qs;
        u64 qt_ = qt;
        u64 kh_ = kh;
        u64 kj_ = kj;
        u64 kt_ = kt;
        u64 vh_ = vh;
        u64 vj_ = vj;
        u64 vt_ = vt;
        u64 oh_ = oh;
        u64 os_ = os;
        u64 ot_ = ot;
        u64 seq_ = seq;
        u64 n = kvLen;
        u64 d_ = d;
        u64 group_ = group;
        f32 scale_ = scale;
        bool causal_ = causal != 0;
        f32* sa = new f32[n * group_];
        f32* acca = new f32[d_ * group_];
        // An item is one query position of one kv head's group of heads:
        // the group's keys and values are read once for all its heads.
        for (i64 item = lo; item < hi; item++)
            {
            u64 g = (u64)item / seq_;
            u64 i = (u64)item % seq_;
            u64 lim = n;
            if (causal_)
                lim = n - seq_ + i + 1;
            f32* kg = k_ + g * kh_;
            f32* vg = v_ + g * vh_;
            for (u64 j = 0; j < lim * group_; j++)
                sa[j] = 0.0;
            if (kj_ == 1)
                {
                // Four steps of t at a time: each score still adds its
                // products in t order.
                u64 t = 0;
                for (; t + 4 <= d_; t = t + 4)
                    {
                    f32* k0 = kg + t * kt_;
                    f32* k1 = kg + (t + 1) * kt_;
                    f32* k2 = kg + (t + 2) * kt_;
                    f32* k3 = kg + (t + 3) * kt_;
                    // Two heads at a time share the loads of the keys.
                    u64 hh = 0;
                    for (; hh + 2 <= group_; hh = hh + 2)
                        {
                        f32* qa = q_ + ((g * group_ + hh) * qh_ + i * qs_);
                        f32* qb = qa + qh_;
                        f32* sx = sa + hh * lim;
                        f32* sy = sx + lim;
                        f32 a0 = qa[t * qt_];
                        f32 a1 = qa[(t + 1) * qt_];
                        f32 a2 = qa[(t + 2) * qt_];
                        f32 a3 = qa[(t + 3) * qt_];
                        f32 b0 = qb[t * qt_];
                        f32 b1 = qb[(t + 1) * qt_];
                        f32 b2 = qb[(t + 2) * qt_];
                        f32 b3 = qb[(t + 3) * qt_];
                        for (u64 j = 0; j < lim; j++)
                            {
                            f32 x0 = k0[j];
                            f32 x1 = k1[j];
                            f32 x2 = k2[j];
                            f32 x3 = k3[j];
                            f32 a = sx[j];
                            f32 b = sy[j];
                            a = a + a0 * x0;
                            b = b + b0 * x0;
                            a = a + a1 * x1;
                            b = b + b1 * x1;
                            a = a + a2 * x2;
                            b = b + b2 * x2;
                            a = a + a3 * x3;
                            b = b + b3 * x3;
                            sx[j] = a;
                            sy[j] = b;
                            }
                        }
                    if (hh < group_)
                        {
                        f32* qr = q_ + ((g * group_ + hh) * qh_ + i * qs_);
                        f32* s = sa + hh * lim;
                        f32 q0 = qr[t * qt_];
                        f32 q1 = qr[(t + 1) * qt_];
                        f32 q2 = qr[(t + 2) * qt_];
                        f32 q3 = qr[(t + 3) * qt_];
                        for (u64 j = 0; j < lim; j++)
                            {
                            f32 a = s[j];
                            a = a + q0 * k0[j];
                            a = a + q1 * k1[j];
                            a = a + q2 * k2[j];
                            a = a + q3 * k3[j];
                            s[j] = a;
                            }
                        }
                    }
                for (; t < d_; t++)
                    {
                    f32* kr = kg + t * kt_;
                    for (u64 hh = 0; hh < group_; hh++)
                        {
                        f32 qv = q_[(g * group_ + hh) * qh_ + i * qs_ + t * qt_];
                        f32* s = sa + hh * lim;
                        for (u64 j = 0; j < lim; j++)
                            s[j] = s[j] + qv * kr[j];
                        }
                    }
                }
            else
                {
                for (u64 j = 0; j < lim; j++)
                    {
                    f32* kr = kg + j * kj_;
                    for (u64 hh = 0; hh < group_; hh++)
                        {
                        f32* qr = q_ + ((g * group_ + hh) * qh_ + i * qs_);
                        f32 dot = 0.0;
                        for (u64 t = 0; t < d_; t++)
                            dot = dot + qr[t * qt_] * kr[t * kt_];
                        sa[hh * lim + j] = dot;
                        }
                    }
                }
            for (u64 hh = 0; hh < group_; hh++)
                {
                f32* s = sa + hh * lim;
                f32 m = s[0] * scale_;
                for (u64 j = 0; j < lim; j++)
                    {
                    f32 x = s[j] * scale_;
                    s[j] = x;
                    if (x > m)
                        m = x;
                    }
                f32 sum = 0.0;
                for (u64 j = 0; j < lim; j++)
                    {
                    f32 e = Math.exp(s[j] - m);
                    s[j] = e;
                    sum = sum + e;
                    }
                for (u64 j = 0; j < lim; j++)
                    s[j] = s[j] / sum;
                }
            for (u64 t = 0; t < d_ * group_; t++)
                acca[t] = 0.0;
            if (vt_ == 1)
                {
                // Four positions at a time: each output element still adds
                // its products in j order.
                u64 j = 0;
                for (; j + 4 <= lim; j = j + 4)
                    {
                    f32* v0 = vg + j * vj_;
                    f32* v1 = vg + (j + 1) * vj_;
                    f32* v2 = vg + (j + 2) * vj_;
                    f32* v3 = vg + (j + 3) * vj_;
                    u64 hh = 0;
                    for (; hh + 2 <= group_; hh = hh + 2)
                        {
                        f32* sx = sa + hh * lim;
                        f32* sy = sx + lim;
                        f32* ax = acca + hh * d_;
                        f32* ay = ax + d_;
                        f32 p0 = sx[j];
                        f32 p1 = sx[j + 1];
                        f32 p2 = sx[j + 2];
                        f32 p3 = sx[j + 3];
                        f32 r0 = sy[j];
                        f32 r1 = sy[j + 1];
                        f32 r2 = sy[j + 2];
                        f32 r3 = sy[j + 3];
                        for (u64 t = 0; t < d_; t++)
                            {
                            f32 x0 = v0[t];
                            f32 x1 = v1[t];
                            f32 x2 = v2[t];
                            f32 x3 = v3[t];
                            f32 a = ax[t];
                            f32 b = ay[t];
                            a = a + p0 * x0;
                            b = b + r0 * x0;
                            a = a + p1 * x1;
                            b = b + r1 * x1;
                            a = a + p2 * x2;
                            b = b + r2 * x2;
                            a = a + p3 * x3;
                            b = b + r3 * x3;
                            ax[t] = a;
                            ay[t] = b;
                            }
                        }
                    if (hh < group_)
                        {
                        f32* s = sa + hh * lim;
                        f32* acc = acca + hh * d_;
                        f32 p0 = s[j];
                        f32 p1 = s[j + 1];
                        f32 p2 = s[j + 2];
                        f32 p3 = s[j + 3];
                        for (u64 t = 0; t < d_; t++)
                            {
                            f32 a = acc[t];
                            a = a + p0 * v0[t];
                            a = a + p1 * v1[t];
                            a = a + p2 * v2[t];
                            a = a + p3 * v3[t];
                            acc[t] = a;
                            }
                        }
                    }
                for (; j < lim; j++)
                    {
                    f32* vr = vg + j * vj_;
                    for (u64 hh = 0; hh < group_; hh++)
                        {
                        f32 p = sa[hh * lim + j];
                        f32* acc = acca + hh * d_;
                        for (u64 t = 0; t < d_; t++)
                            acc[t] = acc[t] + p * vr[t];
                        }
                    }
                }
            else
                {
                for (u64 j = 0; j < lim; j++)
                    {
                    f32* vr = vg + j * vj_;
                    for (u64 hh = 0; hh < group_; hh++)
                        {
                        f32 p = sa[hh * lim + j];
                        f32* acc = acca + hh * d_;
                        for (u64 t = 0; t < d_; t++)
                            acc[t] = acc[t] + p * vr[t * vt_];
                        }
                    }
                }
            for (u64 hh = 0; hh < group_; hh++)
                {
                f32* acc = acca + hh * d_;
                f32* orow = o_ + ((g * group_ + hh) * oh_ + i * os_);
                for (u64 t = 0; t < d_; t++)
                    orow[t * ot_] = acc[t];
                }
            }
        delete sa;
        delete acca;
        }
    ParChunk* copyChunk(void)
        {
        _InfAttnRows* c = new _InfAttnRows();
        c.q = q;
        c.qh = qh;
        c.qs = qs;
        c.qt = qt;
        c.k = k;
        c.kh = kh;
        c.kj = kj;
        c.kt = kt;
        c.v = v;
        c.vh = vh;
        c.vj = vj;
        c.vt = vt;
        c.o = o;
        c.oh = oh;
        c.os = os;
        c.ot = ot;
        c.seq = seq;
        c.kvLen = kvLen;
        c.d = d;
        c.group = group;
        c.scale = scale;
        c.causal = causal;
        return (ParChunk*)c;
        }
    u8* parName(void)
        {
        return "Inference.attention";
        }
    }

// ── The operations ─────────────────────────────────────────────────────────

class Inference
    {
    // ── rmsNorm ──────────────────────────────────────────────────────────
    //
    // Each row of x [rows, n], divided by its root mean square and
    // multiplied by weight [n]:
    //
    //     f32 ss = 0.0;
    //     for (k = 0; k < n; k++) ss = ss + x[i, k] * x[i, k];
    //     f32 r = 1.0 / Math.sqrt(ss / (f32)n + eps);
    //     for (k = 0; k < n; k++) out[i, k] = x[i, k] * r * (f32)weight[k];
    //
    // An f16 or bf16 weight is widened to f32 exactly. `out` may be x.
    static tensor<f32, 2> _rmsScale(tensor<f32, 2> out, tensor<f32, 2> x, u64 wn, f32 eps)
        {
        u64 rows = x.shape(0);
        u64 n = x.shape(1);
        _xt_inf_dim("Inference.rmsNorm", "weight", "elements", wn, "a row of x", n);
        _xt_inf_dim("Inference.rmsNorm", "out", "rows", out.shape(0), "x", rows);
        _xt_inf_dim("Inference.rmsNorm", "a row of out", "elements", out.shape(1), "a row of x", n);
        tensor<f32, 2> r = new tensor<f32, 2>(rows, 1);
        if (n == 0)
            return r;
        _InfRmsRows* c = new _InfRmsRows();
        c.x = x.data();
        c.xr = x.stride(0);
        c.xc = x.stride(1);
        c.r = r.data();
        c.n = n;
        c.eps = eps;
        _xt_tensor_run((ParChunk*)c, (i64)rows, rows * n, false);
        return r;
        }

    static void rmsNorm(tensor<f32, 2> out, tensor<f32, 2> x, tensor<f32, 1> weight, f32 eps)
        {
        tensor<f32, 2> r = Inference._rmsScale(out, x, weight.shape(0), eps);
        out[.., ..] = x * r * weight;
        }
    static void rmsNorm(tensor<f32, 2> out, tensor<f32, 2> x, tensor<f16, 1> weight, f32 eps)
        {
        tensor<f32, 2> r = Inference._rmsScale(out, x, weight.shape(0), eps);
        out[.., ..] = x * r * weight;
        }
    static void rmsNorm(tensor<f32, 2> out, tensor<f32, 2> x, tensor<bf16, 1> weight, f32 eps)
        {
        tensor<f32, 2> r = Inference._rmsScale(out, x, weight.shape(0), eps);
        out[.., ..] = x * r * weight;
        }
    static tensor<f32, 2> rmsNorm(tensor<f32, 2> x, tensor<f32, 1> weight, f32 eps)
        {
        tensor<f32, 2> out = new tensor<f32, 2>(x.shape(0), x.shape(1));
        Inference.rmsNorm(out, x, weight, eps);
        return out;
        }
    static tensor<f32, 2> rmsNorm(tensor<f32, 2> x, tensor<f16, 1> weight, f32 eps)
        {
        tensor<f32, 2> out = new tensor<f32, 2>(x.shape(0), x.shape(1));
        Inference.rmsNorm(out, x, weight, eps);
        return out;
        }
    static tensor<f32, 2> rmsNorm(tensor<f32, 2> x, tensor<bf16, 1> weight, f32 eps)
        {
        tensor<f32, 2> out = new tensor<f32, 2>(x.shape(0), x.shape(1));
        Inference.rmsNorm(out, x, weight, eps);
        return out;
        }

    // ── softmax ──────────────────────────────────────────────────────────
    //
    // Each row of x [rows, n]:
    //
    //     f32 m = x[i, 0];
    //     for (j = 1; j < n; j++) if (x[i, j] > m) m = x[i, j];
    //     f32 s = 0.0;
    //     for (j = 0; j < n; j++) { e[j] = Math.exp(x[i, j] - m); s = s + e[j]; }
    //     for (j = 0; j < n; j++) out[i, j] = e[j] / s;
    //
    // `out` may be x.
    static void softmax(tensor<f32, 2> out, tensor<f32, 2> x)
        {
        u64 rows = x.shape(0);
        u64 n = x.shape(1);
        _xt_inf_dim("Inference.softmax", "out", "rows", out.shape(0), "x", rows);
        _xt_inf_dim("Inference.softmax", "a row of out", "elements", out.shape(1), "a row of x", n);
        if (n == 0)
            return;
        _InfSoftmaxRows* c = new _InfSoftmaxRows();
        c.src = x.data();
        c.sr = x.stride(0);
        c.sc = x.stride(1);
        c.dst = out.data();
        c.dr = out.stride(0);
        c.dc = out.stride(1);
        c.n = n;
        _xt_tensor_run((ParChunk*)c, (i64)rows, rows * n, false);
        }
    static tensor<f32, 2> softmax(tensor<f32, 2> x)
        {
        tensor<f32, 2> out = new tensor<f32, 2>(x.shape(0), x.shape(1));
        Inference.softmax(out, x);
        return out;
        }

    // ── silu and swiglu ──────────────────────────────────────────────────
    //
    //     silu:   out[i] = x[i] / (1.0 + Math.exp(-x[i]))
    //     swiglu: out[i] = gate[i] / (1.0 + Math.exp(-gate[i])) * up[i]
    //
    // Tensor expressions, so under accuracy they stay on the CPU (Math.exp).
    static tensor<f32, 2> silu(tensor<f32, 2> x)
        {
        return x / (1.0 + Math.exp(-x));
        }
    static void silu(tensor<f32, 2> out, tensor<f32, 2> x)
        {
        out[.., ..] = x / (1.0 + Math.exp(-x));
        }
    static tensor<f32, 2> swiglu(tensor<f32, 2> gate, tensor<f32, 2> up)
        {
        return gate / (1.0 + Math.exp(-gate)) * up;
        }
    static void swiglu(tensor<f32, 2> out, tensor<f32, 2> gate, tensor<f32, 2> up)
        {
        out[.., ..] = gate / (1.0 + Math.exp(-gate)) * up;
        }

    // ── Rotary position embedding ────────────────────────────────────────
    //
    // x [heads, seq, d], rotated in place in its first `rotaryDim` elements
    // of each row (the rest are left), position positions[i] for row i. Pair
    // p (0 <= p < rotaryDim / 2) turns by the angle
    //
    //     f32 inv = 1.0 / Math.pow(theta, (f32)(2 * p) / (f32)rotaryDim);
    //     f32 angle = (f32)positions[i] * inv;
    //     f32 c = Math.cos(angle), s = Math.sin(angle);
    //
    // and with a, b the pair's elements, a' = a * c - b * s and
    // b' = a * s + b * c. ropePairs pairs elements 2p and 2p + 1 (GPT-J,
    // the original LLaMA); ropeHalves pairs p and p + rotaryDim / 2
    // (GPT-NeoX, Hugging Face LLaMA). rotaryDim is even and at most d. The
    // angles are computed on the CPU; the rotation is a tensor expression.
    static void _ropeTables(tensor<i32, 1> positions, f32 theta, u64 rotaryDim, tensor<f32, 2> c, tensor<f32, 2> s)
        {
        u64 seq = positions.shape(0);
        u64 half = rotaryDim / 2;
        for (u64 p = 0; p < half; p++)
            {
            f32 inv = 1.0 / Math.pow(theta, (f32)(2 * p) / (f32)rotaryDim);
            for (u64 i = 0; i < seq; i++)
                {
                f32 angle = (f32)positions[i] * inv;
                c[i, p] = Math.cos(angle);
                s[i, p] = Math.sin(angle);
                }
            }
        }

    static void _ropeCheck(u8* op, tensor<f32, 3> x, tensor<i32, 1> positions, u64 rotaryDim)
        {
        if (rotaryDim % 2 != 0 || rotaryDim > x.shape(2))
            _xt_inf_fail(op, "the rotary dimension is ", rotaryDim, "; it must be even and at most a row's ", x.shape(2), " elements");
        _xt_inf_dim(op, "positions", "elements", positions.shape(0), "x's dimension 1", x.shape(1));
        }

    static void ropePairs(tensor<f32, 3> x, tensor<i32, 1> positions, f32 theta, u64 rotaryDim)
        {
        Inference._ropeCheck("Inference.ropePairs", x, positions, rotaryDim);
        u64 half = rotaryDim / 2;
        if (half == 0)
            return;
        tensor<f32, 2> c = new tensor<f32, 2>(x.shape(1), half);
        tensor<f32, 2> s = new tensor<f32, 2>(x.shape(1), half);
        Inference._ropeTables(positions, theta, rotaryDim, c, s);
        tensor<f32, 4> xv = x[.., .., 0..rotaryDim].view(x.shape(0), x.shape(1), half, 2);
        tensor<f32, 3> xa = xv[.., .., .., 0];
        tensor<f32, 3> xb = xv[.., .., .., 1];
        tensor<f32, 3> na = xa * c - xb * s;
        tensor<f32, 3> nb = xa * s + xb * c;
        xa[.., .., ..] = na;
        xb[.., .., ..] = nb;
        }
    static void ropeHalves(tensor<f32, 3> x, tensor<i32, 1> positions, f32 theta, u64 rotaryDim)
        {
        Inference._ropeCheck("Inference.ropeHalves", x, positions, rotaryDim);
        u64 half = rotaryDim / 2;
        if (half == 0)
            return;
        tensor<f32, 2> c = new tensor<f32, 2>(x.shape(1), half);
        tensor<f32, 2> s = new tensor<f32, 2>(x.shape(1), half);
        Inference._ropeTables(positions, theta, rotaryDim, c, s);
        tensor<f32, 3> xa = x[.., .., 0..half];
        tensor<f32, 3> xb = x[.., .., half..rotaryDim];
        tensor<f32, 3> na = xa * c - xb * s;
        tensor<f32, 3> nb = xa * s + xb * c;
        xa[.., .., ..] = na;
        xb[.., .., ..] = nb;
        }
    // Positions start, start + 1, …, one for each row.
    static tensor<i32, 1> positions(u64 start, u64 count)
        {
        tensor<i32, 1> p = new tensor<i32, 1>(count);
        for (u64 i = 0; i < count; i++)
            p[i] = (i32)(start + i);
        return p;
        }
    static void ropePairs(tensor<f32, 3> x, u64 start, f32 theta, u64 rotaryDim)
        {
        Inference.ropePairs(x, Inference.positions(start, x.shape(1)), theta, rotaryDim);
        }
    static void ropeHalves(tensor<f32, 3> x, u64 start, f32 theta, u64 rotaryDim)
        {
        Inference.ropeHalves(x, Inference.positions(start, x.shape(1)), theta, rotaryDim);
        }

    // ── Attention ────────────────────────────────────────────────────────
    //
    // q [heads, seq, d], k and v [kvHeads, kvLen, d], out [heads, seq, d].
    // heads is a multiple of kvHeads, and head h reads kv head
    // h / (heads / kvHeads). The queries are the last seq positions of the
    // kvLen, so with `causal` query i sees keys 0 to kvLen - seq + i. For
    // query i of head h, kv head g, lim the keys it sees:
    //
    //     s[j] = (sum over t in order, from +0.0, of q[h, i, t] * k[g, j, t]) * scale
    //     p    = softmax of s[0 .. lim) as softmax computes it
    //     out[h, i, t] = sum over j < lim in order, from +0.0, of p[j] * v[g, j, t]
    //
    // One work item is one query position of a group of heads that share a
    // kv head, on the CPU's threads. The default scale is
    // 1.0 / Math.sqrt((f32)d).
    static void attention(tensor<f32, 3> out, tensor<f32, 3> q, tensor<f32, 3> k, tensor<f32, 3> v, bool causal, f32 scale)
        {
        u64 heads = q.shape(0);
        u64 seq = q.shape(1);
        u64 d = q.shape(2);
        u64 kvHeads = k.shape(0);
        u64 kvLen = k.shape(1);
        u8* op = "Inference.attention";
        if (kvHeads == 0 || heads % kvHeads != 0)
            _xt_inf_fail(op, "q has ", heads, " heads, which is not a multiple of k's ", kvHeads, "");
        _xt_inf_dim(op, "a row of k", "elements", k.shape(2), "a row of q", d);
        _xt_inf_dim(op, "v", "heads", v.shape(0), "k", kvHeads);
        _xt_inf_dim(op, "v", "positions", v.shape(1), "k", kvLen);
        _xt_inf_dim(op, "a row of v", "elements", v.shape(2), "a row of k", d);
        _xt_inf_dim(op, "out", "heads", out.shape(0), "q", heads);
        _xt_inf_dim(op, "out", "positions", out.shape(1), "q", seq);
        _xt_inf_dim(op, "a row of out", "elements", out.shape(2), "a row of q", d);
        if (causal && kvLen < seq)
            _xt_inf_fail(op, "a causal mask needs a key for each query: k has ", kvLen, " positions and q ", seq, "");
        if (heads == 0 || seq == 0 || d == 0)
            return;
        if (kvLen == 0)
            {
            out[.., .., ..] = 0.0;
            return;
            }
        u64 r = heads / kvHeads;
        _InfAttnRows* c = new _InfAttnRows();
        c.q = q.data();
        c.qh = q.stride(0);
        c.qs = q.stride(1);
        c.qt = q.stride(2);
        c.k = k.data();
        c.kh = k.stride(0);
        c.kj = k.stride(1);
        c.kt = k.stride(2);
        c.v = v.data();
        c.vh = v.stride(0);
        c.vj = v.stride(1);
        c.vt = v.stride(2);
        c.o = out.data();
        c.oh = out.stride(0);
        c.os = out.stride(1);
        c.ot = out.stride(2);
        c.seq = seq;
        c.kvLen = kvLen;
        c.d = d;
        c.group = r;
        c.scale = scale;
        c.causal = causal ? 1 : 0;
        _xt_tensor_run((ParChunk*)c, (i64)(kvHeads * seq), heads * seq * kvLen * d, false);
        }
    static void attention(tensor<f32, 3> out, tensor<f32, 3> q, tensor<f32, 3> k, tensor<f32, 3> v, bool causal)
        {
        Inference.attention(out, q, k, v, causal, 1.0 / Math.sqrt((f32)q.shape(2)));
        }
    static tensor<f32, 3> attention(tensor<f32, 3> q, tensor<f32, 3> k, tensor<f32, 3> v, bool causal)
        {
        tensor<f32, 3> out = new tensor<f32, 3>(q.shape(0), q.shape(1), q.shape(2));
        Inference.attention(out, q, k, v, causal, 1.0 / Math.sqrt((f32)q.shape(2)));
        return out;
        }

    // ── embedding ────────────────────────────────────────────────────────
    //
    // out[i, ..] = table[ids[i], ..], widened to f32 exactly. An id outside
    // the table stops the program with a report.
    static void _embedCheck(tensor<f32, 2> out, u64 vocab, u64 dim, tensor<i32, 1> ids)
        {
        _xt_inf_dim("Inference.embedding", "out", "rows", out.shape(0), "ids", ids.shape(0));
        _xt_inf_dim("Inference.embedding", "a row of out", "elements", out.shape(1), "a row of the table", dim);
        for (u64 i = 0; i < ids.shape(0); i++)
            if (ids[i] < 0 || (u64)ids[i] >= vocab)
                _xt_inf_fail("Inference.embedding", "the token id at ", i, " is outside the table, which has ", vocab, " rows");
        }
    static void embedding(tensor<f32, 2> out, tensor<f32, 2> table, tensor<i32, 1> ids)
        {
        Inference._embedCheck(out, table.shape(0), table.shape(1), ids);
        for (u64 i = 0; i < ids.shape(0); i++)
            out[i, ..] = table[(u64)ids[i], ..];
        }
    static void embedding(tensor<f32, 2> out, tensor<f16, 2> table, tensor<i32, 1> ids)
        {
        Inference._embedCheck(out, table.shape(0), table.shape(1), ids);
        for (u64 i = 0; i < ids.shape(0); i++)
            out[i, ..] = table[(u64)ids[i], ..];
        }
    static void embedding(tensor<f32, 2> out, tensor<bf16, 2> table, tensor<i32, 1> ids)
        {
        Inference._embedCheck(out, table.shape(0), table.shape(1), ids);
        for (u64 i = 0; i < ids.shape(0); i++)
            out[i, ..] = table[(u64)ids[i], ..];
        }
    static tensor<f32, 2> embedding(tensor<f32, 2> table, tensor<i32, 1> ids)
        {
        tensor<f32, 2> out = new tensor<f32, 2>(ids.shape(0), table.shape(1));
        Inference.embedding(out, table, ids);
        return out;
        }
    static tensor<f32, 2> embedding(tensor<f16, 2> table, tensor<i32, 1> ids)
        {
        tensor<f32, 2> out = new tensor<f32, 2>(ids.shape(0), table.shape(1));
        Inference.embedding(out, table, ids);
        return out;
        }
    static tensor<f32, 2> embedding(tensor<bf16, 2> table, tensor<i32, 1> ids)
        {
        tensor<f32, 2> out = new tensor<f32, 2>(ids.shape(0), table.shape(1));
        Inference.embedding(out, table, ids);
        return out;
        }

    // ── argmax ───────────────────────────────────────────────────────────
    //
    // The lowest index holding the largest value; NaN elements are passed
    // over, and a tensor of NaNs (or none) gives 0.
    static u64 argmax(tensor<f32, 1> x)
        {
        u64 n = x.shape(0);
        if (n == 0)
            return 0;
        f32* p = x.data();
        u64 st = x.stride(0);
        u64 i = 0;
        while (i < n && p[i * st] != p[i * st])
            i++;
        if (i == n)
            return 0;
        u64 best = i;
        f32 bv = p[i * st];
        // A NaN is never larger, so it is passed over.
        if (st == 1)
            {
            for (u64 j = i + 1; j < n; j++)
                {
                f32 v = p[j];
                if (v > bv)
                    {
                    bv = v;
                    best = j;
                    }
                }
            }
        else
            for (u64 j = i + 1; j < n; j++)
                {
                f32 v = p[j * st];
                if (v > bv)
                    {
                    bv = v;
                    best = j;
                    }
                }
        return best;
        }
    }

// ── KVCache ────────────────────────────────────────────────────────────────
//
// Keys and values of the positions seen so far, for one layer, allocated once:
// the keys as [kvHeads, d, capacity] (each key a column, so attention's
// scores run along the positions) and the values as [kvHeads, capacity, d].
// append writes the new positions after the old ones; keys() and values() are
// views [kvHeads, length, d] of the filled part, so nothing already held is
// copied as the cache grows.
class KVCache
    {
    tensor<f32, 3> _kt;
    tensor<f32, 3> _v;
    u64 _length;

    static KVCache* withCapacity(u64 kvHeads, u64 capacity, u64 d)
        {
        KVCache* c = new KVCache();
        c._kt = new tensor<f32, 3>(kvHeads, d, capacity);
        c._v = new tensor<f32, 3>(kvHeads, capacity, d);
        c._length = 0;
        return c;
        }

    u64 length(void)
        {
        return _length;
        }
    u64 capacity(void)
        {
        return _v.shape(1);
        }

    // k and v [kvHeads, n, d]: positions length to length + n - 1.
    void append(tensor<f32, 3> k, tensor<f32, 3> v)
        {
        u64 n = k.shape(1);
        u8* op = "KVCache.append";
        _xt_inf_dim(op, "k", "heads", k.shape(0), "the cache", _v.shape(0));
        _xt_inf_dim(op, "a row of k", "elements", k.shape(2), "the cache's", _v.shape(2));
        _xt_inf_dim(op, "v", "heads", v.shape(0), "k", k.shape(0));
        _xt_inf_dim(op, "v", "positions", v.shape(1), "k", n);
        _xt_inf_dim(op, "a row of v", "elements", v.shape(2), "a row of k", k.shape(2));
        if (_length + n > _v.shape(1))
            _xt_inf_fail(op, "appending would make ", _length + n, " positions, more than the capacity, ", _v.shape(1), "");
        if (n == 0)
            return;
        tensor<f32, 3> kd = _kt[.., .., _length.._length + n].permute(0, 2, 1);
        kd[.., .., ..] = k;
        _v[.., _length.._length + n, ..] = v;
        _length = _length + n;
        }

    // Forget every position from `n` on.
    void truncate(u64 n)
        {
        if (n < _length)
            _length = n;
        }

    tensor<f32, 3> keys(void)
        {
        return _kt[.., .., 0.._length].permute(0, 2, 1);
        }
    tensor<f32, 3> values(void)
        {
        return _v[.., 0.._length, ..];
        }
    }

// ── SeededRandom ───────────────────────────────────────────────────────────
//
// PCG32 (O'Neill, XSH RR, 64-bit state): the same numbers for the same seed
// and stream on every machine.
//
//     u64 old = state;
//     state = old * 6364136223846793005 + inc;
//     u32 x = (u32)(((old >> 18) ^ old) >> 27), rot = (u32)(old >> 59);
//     return (x >> rot) | (x << ((32 - rot) & 31));
//
// withSeed(seed, stream) sets inc = stream * 2 + 1, state = 0, steps once,
// adds seed and steps again, as the PCG reference's pcg32_srandom does.
class SeededRandom
    {
    u64 _state;
    u64 _inc;

    static SeededRandom* withSeed(u64 seed, u64 stream)
        {
        SeededRandom* r = new SeededRandom();
        r._state = 0;
        r._inc = (stream << 1) | 1;
        r.nextU32();
        r._state = r._state + seed;
        r.nextU32();
        return r;
        }
    static SeededRandom* withSeed(u64 seed)
        {
        return SeededRandom.withSeed(seed, 0);
        }

    u32 nextU32(void)
        {
        u64 old = _state;
        _state = old * 6364136223846793005 + _inc;
        u32 x = (u32)(((old >> 18) ^ old) >> 27);
        u32 rot = (u32)(old >> 59);
        return (x >> rot) | (x << ((32 - rot) & 31));
        }

    // [0, 1): the top 24 bits of nextU32 times 2^-24, exact in f32.
    f32 nextFloat(void)
        {
        return (f32)(nextU32() >> 8) * 0.000000059604644775390625;
        }
    }

// ── Sampler ────────────────────────────────────────────────────────────────
//
// Draws a token from a row of logits [vocab]. The steps, in order:
//
//  1. Temperature 0 (or less, or NaN): the argmax, and no number is drawn.
//  2. z[i] = logits[i] / temperature, in f32. NaN logits are left out.
//  3. With topK > 0, only the topK ids with the largest z are candidates, a
//     tie going to the lower id.
//  4. The candidates' probabilities, softmax over them in order of their
//     ids: m = the largest z; e = Math.exp(z - m); s = sum of e from +0.0;
//     p = e / s.
//  5. With 0 < topP < 1, the kept candidates are the shortest run of them,
//     ordered by p (largest first, a tie going to the lower id), whose sum
//     of p in that order, from +0.0, is at least topP. topP <= 0 keeps the
//     first of that order only.
//  6. One number u = rng.nextFloat(); t = u * (the kept p summed in order of
//     their ids); the first kept candidate, in that order, at which the
//     running sum of p exceeds t, or the last one.
//
// filter() runs steps 1 to 5 and leaves the kept candidates, in order of
// their ids, in candidate(i) and probability(i); sample() runs all six. Only
// top-k and top-p order the candidates, and then only as far as they need:
// a heap of the best k, and for top-p the candidates whose p can reach topP
// (_nucleus).
class Sampler
    {
    f32 _temperature;
    u64 _topK;
    f32 _topP;
    SeededRandom* _rng;
    f32* _z;
    u32* _id;
    f32* _hz;
    u32* _hi;
    f64* _mass;
    u64 _cap;
    u64 _count;

    static Sampler* withSeed(u64 seed)
        {
        Sampler* s = new Sampler();
        s._temperature = 1.0;
        s._topK = 0;
        s._topP = 1.0;
        s._rng = SeededRandom.withSeed(seed);
        s._cap = 0;
        s._count = 0;
        return s;
        }

    void dealloc(void)
        {
        if (_cap != 0)
            {
            delete _z;
            delete _id;
            delete _hz;
            delete _hi;
            delete _mass;
            }
        }

    f32 temperature(void)
        {
        return _temperature;
        }
    void setTemperature(f32 t)
        {
        _temperature = t;
        }
    u64 topK(void)
        {
        return _topK;
        }
    void setTopK(u64 k)
        {
        _topK = k;
        }
    f32 topP(void)
        {
        return _topP;
        }
    void setTopP(f32 p)
        {
        _topP = p;
        }
    SeededRandom* random(void)
        {
        return _rng;
        }
    void setRandom(SeededRandom* r)
        {
        _rng = r;
        }

    u64 count(void)
        {
        return _count;
        }
    u64 candidate(u64 i)
        {
        return (u64)_id[i];
        }
    f32 probability(u64 i)
        {
        return _z[i];
        }

    void _reserve(u64 n)
        {
        if (n <= _cap)
            return;
        if (_cap != 0)
            {
            delete _z;
            delete _id;
            delete _hz;
            delete _hi;
            }
        _z = new f32[n];
        _id = new u32[n];
        _hz = new f32[n];
        _hi = new u32[n];
        if (_cap == 0)
            _mass = new f64[2048];
        _cap = n;
        }

    // a before b: the larger value, then the lower id.
    static bool _before(f32 za, u32 ia, f32 zb, u32 ib)
        {
        return za > zb || (za == zb && ia < ib);
        }

    // Put (z, id) into the hole at `at` of the heap hz/hi [0, m), whose root
    // is its worst element, moving better children up.
    static void _siftDown(f32* hz, u32* hi, u64 at, u64 m, f32 z, u32 id)
        {
        while (true)
            {
            u64 l = at * 2 + 1;
            if (l >= m)
                break;
            u64 w = l;
            if (l + 1 < m && Sampler._before(hz[w], hi[w], hz[l + 1], hi[l + 1]))
                w = l + 1;
            if (!Sampler._before(z, id, hz[w], hi[w]))
                break;
            hz[at] = hz[w];
            hi[at] = hi[w];
            at = w;
            }
        hz[at] = z;
        hi[at] = id;
        }

    // The best k of _z/_id [0, n) as a heap in _hz/_hi [0, k): its root, the
    // worst of them, is the k-th best.
    void _heapTop(u64 n, u64 k)
        {
        f32* zs = _z;
        u32* ids = _id;
        f32* hz = _hz;
        u32* hi = _hi;
        u64 m = 0;
        f32 rz = 0.0;
        u32 ri = 0;
        for (u64 i = 0; i < n; i++)
            {
            f32 z = zs[i];
            u32 id = ids[i];
            if (m < k)
                {
                u64 at = m;
                m++;
                while (at > 0)
                    {
                    u64 up = (at - 1) / 2;
                    if (!Sampler._before(hz[up], hi[up], z, id))
                        break;
                    hz[at] = hz[up];
                    hi[at] = hi[up];
                    at = up;
                    }
                hz[at] = z;
                hi[at] = id;
                rz = hz[0];
                ri = hi[0];
                }
            else if (z > rz || (z == rz && id < ri))
                {
                Sampler._siftDown(hz, hi, 0, m, z, id);
                rz = hz[0];
                ri = hi[0];
                }
            }
        }

    // The heap _hz/_hi [0, m) sorted best first, in place.
    void _heapSort(u64 m)
        {
        f32* hz = _hz;
        u32* hi = _hi;
        for (u64 end = m; end > 1; end--)
            {
            f32 z = hz[end - 1];
            u32 id = hi[end - 1];
            hz[end - 1] = hz[0];
            hi[end - 1] = hi[0];
            Sampler._siftDown(hz, hi, 0, end - 1, z, id);
            }
        }

    // Keep the elements of _z/_id [0, n) that are not after (z, id), in
    // their order; the count kept.
    u64 _keepUpTo(u64 n, f32 z, u32 id)
        {
        f32* zs = _z;
        u32* ids = _id;
        u64 m = 0;
        for (u64 i = 0; i < n; i++)
            {
            f32 x = zs[i];
            u32 xi = ids[i];
            if (!(z > x || (z == x && id < xi)))
                {
                zs[m] = x;
                ids[m] = xi;
                m++;
                }
            }
        return m;
        }

    // Top-p over the probabilities _z/_id [0, n): the candidates best first
    // in _hz/_hi [0, q), q returned. Only the candidates that can be in the
    // run are ordered: a probability's bucket is its top 13 bits (exponent
    // and four bits of mantissa, which order non-negative floats), the
    // buckets' masses (in f64) are summed from the top until they pass topP
    // by a margin, and every candidate in those buckets is sorted; the run's
    // sum is then taken in f32 over that order, as step 5 says. Should
    // rounding leave the run short, every candidate is sorted.
    u64 _nucleus(u64 n)
        {
        f32* zs = _z;
        u32* ids = _id;
        f32* hz = _hz;
        u32* hi = _hi;
        f64* mass = _mass;
        for (u32 b = 0; b < 2048; b++)
            mass[b] = 0.0d;
        for (u64 i = 0; i < n; i++)
            {
            f32 x = zs[i];
            u32 b = *(u32*)&x >> 19;
            if (b > 2047)
                b = 2047;
            mass[b] = mass[b] + (f64)x;
            }
        f64 want = (f64)_topP + 0.0001d;
        f64 acc = 0.0d;
        u32 from = 0;
        for (u32 b = 2048; b > 0; b--)
            {
            acc = acc + mass[b - 1];
            if (acc >= want)
                {
                from = b - 1;
                break;
                }
            }
        while (true)
            {
            u64 c = 0;
            for (u64 i = 0; i < n; i++)
                {
                f32 x = zs[i];
                u32 b = *(u32*)&x >> 19;
                if (b >= from)
                    {
                    hz[c] = x;
                    hi[c] = ids[i];
                    c++;
                    }
                }
            for (u64 i = c / 2; i > 0; i--)
                Sampler._siftDown(hz, hi, i - 1, c, hz[i - 1], hi[i - 1]);
            _heapSort(c);
            f32 sum = 0.0;
            for (u64 r = 0; r < c; r++)
                {
                sum = sum + hz[r];
                if (sum >= _topP)
                    return r + 1;
                }
            if (from == 0)
                return c;
            from = 0;
            }
        return n;
        }

    u64 filter(tensor<f32, 1> logits)
        {
        u64 vocab = logits.shape(0);
        _reserve(vocab < 1 ? 1 : vocab);
        if (!(_temperature > 0.0))
            {
            _id[0] = (u32)Inference.argmax(logits);
            _z[0] = 1.0;
            _count = 1;
            return 1;
            }
        u64 n = 0;
        f32* zs = _z;
        u32* ids = _id;
        f32 temp = _temperature;
        if (vocab > 0)
            {
            f32* x = logits.data();
            u64 st = logits.stride(0);
            for (u64 i = 0; i < vocab; i++)
                {
                f32 v = x[i * st];
                if (v != v)
                    continue;
                zs[n] = v / temp;
                ids[n] = (u32)i;
                n++;
                }
            }
        if (n == 0)
            {
            ids[0] = 0;
            zs[0] = 1.0;
            _count = 1;
            return 1;
            }
        if (_topK > 0 && _topK < n)
            {
            _heapTop(n, _topK);
            n = _keepUpTo(n, _hz[0], _hi[0]);
            }
        f32 m = zs[0];
        for (u64 i = 1; i < n; i++)
            if (zs[i] > m)
                m = zs[i];
        f32 s = 0.0;
        for (u64 i = 0; i < n; i++)
            {
            f32 e = Math.exp(zs[i] - m);
            zs[i] = e;
            s = s + e;
            }
        for (u64 i = 0; i < n; i++)
            zs[i] = zs[i] / s;
        if (!(_topP >= 1.0))
            {
            u64 q = 1;
            if (!(_topP > 0.0))
                _heapTop(n, 1);
            else
                q = _nucleus(n);
            n = _keepUpTo(n, _hz[q - 1], _hi[q - 1]);
            }
        _count = n;
        return n;
        }

    u64 sample(tensor<f32, 1> logits)
        {
        u64 n = filter(logits);
        if (!(_temperature > 0.0))
            return (u64)_id[0];
        f32 u = _rng.nextFloat();
        f32* zs = _z;
        f32 total = 0.0;
        for (u64 i = 0; i < n; i++)
            total = total + zs[i];
        f32 t = u * total;
        f32 c = 0.0;
        for (u64 i = 0; i < n; i++)
            {
            c = c + zs[i];
            if (t < c)
                return (u64)_id[i];
            }
        return (u64)_id[n - 1];
        }
    }
