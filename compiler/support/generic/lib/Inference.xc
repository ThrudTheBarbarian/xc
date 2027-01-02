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
//     logSoftmax          the log of softmax; logProb, each row's log p at an id
//     silu, swiglu        silu(x) = x / (1 + exp(-x)); swiglu(g, u) = silu(g) * u
//     attention           scaled dot-product attention, grouped-query, causal
//                         over a block; a batch of padded sequences too
//     embedding           rows of a table gathered by token id
//     argmax              the first index of the largest logit
//     linear              x times w^T, w f32, f16 or bf16 [out, in] as stored
//     swigluLinear        swiglu(linear(x, gate), linear(x, up)) in one pass
//     l2Norm              each row divided by its length
//     rmsNormGated        rmsNorm times silu(gate) (a gated DeltaNet's norm)
//     sigmoid             1 / (1 + exp(-x)) (an attention output gate)
//     causalConv          a short depthwise causal convolution with its state,
//                         over a run of positions or a batch of sequences
//     deltaRule           the gated delta rule's state per head, one position,
//                         a run of positions, or a batch of sequences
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
// softmax) and attention run on the CPU's threads, each sum in index order;
// linear's sums are k-ordered chains, or when asked for speed 64 lanes below
// 16 rows and the matrix kernel's order from 16 rows, as its comment shows.
// Under `#goal speed` the compiler may reorder and fuse those loops.

#import "Math.xc"
#import "TensorStorage.xc"
#import "TensorPar.xc"
#import "ParGemm.xc"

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

// rmsNorm's scale for each row: 1 / sqrt(sum of squares / n + eps), or with
// `l2` set l2Norm's, 1 / sqrt(sum of squares + eps).
class _InfRmsRows : ParChunk
    {
    f32* x;
    u64 xr;
    u64 xc;
    f32* r;
    u64 n;
    f32 eps;
    u32 l2;

    void run(void)
        {
        f32* x_ = x;
        f32* r_ = r;
        u64 xr_ = xr;
        u64 xc_ = xc;
        u64 n_ = n;
        f32 eps_ = eps;
        bool l2_ = l2 != 0;
        for (i64 row = lo; row < hi; row++)
            {
            f32* xrow = x_ + (u64)row * xr_;
            f32 ss = 0.0;
            for (u64 k = 0; k < n_; k++)
                {
                f32 v = xrow[k * xc_];
                ss = ss + v * v;
                }
            if (l2_)
                r_[row] = 1.0 / Math.sqrt(ss + eps_);
            else
                r_[row] = 1.0 / Math.sqrt(ss / (f32)n_ + eps_);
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
        c.l2 = l2;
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

// Attention over a batch of right-padded sequences: the same arithmetic as
// _InfAttnRows, one query position i of one group of heads of one sequence b
// per work item. A sequence's length is its valid positions [0, n): query i
// sees keys 0..i with causal, or 0..n-1 without; a query at or past n writes
// zeros.
class _InfAttnBatchRows : ParChunk
    {
    f32* q;
    u64 qb;
    u64 qh;
    u64 qs;
    u64 qt;
    f32* k;
    u64 kb;
    u64 kh;
    u64 kj;
    u64 kt;
    f32* v;
    u64 vb;
    u64 vh;
    u64 vj;
    u64 vt;
    f32* o;
    u64 ob;
    u64 oh;
    u64 os;
    u64 ot;
    i32* lens;
    u64 ls;
    u64 kvHeads;
    u64 seq;
    u64 kvLen;
    u64 d;
    u64 group;
    f32 scale;
    u32 causal;

    void run(void)
        {
        f32* q_ = q;
        f32* k_ = k;
        f32* v_ = v;
        f32* o_ = o;
        u64 qb_ = qb;
        u64 qh_ = qh;
        u64 qs_ = qs;
        u64 qt_ = qt;
        u64 kb_ = kb;
        u64 kh_ = kh;
        u64 kj_ = kj;
        u64 kt_ = kt;
        u64 vb_ = vb;
        u64 vh_ = vh;
        u64 vj_ = vj;
        u64 vt_ = vt;
        u64 ob_ = ob;
        u64 oh_ = oh;
        u64 os_ = os;
        u64 ot_ = ot;
        i32* lens_ = lens;
        u64 ls_ = ls;
        u64 kvHeads_ = kvHeads;
        u64 seq_ = seq;
        u64 n0 = kvLen;
        u64 d_ = d;
        u64 group_ = group;
        f32 scale_ = scale;
        bool causal_ = causal != 0;
        u64 scap = n0 * group_;
        if (scap == 0)
            scap = 1;
        f32* sa = new f32[scap];
        f32* acca = new f32[d_ * group_];
        for (i64 item = lo; item < hi; item++)
            {
            u64 i = (u64)item % seq_;
            u64 t1 = (u64)item / seq_;
            u64 g = t1 % kvHeads_;
            u64 b = t1 / kvHeads_;
            u64 n = (u64)lens_[b * ls_];
            if (n > n0)
                n = n0;
            if (i >= n)
                {
                for (u64 hh = 0; hh < group_; hh++)
                    {
                    f32* orow = o_ + b * ob_ + ((g * group_ + hh) * oh_ + i * os_);
                    for (u64 t = 0; t < d_; t++)
                        orow[t * ot_] = 0.0;
                    }
                continue;
                }
            u64 lim = n;
            if (causal_)
                lim = i + 1;
            f32* kg = k_ + b * kb_ + g * kh_;
            f32* vg = v_ + b * vb_ + g * vh_;
            for (u64 j = 0; j < lim * group_; j++)
                sa[j] = 0.0;
            if (kj_ == 1)
                {
                u64 t = 0;
                for (; t + 4 <= d_; t = t + 4)
                    {
                    f32* k0 = kg + t * kt_;
                    f32* k1 = kg + (t + 1) * kt_;
                    f32* k2 = kg + (t + 2) * kt_;
                    f32* k3 = kg + (t + 3) * kt_;
                    u64 hh = 0;
                    for (; hh + 2 <= group_; hh = hh + 2)
                        {
                        f32* qa = q_ + b * qb_ + ((g * group_ + hh) * qh_ + i * qs_);
                        f32* qb2 = qa + qh_;
                        f32* sx = sa + hh * lim;
                        f32* sy = sx + lim;
                        f32 a0 = qa[t * qt_];
                        f32 a1 = qa[(t + 1) * qt_];
                        f32 a2 = qa[(t + 2) * qt_];
                        f32 a3 = qa[(t + 3) * qt_];
                        f32 b0 = qb2[t * qt_];
                        f32 b1 = qb2[(t + 1) * qt_];
                        f32 b2 = qb2[(t + 2) * qt_];
                        f32 b3 = qb2[(t + 3) * qt_];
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
                        f32* qr = q_ + b * qb_ + ((g * group_ + hh) * qh_ + i * qs_);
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
                        f32 qv = q_[b * qb_ + (g * group_ + hh) * qh_ + i * qs_ + t * qt_];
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
                        f32* qr = q_ + b * qb_ + ((g * group_ + hh) * qh_ + i * qs_);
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
                f32* orow = o_ + b * ob_ + ((g * group_ + hh) * oh_ + i * os_);
                for (u64 t = 0; t < d_; t++)
                    orow[t * ot_] = acc[t];
                }
            }
        delete sa;
        delete acca;
        }
    ParChunk* copyChunk(void)
        {
        _InfAttnBatchRows* c = new _InfAttnBatchRows();
        c.q = q;
        c.qb = qb;
        c.qh = qh;
        c.qs = qs;
        c.qt = qt;
        c.k = k;
        c.kb = kb;
        c.kh = kh;
        c.kj = kj;
        c.kt = kt;
        c.v = v;
        c.vb = vb;
        c.vh = vh;
        c.vj = vj;
        c.vt = vt;
        c.o = o;
        c.ob = ob;
        c.oh = oh;
        c.os = os;
        c.ot = ot;
        c.lens = lens;
        c.ls = ls;
        c.kvHeads = kvHeads;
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

// One step of the gated delta rule for each value head: work item h decays
// the head's state, reads it at the key, writes the correction, and reads
// the result at the query. With S the head's state [dk, dv], kq the key head
// h / group:
//
//     e = exp(g[h]); S[i, j] = S[i, j] * e
//     kv[j] = sum over i in order, from +0.0, of S[i, j] * k[kq, i]
//     d[j] = (v[h, j] - kv[j]) * beta[h]
//     S[i, j] = S[i, j] + k[kq, i] * d[j]
//     out[h, j] = sum over i in order, from +0.0, of S[i, j] * q[kq, i]
//
// Each pass runs along j for each i, so with a state whose j stride is 1 the
// inner loops are element-wise and each sum keeps its order.
class _InfDeltaRows : ParChunk
    {
    f32* q;
    u64 qh;
    u64 qt;
    f32* k;
    u64 kh;
    u64 kt;
    f32* v;
    u64 vh;
    u64 vt;
    f32* g;
    u64 gs;
    f32* beta;
    u64 bs;
    f32* s;
    u64 sh;
    u64 si;
    u64 sj;
    f32* o;
    u64 oh;
    u64 ot;
    u64 dk;
    u64 dv;
    u64 group;

    void run(void)
        {
        f32* q_ = q;
        f32* k_ = k;
        f32* v_ = v;
        f32* s_ = s;
        f32* o_ = o;
        u64 qh_ = qh;
        u64 qt_ = qt;
        u64 kh_ = kh;
        u64 kt_ = kt;
        u64 vh_ = vh;
        u64 vt_ = vt;
        u64 sh_ = sh;
        u64 si_ = si;
        u64 sj_ = sj;
        u64 oh_ = oh;
        u64 ot_ = ot;
        u64 dk_ = dk;
        u64 dv_ = dv;
        u64 group_ = group;
        f32* kv = new f32[dv_];
        f32* dd = new f32[dv_];
        f32* acc = new f32[dv_];
        for (i64 item = lo; item < hi; item++)
            {
            u64 h = (u64)item;
            u64 kq = h / group_;
            f32* kr = k_ + kq * kh_;
            f32* qr = q_ + kq * qh_;
            f32* vr = v_ + h * vh_;
            f32* sm = s_ + h * sh_;
            f32 e = Math.exp(g[h * gs]);
            f32 bt = beta[h * bs];
            for (u64 j = 0; j < dv_; j++)
                kv[j] = 0.0;
            for (u64 i = 0; i < dk_; i++)
                {
                f32* row = sm + i * si_;
                f32 ki = kr[i * kt_];
                if (sj_ == 1)
                    for (u64 j = 0; j < dv_; j++)
                        {
                        f32 x = row[j] * e;
                        row[j] = x;
                        kv[j] = kv[j] + x * ki;
                        }
                else
                    for (u64 j = 0; j < dv_; j++)
                        {
                        f32 x = row[j * sj_] * e;
                        row[j * sj_] = x;
                        kv[j] = kv[j] + x * ki;
                        }
                }
            for (u64 j = 0; j < dv_; j++)
                {
                dd[j] = (vr[j * vt_] - kv[j]) * bt;
                acc[j] = 0.0;
                }
            for (u64 i = 0; i < dk_; i++)
                {
                f32* row = sm + i * si_;
                f32 ki = kr[i * kt_];
                f32 qi = qr[i * qt_];
                if (sj_ == 1)
                    for (u64 j = 0; j < dv_; j++)
                        {
                        f32 x = row[j] + ki * dd[j];
                        row[j] = x;
                        acc[j] = acc[j] + x * qi;
                        }
                else
                    for (u64 j = 0; j < dv_; j++)
                        {
                        f32 x = row[j * sj_] + ki * dd[j];
                        row[j * sj_] = x;
                        acc[j] = acc[j] + x * qi;
                        }
                }
            f32* orow = o_ + h * oh_;
            for (u64 j = 0; j < dv_; j++)
                orow[j * ot_] = acc[j];
            }
        delete kv;
        delete dd;
        delete acc;
        }
    ParChunk* copyChunk(void)
        {
        _InfDeltaRows* c = new _InfDeltaRows();
        c.q = q;
        c.qh = qh;
        c.qt = qt;
        c.k = k;
        c.kh = kh;
        c.kt = kt;
        c.v = v;
        c.vh = vh;
        c.vt = vt;
        c.g = g;
        c.gs = gs;
        c.beta = beta;
        c.bs = bs;
        c.s = s;
        c.sh = sh;
        c.si = si;
        c.sj = sj;
        c.o = o;
        c.oh = oh;
        c.ot = ot;
        c.dk = dk;
        c.dv = dv;
        c.group = group;
        return (ParChunk*)c;
        }
    u8* parName(void)
        {
        return "Inference.deltaRule";
        }
    }

// The gated delta rule over a run of positions of a batch of sequences: one
// work item is one value head of one sequence, which steps through its
// positions in order, with _InfDeltaRows' arithmetic at each and the state
// updated in place. With no lengths (lens null) every sequence runs its
// whole seq; a single sequence is batch 1.
class _InfDeltaSeqRows : ParChunk
    {
    f32* q;
    u64 qb;
    u64 qs;
    u64 qh;
    u64 qt;
    f32* k;
    u64 kb;
    u64 ks;
    u64 kh;
    u64 kt;
    f32* v;
    u64 vb;
    u64 vs;
    u64 vh;
    u64 vt;
    f32* g;
    u64 gb;
    u64 gs;
    u64 gv;
    f32* beta;
    u64 bb;
    u64 bs;
    u64 bv;
    f32* s;
    u64 sb;
    u64 sh;
    u64 si;
    u64 sj;
    f32* o;
    u64 ob;
    u64 os;
    u64 oh;
    u64 ot;
    i32* lens;
    u64 ls;
    u64 seq;
    u64 dk;
    u64 dv;
    u64 group;
    u64 heads;

    void run(void)
        {
        f32* q_ = q;
        f32* k_ = k;
        f32* v_ = v;
        f32* g_ = g;
        f32* beta_ = beta;
        f32* s_ = s;
        f32* o_ = o;
        u64 qb_ = qb;
        u64 qs_ = qs;
        u64 qh_ = qh;
        u64 qt_ = qt;
        u64 kb_ = kb;
        u64 ks_ = ks;
        u64 kh_ = kh;
        u64 kt_ = kt;
        u64 vb_ = vb;
        u64 vs_ = vs;
        u64 vh_ = vh;
        u64 vt_ = vt;
        u64 gb_ = gb;
        u64 gs_ = gs;
        u64 gv_ = gv;
        u64 bb_ = bb;
        u64 bs_ = bs;
        u64 bv_ = bv;
        u64 sb_ = sb;
        u64 sh_ = sh;
        u64 si_ = si;
        u64 sj_ = sj;
        u64 ob_ = ob;
        u64 os_ = os;
        u64 oh_ = oh;
        u64 ot_ = ot;
        i32* lens_ = lens;
        u64 ls_ = ls;
        u64 seq_ = seq;
        u64 dk_ = dk;
        u64 dv_ = dv;
        u64 group_ = group;
        u64 heads_ = heads;
        f32* kv = new f32[dv_];
        f32* dd = new f32[dv_];
        f32* acc = new f32[dv_];
        for (i64 item = lo; item < hi; item++)
            {
            u64 h = (u64)item % heads_;
            u64 b = (u64)item / heads_;
            u64 kq = h / group_;
            u64 lim = seq_;
            if (lens_ != (i32*)0)
                lim = (u64)lens_[b * ls_];
            if (lim > seq_)
                lim = seq_;
            f32* sm = s_ + b * sb_ + h * sh_;
            for (u64 p = 0; p < lim; p++)
                {
                f32* kr = k_ + b * kb_ + p * ks_ + kq * kh_;
                f32* qr = q_ + b * qb_ + p * qs_ + kq * qh_;
                f32* vr = v_ + b * vb_ + p * vs_ + h * vh_;
                f32 e = Math.exp(g_[b * gb_ + p * gs_ + h * gv_]);
                f32 bt = beta_[b * bb_ + p * bs_ + h * bv_];
                for (u64 j = 0; j < dv_; j++)
                    kv[j] = 0.0;
                for (u64 i = 0; i < dk_; i++)
                    {
                    f32* row = sm + i * si_;
                    f32 ki = kr[i * kt_];
                    if (sj_ == 1)
                        for (u64 j = 0; j < dv_; j++)
                            {
                            f32 x = row[j] * e;
                            row[j] = x;
                            kv[j] = kv[j] + x * ki;
                            }
                    else
                        for (u64 j = 0; j < dv_; j++)
                            {
                            f32 x = row[j * sj_] * e;
                            row[j * sj_] = x;
                            kv[j] = kv[j] + x * ki;
                            }
                    }
                for (u64 j = 0; j < dv_; j++)
                    {
                    dd[j] = (vr[j * vt_] - kv[j]) * bt;
                    acc[j] = 0.0;
                    }
                for (u64 i = 0; i < dk_; i++)
                    {
                    f32* row = sm + i * si_;
                    f32 ki = kr[i * kt_];
                    f32 qi = qr[i * qt_];
                    if (sj_ == 1)
                        for (u64 j = 0; j < dv_; j++)
                            {
                            f32 x = row[j] + ki * dd[j];
                            row[j] = x;
                            acc[j] = acc[j] + x * qi;
                            }
                    else
                        for (u64 j = 0; j < dv_; j++)
                            {
                            f32 x = row[j * sj_] + ki * dd[j];
                            row[j * sj_] = x;
                            acc[j] = acc[j] + x * qi;
                            }
                    }
                f32* orow = o_ + b * ob_ + p * os_ + h * oh_;
                for (u64 j = 0; j < dv_; j++)
                    orow[j * ot_] = acc[j];
                }
            for (u64 p = lim; p < seq_; p++)
                {
                f32* orow = o_ + b * ob_ + p * os_ + h * oh_;
                for (u64 j = 0; j < dv_; j++)
                    orow[j * ot_] = 0.0;
                }
            }
        delete kv;
        delete dd;
        delete acc;
        }
    ParChunk* copyChunk(void)
        {
        _InfDeltaSeqRows* c = new _InfDeltaSeqRows();
        c.q = q;
        c.qb = qb;
        c.qs = qs;
        c.qh = qh;
        c.qt = qt;
        c.k = k;
        c.kb = kb;
        c.ks = ks;
        c.kh = kh;
        c.kt = kt;
        c.v = v;
        c.vb = vb;
        c.vs = vs;
        c.vh = vh;
        c.vt = vt;
        c.g = g;
        c.gb = gb;
        c.gs = gs;
        c.gv = gv;
        c.beta = beta;
        c.bb = bb;
        c.bs = bs;
        c.bv = bv;
        c.s = s;
        c.sb = sb;
        c.sh = sh;
        c.si = si;
        c.sj = sj;
        c.o = o;
        c.ob = ob;
        c.os = os;
        c.oh = oh;
        c.ot = ot;
        c.lens = lens;
        c.ls = ls;
        c.seq = seq;
        c.dk = dk;
        c.dv = dv;
        c.group = group;
        c.heads = heads;
        return (ParChunk*)c;
        }
    u8* parName(void)
        {
        return "Inference.deltaRule";
        }
    }

// The log-softmax of each row: its largest element m, the sum s of
// Math.exp(x - m) in order, and (x[j] - m) - Math.ln(s). dst may be src.
class _InfLogSoftmaxRows : ParChunk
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
                sum = sum + Math.exp(a[j * sc_] - m);
            f32 l = Math.ln(sum);
            for (u64 j = 0; j < n_; j++)
                b[j * dc_] = (a[j * sc_] - m) - l;
            }
        }
    ParChunk* copyChunk(void)
        {
        _InfLogSoftmaxRows* c = new _InfLogSoftmaxRows();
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
        return "Inference.logSoftmax";
        }
    }

// One log-probability for each row of src at ids[row]: m and s over the
// whole row as logSoftmax takes them, then (src[row, id] - m) - Math.ln(s).
class _InfLogProbRows : ParChunk
    {
    f32* src;
    u64 sr;
    u64 sc;
    i32* ids;
    u64 is;
    f32* dst;
    u64 ds;
    u64 n;

    void run(void)
        {
        f32* src_ = src;
        i32* ids_ = ids;
        f32* dst_ = dst;
        u64 sr_ = sr;
        u64 sc_ = sc;
        u64 is_ = is;
        u64 ds_ = ds;
        u64 n_ = n;
        for (i64 row = lo; row < hi; row++)
            {
            f32* a = src_ + (u64)row * sr_;
            f32 m = a[0];
            for (u64 j = 1; j < n_; j++)
                {
                f32 v = a[j * sc_];
                if (v > m)
                    m = v;
                }
            f32 sum = 0.0;
            for (u64 j = 0; j < n_; j++)
                sum = sum + Math.exp(a[j * sc_] - m);
            u64 id = (u64)ids_[(u64)row * is_];
            dst_[(u64)row * ds_] = (a[id * sc_] - m) - Math.ln(sum);
            }
        }
    ParChunk* copyChunk(void)
        {
        _InfLogProbRows* c = new _InfLogProbRows();
        c.src = src;
        c.sr = sr;
        c.sc = sc;
        c.ids = ids;
        c.is = is;
        c.dst = dst;
        c.ds = ds;
        c.n = n;
        return (ParChunk*)c;
        }
    u8* parName(void)
        {
        return "Inference.logProb";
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
        c.l2 = 0;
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

    // ── logSoftmax and logProb ───────────────────────────────────────────
    //
    // logSoftmax, each row of x [rows, n]:
    //
    //     f32 m = x[i, 0];
    //     for (j = 1; j < n; j++) if (x[i, j] > m) m = x[i, j];
    //     f32 s = 0.0;
    //     for (j = 0; j < n; j++) s = s + Math.exp(x[i, j] - m);
    //     f32 l = Math.ln(s);
    //     for (j = 0; j < n; j++) out[i, j] = (x[i, j] - m) - l;
    //
    // logProb, one log-probability for each row of logits [rows, vocab] at
    // the token ids[i] (0 <= ids[i] < vocab): the same m, s and l over the
    // whole row, then (logits[i, ids[i]] - m) - l, without writing the row's
    // other log-probabilities. `out` may be x in logSoftmax.
    static void logSoftmax(tensor<f32, 2> out, tensor<f32, 2> x)
        {
        u64 rows = x.shape(0);
        u64 n = x.shape(1);
        _xt_inf_dim("Inference.logSoftmax", "out", "rows", out.shape(0), "x", rows);
        _xt_inf_dim("Inference.logSoftmax", "a row of out", "elements", out.shape(1), "a row of x", n);
        if (n == 0)
            return;
        _InfLogSoftmaxRows* c = new _InfLogSoftmaxRows();
        c.src = x.data();
        c.sr = x.stride(0);
        c.sc = x.stride(1);
        c.dst = out.data();
        c.dr = out.stride(0);
        c.dc = out.stride(1);
        c.n = n;
        _xt_tensor_run((ParChunk*)c, (i64)rows, rows * n, false);
        }
    static tensor<f32, 2> logSoftmax(tensor<f32, 2> x)
        {
        tensor<f32, 2> out = new tensor<f32, 2>(x.shape(0), x.shape(1));
        Inference.logSoftmax(out, x);
        return out;
        }
    static void logProb(tensor<f32, 1> out, tensor<f32, 2> logits, tensor<i32, 1> ids)
        {
        u8* op = "Inference.logProb";
        u64 rows = logits.shape(0);
        u64 vocab = logits.shape(1);
        _xt_inf_dim(op, "ids", "elements", ids.shape(0), "logits", rows);
        _xt_inf_dim(op, "out", "elements", out.shape(0), "logits", rows);
        i32* ip = ids.data();
        u64 is = ids.stride(0);
        for (u64 i = 0; i < rows; i++)
            {
            i32 id = ip[i * is];
            if (id < 0 || (u64)id >= vocab)
                _xt_inf_fail(op, "the token id at ", i, " is outside the vocabulary, which has ", vocab, " entries");
            }
        if (rows == 0 || vocab == 0)
            return;
        _InfLogProbRows* c = new _InfLogProbRows();
        c.src = logits.data();
        c.sr = logits.stride(0);
        c.sc = logits.stride(1);
        c.ids = ip;
        c.is = is;
        c.dst = out.data();
        c.ds = out.stride(0);
        c.n = vocab;
        _xt_tensor_run((ParChunk*)c, (i64)rows, rows * vocab, false);
        }
    static tensor<f32, 1> logProb(tensor<f32, 2> logits, tensor<i32, 1> ids)
        {
        tensor<f32, 1> out = new tensor<f32, 1>(logits.shape(0));
        Inference.logProb(out, logits, ids);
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
    // Attention over a batch of right-padded sequences: q and out [batch,
    // heads, seq, d], k and v [batch, kvHeads, kvLen, d], lengths [batch] the
    // valid positions of each sequence (0 to kvLen). Query i of a sequence of
    // length n sees keys 0..i with causal, or 0..n-1 without; a query at or
    // past n writes zeros. Each query's arithmetic is attention's.
    static void attention(tensor<f32, 4> out, tensor<f32, 4> q, tensor<f32, 4> k, tensor<f32, 4> v, tensor<i32, 1> lengths, bool causal, f32 scale)
        {
        u64 batch = q.shape(0);
        u64 heads = q.shape(1);
        u64 seq = q.shape(2);
        u64 d = q.shape(3);
        u64 kvHeads = k.shape(1);
        u64 kvLen = k.shape(2);
        u8* op = "Inference.attention";
        if (kvHeads == 0 || heads % kvHeads != 0)
            _xt_inf_fail(op, "q has ", heads, " heads, which is not a multiple of k's ", kvHeads, "");
        _xt_inf_dim(op, "k", "batches", k.shape(0), "q", batch);
        _xt_inf_dim(op, "a row of k", "elements", k.shape(3), "a row of q", d);
        _xt_inf_dim(op, "v", "batches", v.shape(0), "q", batch);
        _xt_inf_dim(op, "v", "heads", v.shape(1), "k", kvHeads);
        _xt_inf_dim(op, "v", "positions", v.shape(2), "k", kvLen);
        _xt_inf_dim(op, "a row of v", "elements", v.shape(3), "a row of k", d);
        _xt_inf_dim(op, "lengths", "elements", lengths.shape(0), "q's batch", batch);
        _xt_inf_dim(op, "out", "batches", out.shape(0), "q", batch);
        _xt_inf_dim(op, "out", "heads", out.shape(1), "q", heads);
        _xt_inf_dim(op, "out", "positions", out.shape(2), "q", seq);
        _xt_inf_dim(op, "a row of out", "elements", out.shape(3), "a row of q", d);
        i32* lp = lengths.data();
        u64 lst = lengths.stride(0);
        for (u64 b = 0; b < batch; b++)
            {
            i32 ln = lp[b * lst];
            if (ln < 0 || (u64)ln > kvLen)
                _xt_inf_fail(op, "sequence ", b, " has ", (u64)ln, " positions, more than the sequences give");
            }
        if (batch == 0 || heads == 0 || seq == 0 || d == 0)
            return;
        u64 r = heads / kvHeads;
        _InfAttnBatchRows* c = new _InfAttnBatchRows();
        c.q = q.data();
        c.qb = q.stride(0);
        c.qh = q.stride(1);
        c.qs = q.stride(2);
        c.qt = q.stride(3);
        c.k = k.data();
        c.kb = k.stride(0);
        c.kh = k.stride(1);
        c.kj = k.stride(2);
        c.kt = k.stride(3);
        c.v = v.data();
        c.vb = v.stride(0);
        c.vh = v.stride(1);
        c.vj = v.stride(2);
        c.vt = v.stride(3);
        c.o = out.data();
        c.ob = out.stride(0);
        c.oh = out.stride(1);
        c.os = out.stride(2);
        c.ot = out.stride(3);
        c.lens = lp;
        c.ls = lst;
        c.kvHeads = kvHeads;
        c.seq = seq;
        c.kvLen = kvLen;
        c.d = d;
        c.group = r;
        c.scale = scale;
        c.causal = causal ? 1 : 0;
        _xt_tensor_run((ParChunk*)c, (i64)(batch * kvHeads * seq), batch * heads * seq * kvLen * d, false);
        }
    static void attention(tensor<f32, 4> out, tensor<f32, 4> q, tensor<f32, 4> k, tensor<f32, 4> v, tensor<i32, 1> lengths, bool causal)
        {
        Inference.attention(out, q, k, v, lengths, causal, 1.0 / Math.sqrt((f32)q.shape(3)));
        }
    static tensor<f32, 4> attention(tensor<f32, 4> q, tensor<f32, 4> k, tensor<f32, 4> v, tensor<i32, 1> lengths, bool causal)
        {
        tensor<f32, 4> out = new tensor<f32, 4>(q.shape(0), q.shape(1), q.shape(2), q.shape(3));
        Inference.attention(out, q, k, v, lengths, causal, 1.0 / Math.sqrt((f32)q.shape(3)));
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

    // ── linear ───────────────────────────────────────────────────────────
    //
    // out [rows, n] = x [rows, k] times the transpose of w [n, k], the layout
    // of a Hugging Face weight ([out features, in features]). An f16 or bf16
    // w is widened to f32 exactly, element by element, so a checkpoint's
    // weights are used where they are mapped, with no f32 copy. The product
    // is ParGemm.skinnyW, the skinny product tensor matmul uses too.
    //
    // By default (accuracy) each output element is the k-ordered chain:
    //
    //     f32 s = +0.0;
    //     for (j = 0; j < k; j++) s = s + x[r, j] * (f32)w[o, j];
    //     out[r, o] = s;
    //
    // With `speed` true and fewer than 16 rows the sum runs in 64 lanes, an
    // order a vector unit runs at its width:
    //
    //     f32 acc[64] = +0.0;
    //     for (j = 0; j < k; j++) acc[j % 64] = acc[j % 64] + x[r, j] * (f32)w[o, j];
    //     f32 s = +0.0;
    //     for (l = 0; l < 64; l++) s = s + acc[l];
    //     out[r, o] = s;
    //
    // Each multiply and add is rounded on its own in both orders. With
    // `speed` true and 16 rows or more, where the CPU has a matrix kernel
    // (arm64 and x86-64, not on iOS, Android or Windows), the weight is
    // widened to f32 (on arm64 a block of its rows at a time, as the kernel
    // reads them) and the product runs in that kernel's tiles, as a tensor's
    // product whose goal is speed does (ParGemm.linearGemm): its
    // order is the kernel's (on arm64 each multiply fused into its add), not
    // the 64 lanes, and can depend on the number of rows. Elsewhere it is
    // the 64 lanes at every size. The GPU forms (ParGemm.matVec) take at
    // most PAR_SKINNY_ROWS rows, so they keep the 64 lanes.
    //
    // `out` may share x's storage (x is then copied first). A w that is the
    // transpose of a weight W [k, n] with contiguous rows (w.transpose() of a
    // [k, n] tensor: w's stride along n is 1) is read where it lies, along
    // W's rows (ParGemm.linearT), with the same sums in the same orders; a w
    // whose rows are not contiguous otherwise is copied once.
    static u64 _extent(u64 rows, u64 rs, u64 cols, u64 cs)
        {
        if (rows == 0 || cols == 0)
            return 0;
        return (rows - 1) * rs + (cols - 1) * cs + 1;
        }
    static tensor<f32, 2> _linX(tensor<f32, 2> out, tensor<f32, 2> x, u64 n, u64 kw)
        {
        u8* op = "Inference.linear";
        _xt_inf_dim(op, "a row of w", "elements", kw, "a row of x", x.shape(1));
        _xt_inf_dim(op, "out", "rows", out.shape(0), "x", x.shape(0));
        _xt_inf_dim(op, "a row of out", "elements", out.shape(1), "w's rows", n);
        f32* xp = x.data();
        f32* op_ = out.data();
        u64 xe = Inference._extent(x.shape(0), x.stride(0), x.shape(1), x.stride(1));
        u64 oe = Inference._extent(out.shape(0), out.stride(0), out.shape(1), out.stride(1));
        bool apart = xe == 0 || oe == 0 || xp + xe <= op_ || op_ + oe <= xp;
        if (x.stride(1) == 1 && apart)
            return x;
        tensor<f32, 2> xc = new tensor<f32, 2>(x.shape(0), x.shape(1));
        xc[.., ..] = x;
        return xc;
        }
    static void _linRun(u32 wt, tensor<f32, 2> out, tensor<f32, 2> xs, pointer w, u64 wr, u64 n, bool speed)
        {
        if (n == 0 || xs.shape(0) == 0)
            return;
#if OS_macos || OS_linux || ARCH_wasm32
        // Through Par.run (ParGemm.matVec), so the GPU may take it (#927):
        // Metal and CUDA have the skinny kernel for its few rows, and WebGPU
        // runs it on wasm32 (#1363).
        i64 m = (i64)xs.shape(0);
        i64 kk = (i64)xs.shape(1);
        i64 yx = (i64)xs.stride(0);
        i64 yc = (i64)out.stride(0);
        i64 jc = (i64)out.stride(1);
        i64 wsz = wt == (u32)0 ? (i64)4 : (i64)2;
        ParGemm.matVec(wt, (pointer)xs.data(), yx, ((m - (i64)1) * yx + kk) * (i64)4,
                       w, (i64)wr, (((i64)n - (i64)1) * (i64)wr + kk) * wsz,
                       (pointer)out.data(), yc, jc, ((m - (i64)1) * yc + ((i64)n - (i64)1) * jc + (i64)1) * (i64)4,
                       m, (i64)n, kk, speed ? (u32)1 : (u32)0);
#else
        ParGemm.skinnyW(wt, (pointer)xs.data(), (i64)0, (i64)xs.stride(0), (i64)1, w, (i64)0, (i64)wr, (i64)1,
                        (pointer)out.data(), (i64)0, (i64)out.stride(0), (i64)out.stride(1),
                        (i64)xs.shape(0), (i64)n, (i64)xs.shape(1), speed ? (u32)1 : (u32)0);
#endif
        }
    // The speed order at 16 rows and more: the matrix kernel's tiles, the
    // weight's element (o, j) at w + o * jw + j * kw. False where there is
    // no matrix kernel or it does not take the product.
    static bool _linGemm(u32 wt, tensor<f32, 2> out, tensor<f32, 2> xs, pointer w, u64 jw, u64 kw, u64 n)
        {
        if (xs.shape(0) < 16 || n == 0 || xs.shape(1) == 0)
            return false;
        return ParGemm.linearGemm(wt, (pointer)xs.data(), (i64)xs.stride(0), w, (i64)jw, (i64)kw,
                                  (pointer)out.data(), (i64)out.stride(0), (i64)out.stride(1),
                                  (i64)xs.shape(0), (i64)n, (i64)xs.shape(1));
        }
    // w [n, k] the transpose of a W [k, n] whose rows are contiguous: its
    // stride along n 1, along k at least n (and not 1, which skinnyW takes).
    static bool _linT(u64 sn, u64 sk, u64 n)
        {
        return sk != 1 && sn == 1 && sk >= n;
        }
    static void _linTRun(u32 wt, tensor<f32, 2> out, tensor<f32, 2> xs, pointer w, u64 ld, u64 n, bool speed)
        {
        ParGemm.linearT(wt, (pointer)xs.data(), (i64)xs.stride(0), w, (i64)ld,
                        (pointer)out.data(), (i64)out.stride(0), (i64)out.stride(1),
                        (i64)xs.shape(0), (i64)n, (i64)xs.shape(1), speed ? (u32)1 : (u32)0);
        }
    static void linear(tensor<f32, 2> out, tensor<f32, 2> x, tensor<f32, 2> w, bool speed)
        {
        tensor<f32, 2> xs = Inference._linX(out, x, w.shape(0), w.shape(1));
        if (speed && Inference._linGemm((u32)0, out, xs, (pointer)w.data(), w.stride(0), w.stride(1), w.shape(0)))
            return;
        if (Inference._linT(w.stride(0), w.stride(1), w.shape(0)))
            {
            Inference._linTRun((u32)0, out, xs, (pointer)w.data(), w.stride(1), w.shape(0), speed);
            return;
            }
        tensor<f32, 2> wc = w;
        if (w.stride(1) != 1)
            wc = w.copy();
        Inference._linRun((u32)0, out, xs, (pointer)wc.data(), wc.stride(0), w.shape(0), speed);
        }
    static void linear(tensor<f32, 2> out, tensor<f32, 2> x, tensor<bf16, 2> w, bool speed)
        {
        tensor<f32, 2> xs = Inference._linX(out, x, w.shape(0), w.shape(1));
        if (speed && Inference._linGemm((u32)1, out, xs, (pointer)w.data(), w.stride(0), w.stride(1), w.shape(0)))
            return;
        if (Inference._linT(w.stride(0), w.stride(1), w.shape(0)))
            {
            Inference._linTRun((u32)1, out, xs, (pointer)w.data(), w.stride(1), w.shape(0), speed);
            return;
            }
        tensor<bf16, 2> wc = w;
        if (w.stride(1) != 1)
            wc = w.copy();
        Inference._linRun((u32)1, out, xs, (pointer)wc.data(), wc.stride(0), w.shape(0), speed);
        }
    static void linear(tensor<f32, 2> out, tensor<f32, 2> x, tensor<f16, 2> w, bool speed)
        {
        tensor<f32, 2> xs = Inference._linX(out, x, w.shape(0), w.shape(1));
        if (speed && Inference._linGemm((u32)2, out, xs, (pointer)w.data(), w.stride(0), w.stride(1), w.shape(0)))
            return;
        if (Inference._linT(w.stride(0), w.stride(1), w.shape(0)))
            {
            Inference._linTRun((u32)2, out, xs, (pointer)w.data(), w.stride(1), w.shape(0), speed);
            return;
            }
        tensor<f16, 2> wc = w;
        if (w.stride(1) != 1)
            wc = w.copy();
        Inference._linRun((u32)2, out, xs, (pointer)wc.data(), wc.stride(0), w.shape(0), speed);
        }
    static void linear(tensor<f32, 2> out, tensor<f32, 2> x, tensor<f32, 2> w)
        {
        Inference.linear(out, x, w, false);
        }
    static void linear(tensor<f32, 2> out, tensor<f32, 2> x, tensor<bf16, 2> w)
        {
        Inference.linear(out, x, w, false);
        }
    static void linear(tensor<f32, 2> out, tensor<f32, 2> x, tensor<f16, 2> w)
        {
        Inference.linear(out, x, w, false);
        }
    static tensor<f32, 2> linear(tensor<f32, 2> x, tensor<f32, 2> w, bool speed)
        {
        tensor<f32, 2> out = new tensor<f32, 2>(x.shape(0), w.shape(0));
        Inference.linear(out, x, w, speed);
        return out;
        }
    static tensor<f32, 2> linear(tensor<f32, 2> x, tensor<bf16, 2> w, bool speed)
        {
        tensor<f32, 2> out = new tensor<f32, 2>(x.shape(0), w.shape(0));
        Inference.linear(out, x, w, speed);
        return out;
        }
    static tensor<f32, 2> linear(tensor<f32, 2> x, tensor<f16, 2> w, bool speed)
        {
        tensor<f32, 2> out = new tensor<f32, 2>(x.shape(0), w.shape(0));
        Inference.linear(out, x, w, speed);
        return out;
        }
    static tensor<f32, 2> linear(tensor<f32, 2> x, tensor<f32, 2> w)
        {
        return Inference.linear(x, w, false);
        }
    static tensor<f32, 2> linear(tensor<f32, 2> x, tensor<bf16, 2> w)
        {
        return Inference.linear(x, w, false);
        }
    static tensor<f32, 2> linear(tensor<f32, 2> x, tensor<f16, 2> w)
        {
        return Inference.linear(x, w, false);
        }

    // swigluLinear: swiglu(linear(x, gate), linear(x, up)) with both
    // products and the activation in one pass (#2213), the bits of those
    // three calls in that order:
    //
    //     out[i, j] = g / (1.0 + Math.exp(-g)) * u
    //         g = linear(x, gate)[i, j], u = linear(x, up)[i, j]
    //
    // gate and up of the same element type (f32, bf16 or f16), both [n, k];
    // `speed` as linear's. Under the default order (accuracy), and under
    // speed below 16 rows, with both weights' rows contiguous in memory
    // (the usual [out, in] layout) and out's columns contiguous, the two
    // products run as ParGemm.swigluW: blocks of outputs (64 with the
    // kernel, 8 with the plain loops), each block's gate products straight
    // into out and its up products into a block of scratch, then the
    // activation per element — the same kernels and loops, and so the same
    // per-output order, as the two linear calls, in one dispatch over the
    // blocks instead of two. Under speed at 16 rows and more on arm64, with
    // both weights' rows running along k (a Hugging Face [out, in] weight as
    // stored), ParGemm.swigluGemm runs both products and the activation in
    // one pass over blocks of the weights' rows by the matrix kernel: each
    // block's gate and up products into two scratch buffers, then swiglu.
    // Otherwise — a weight laid out otherwise (a transposed view, a copy
    // needed), out whose columns are not contiguous, the matrix path on a
    // target other than arm64, or 16 rows and more under speed where the
    // matrix kernel takes the products by another route — it runs the three
    // calls themselves, which is exact everywhere. The GPU's skinny kernel
    // has no two-weight form: the fused skinny path is the CPU's, and the
    // GPU's orders match the CPU's for the same `speed`, so the result is
    // the same bits whichever device the three calls would have used.
    // `out` may share x's storage (x is then copied first), as linear's.
    static void _swiCheck(tensor<f32, 2> out, tensor<f32, 2> x, u64 gr, u64 gc, u64 ur, u64 uc)
        {
        u8* op = "Inference.swigluLinear";
        _xt_inf_dim(op, "a row of gate", "elements", gc, "a row of x", x.shape(1));
        _xt_inf_dim(op, "a row of up", "elements", uc, "a row of gate", gc);
        _xt_inf_dim(op, "up", "rows", ur, "gate", gr);
        _xt_inf_dim(op, "out", "rows", out.shape(0), "x", x.shape(0));
        _xt_inf_dim(op, "a row of out", "elements", out.shape(1), "gate's rows", gr);
        }
    static bool _swiGemm(u32 wt, tensor<f32, 2> out, tensor<f32, 2> xs,
                         pointer wg, u64 jwg, u64 kwg, pointer wu, u64 jwu, u64 kwu, u64 n)
        {
        if (kwg != (u64)1 || kwu != (u64)1)
            return false;
        return ParGemm.swigluGemm(wt, (pointer)xs.data(), (i64)xs.stride(0), wg, (i64)jwg, wu, (i64)jwu,
                                  (pointer)out.data(), (i64)out.stride(0), (i64)out.stride(1),
                                  (i64)xs.shape(0), (i64)n, (i64)xs.shape(1));
        }
    static bool _swiRun(u32 wt, tensor<f32, 2> out, tensor<f32, 2> xs,
                        pointer wg, u64 jwg, u64 kwg, pointer wu, u64 jwu, u64 kwu, u64 n, bool speed)
        {
        if (kwg != (u64)1 || kwu != (u64)1)
            return false;
        return ParGemm.swigluW(wt, (pointer)xs.data(), (i64)0, (i64)xs.stride(0), (i64)1,
                               wg, (i64)0, (i64)jwg, wu, (i64)0, (i64)jwu,
                               (pointer)out.data(), (i64)0, (i64)out.stride(0), (i64)out.stride(1),
                               (i64)xs.shape(0), (i64)n, (i64)xs.shape(1), speed ? (u32)1 : (u32)0);
        }
    static void swigluLinear(tensor<f32, 2> out, tensor<f32, 2> x, tensor<f32, 2> gate, tensor<f32, 2> up, bool speed)
        {
        Inference._swiCheck(out, x, gate.shape(0), gate.shape(1), up.shape(0), up.shape(1));
        tensor<f32, 2> xs = Inference._linX(out, x, gate.shape(0), gate.shape(1));
        u64 rows = xs.shape(0);
        u64 n = gate.shape(0);
        u64 kk = xs.shape(1);
        if (n == 0 || rows == 0)
            return;
        if (speed && rows >= 16)
            {
            if (kk > 0 && Inference._swiGemm((u32)0, out, xs, (pointer)gate.data(), gate.stride(0), gate.stride(1),
                                             (pointer)up.data(), up.stride(0), up.stride(1), n))
                return;
            }
        else if (kk > 0 && Inference._swiRun((u32)0, out, xs, (pointer)gate.data(), gate.stride(0), gate.stride(1),
                                            (pointer)up.data(), up.stride(0), up.stride(1), n, speed))
            return;
        tensor<f32, 2> g = Inference.linear(x, gate, speed);
        tensor<f32, 2> u = Inference.linear(x, up, speed);
        Inference.swiglu(out, g, u);
        }
    static void swigluLinear(tensor<f32, 2> out, tensor<f32, 2> x, tensor<bf16, 2> gate, tensor<bf16, 2> up, bool speed)
        {
        Inference._swiCheck(out, x, gate.shape(0), gate.shape(1), up.shape(0), up.shape(1));
        tensor<f32, 2> xs = Inference._linX(out, x, gate.shape(0), gate.shape(1));
        u64 rows = xs.shape(0);
        u64 n = gate.shape(0);
        u64 kk = xs.shape(1);
        if (n == 0 || rows == 0)
            return;
        if (speed && rows >= 16)
            {
            if (kk > 0 && Inference._swiGemm((u32)1, out, xs, (pointer)gate.data(), gate.stride(0), gate.stride(1),
                                             (pointer)up.data(), up.stride(0), up.stride(1), n))
                return;
            }
        else if (kk > 0 && Inference._swiRun((u32)1, out, xs, (pointer)gate.data(), gate.stride(0), gate.stride(1),
                                            (pointer)up.data(), up.stride(0), up.stride(1), n, speed))
            return;
        tensor<f32, 2> g = Inference.linear(x, gate, speed);
        tensor<f32, 2> u = Inference.linear(x, up, speed);
        Inference.swiglu(out, g, u);
        }
    static void swigluLinear(tensor<f32, 2> out, tensor<f32, 2> x, tensor<f16, 2> gate, tensor<f16, 2> up, bool speed)
        {
        Inference._swiCheck(out, x, gate.shape(0), gate.shape(1), up.shape(0), up.shape(1));
        tensor<f32, 2> xs = Inference._linX(out, x, gate.shape(0), gate.shape(1));
        u64 rows = xs.shape(0);
        u64 n = gate.shape(0);
        u64 kk = xs.shape(1);
        if (n == 0 || rows == 0)
            return;
        if (speed && rows >= 16)
            {
            if (kk > 0 && Inference._swiGemm((u32)2, out, xs, (pointer)gate.data(), gate.stride(0), gate.stride(1),
                                             (pointer)up.data(), up.stride(0), up.stride(1), n))
                return;
            }
        else if (kk > 0 && Inference._swiRun((u32)2, out, xs, (pointer)gate.data(), gate.stride(0), gate.stride(1),
                                            (pointer)up.data(), up.stride(0), up.stride(1), n, speed))
            return;
        tensor<f32, 2> g = Inference.linear(x, gate, speed);
        tensor<f32, 2> u = Inference.linear(x, up, speed);
        Inference.swiglu(out, g, u);
        }
    static void swigluLinear(tensor<f32, 2> out, tensor<f32, 2> x, tensor<f32, 2> gate, tensor<f32, 2> up)
        {
        Inference.swigluLinear(out, x, gate, up, false);
        }
    static void swigluLinear(tensor<f32, 2> out, tensor<f32, 2> x, tensor<bf16, 2> gate, tensor<bf16, 2> up)
        {
        Inference.swigluLinear(out, x, gate, up, false);
        }
    static void swigluLinear(tensor<f32, 2> out, tensor<f32, 2> x, tensor<f16, 2> gate, tensor<f16, 2> up)
        {
        Inference.swigluLinear(out, x, gate, up, false);
        }
    static tensor<f32, 2> swigluLinear(tensor<f32, 2> x, tensor<f32, 2> gate, tensor<f32, 2> up, bool speed)
        {
        tensor<f32, 2> out = new tensor<f32, 2>(x.shape(0), gate.shape(0));
        Inference.swigluLinear(out, x, gate, up, speed);
        return out;
        }
    static tensor<f32, 2> swigluLinear(tensor<f32, 2> x, tensor<bf16, 2> gate, tensor<bf16, 2> up, bool speed)
        {
        tensor<f32, 2> out = new tensor<f32, 2>(x.shape(0), gate.shape(0));
        Inference.swigluLinear(out, x, gate, up, speed);
        return out;
        }
    static tensor<f32, 2> swigluLinear(tensor<f32, 2> x, tensor<f16, 2> gate, tensor<f16, 2> up, bool speed)
        {
        tensor<f32, 2> out = new tensor<f32, 2>(x.shape(0), gate.shape(0));
        Inference.swigluLinear(out, x, gate, up, speed);
        return out;
        }
    static tensor<f32, 2> swigluLinear(tensor<f32, 2> x, tensor<f32, 2> gate, tensor<f32, 2> up)
        {
        return Inference.swigluLinear(x, gate, up, false);
        }
    static tensor<f32, 2> swigluLinear(tensor<f32, 2> x, tensor<bf16, 2> gate, tensor<bf16, 2> up)
        {
        return Inference.swigluLinear(x, gate, up, false);
        }
    static tensor<f32, 2> swigluLinear(tensor<f32, 2> x, tensor<f16, 2> gate, tensor<f16, 2> up)
        {
        return Inference.swigluLinear(x, gate, up, false);
        }

    // ── l2Norm, rmsNormGated, sigmoid ────────────────────────────────────
    //
    // l2Norm: each row of x [rows, n] divided by its length,
    //
    //     f32 ss = 0.0;
    //     for (k = 0; k < n; k++) ss = ss + x[i, k] * x[i, k];
    //     f32 r = 1.0 / Math.sqrt(ss + eps);
    //     for (k = 0; k < n; k++) out[i, k] = x[i, k] * r;
    //
    // rmsNormGated: rmsNorm's row scale r (as rmsNorm computes it), then
    //
    //     out[i, k] = x[i, k] * r * (f32)weight[k] * (gate[i, k] / (1.0 + Math.exp(-gate[i, k])))
    //
    // the output norm of a gated DeltaNet layer. sigmoid: 1.0 / (1.0 +
    // Math.exp(-x)), an attention output gate. `out` may be x.
    static void l2Norm(tensor<f32, 2> out, tensor<f32, 2> x, f32 eps)
        {
        u64 rows = x.shape(0);
        u64 n = x.shape(1);
        _xt_inf_dim("Inference.l2Norm", "out", "rows", out.shape(0), "x", rows);
        _xt_inf_dim("Inference.l2Norm", "a row of out", "elements", out.shape(1), "a row of x", n);
        if (n == 0 || rows == 0)
            return;
        tensor<f32, 2> r = new tensor<f32, 2>(rows, 1);
        _InfRmsRows* c = new _InfRmsRows();
        c.x = x.data();
        c.xr = x.stride(0);
        c.xc = x.stride(1);
        c.r = r.data();
        c.n = n;
        c.eps = eps;
        c.l2 = 1;
        _xt_tensor_run((ParChunk*)c, (i64)rows, rows * n, false);
        out[.., ..] = x * r;
        }
    static tensor<f32, 2> l2Norm(tensor<f32, 2> x, f32 eps)
        {
        tensor<f32, 2> out = new tensor<f32, 2>(x.shape(0), x.shape(1));
        Inference.l2Norm(out, x, eps);
        return out;
        }
    static void _gateCheck(tensor<f32, 2> x, tensor<f32, 2> gate)
        {
        _xt_inf_dim("Inference.rmsNormGated", "gate", "rows", gate.shape(0), "x", x.shape(0));
        _xt_inf_dim("Inference.rmsNormGated", "a row of gate", "elements", gate.shape(1), "a row of x", x.shape(1));
        }
    static void rmsNormGated(tensor<f32, 2> out, tensor<f32, 2> x, tensor<f32, 1> weight, tensor<f32, 2> gate, f32 eps)
        {
        Inference._gateCheck(x, gate);
        tensor<f32, 2> r = Inference._rmsScale(out, x, weight.shape(0), eps);
        out[.., ..] = x * r * weight * (gate / (1.0 + Math.exp(-gate)));
        }
    static void rmsNormGated(tensor<f32, 2> out, tensor<f32, 2> x, tensor<bf16, 1> weight, tensor<f32, 2> gate, f32 eps)
        {
        Inference._gateCheck(x, gate);
        tensor<f32, 2> r = Inference._rmsScale(out, x, weight.shape(0), eps);
        out[.., ..] = x * r * weight * (gate / (1.0 + Math.exp(-gate)));
        }
    static tensor<f32, 2> rmsNormGated(tensor<f32, 2> x, tensor<f32, 1> weight, tensor<f32, 2> gate, f32 eps)
        {
        tensor<f32, 2> out = new tensor<f32, 2>(x.shape(0), x.shape(1));
        Inference.rmsNormGated(out, x, weight, gate, eps);
        return out;
        }
    static tensor<f32, 2> rmsNormGated(tensor<f32, 2> x, tensor<bf16, 1> weight, tensor<f32, 2> gate, f32 eps)
        {
        tensor<f32, 2> out = new tensor<f32, 2>(x.shape(0), x.shape(1));
        Inference.rmsNormGated(out, x, weight, gate, eps);
        return out;
        }
    static void sigmoid(tensor<f32, 2> out, tensor<f32, 2> x)
        {
        out[.., ..] = 1.0 / (1.0 + Math.exp(-x));
        }
    static tensor<f32, 2> sigmoid(tensor<f32, 2> x)
        {
        return 1.0 / (1.0 + Math.exp(-x));
        }

    // ── causalConv ───────────────────────────────────────────────────────
    //
    // A depthwise causal convolution over time, one position after another:
    // x and out [seq, channels], weight [channels, width], and state
    // [channels, width - 1] holding each channel's previous width - 1
    // inputs, oldest first (zero before the first position). For each
    // position s, each channel c:
    //
    //     f32 a = 0.0;
    //     for (j = 0; j < width - 1; j++) a = a + state[c, j] * weight[c, j];
    //     a = a + x[s, c] * weight[c, width - 1];
    //     state[c, ..] moves one place towards 0 and takes x[s, c] last;
    //     out[s, c] = a;
    //
    // so a run over a prompt and the same positions one at a time give the
    // same bits, and the state carries on to the next call. A checkpoint's
    // [channels, 1, width] weight is viewed as [channels, width]. `out` may be
    // x. The activation (silu in a gated DeltaNet layer) is the caller's.
    static void causalConv(tensor<f32, 2> out, tensor<f32, 2> x, tensor<f32, 2> weight, tensor<f32, 2> state)
        {
        u8* op = "Inference.causalConv";
        u64 seq = x.shape(0);
        u64 ch = x.shape(1);
        u64 width = weight.shape(1);
        _xt_inf_dim(op, "weight", "channels", weight.shape(0), "x", ch);
        if (width == 0)
            _xt_inf_fail(op, "the weight has ", 0, " taps for each of ", ch, " channels; it needs at least 1");
        _xt_inf_dim(op, "state", "channels", state.shape(0), "x", ch);
        _xt_inf_dim(op, "a row of state", "elements", state.shape(1), "the weight's width less one", width - 1);
        _xt_inf_dim(op, "out", "positions", out.shape(0), "x", seq);
        _xt_inf_dim(op, "a row of out", "elements", out.shape(1), "a row of x", ch);
        f32* xp = x.data();
        f32* wp = weight.data();
        f32* sp = state.data();
        f32* opp = out.data();
        u64 xs = x.stride(0);
        u64 xc = x.stride(1);
        u64 wr = weight.stride(0);
        u64 wc = weight.stride(1);
        u64 sr = state.stride(0);
        u64 sc = state.stride(1);
        u64 os = out.stride(0);
        u64 oc = out.stride(1);
        u64 last = width - 1;
        for (u64 s = 0; s < seq; s++)
            for (u64 c = 0; c < ch; c++)
                {
                f32* st = sp + c * sr;
                f32* wt = wp + c * wr;
                f32 xv = xp[s * xs + c * xc];
                f32 a = 0.0;
                for (u64 j = 0; j < last; j++)
                    a = a + st[j * sc] * wt[j * wc];
                a = a + xv * wt[last * wc];
                for (u64 j = 0; j + 1 < last; j++)
                    st[j * sc] = st[(j + 1) * sc];
                if (last > 0)
                    st[(last - 1) * sc] = xv;
                opp[s * os + c * oc] = a;
                }
        }
    static void causalConv(tensor<f32, 2> out, tensor<f32, 2> x, tensor<bf16, 2> weight, tensor<f32, 2> state)
        {
        tensor<f32, 2> wf = new tensor<f32, 2>(weight.shape(0), weight.shape(1));
        wf[.., ..] = weight;
        Inference.causalConv(out, x, wf, state);
        }
    static tensor<f32, 2> causalConv(tensor<f32, 2> x, tensor<f32, 2> weight, tensor<f32, 2> state)
        {
        tensor<f32, 2> out = new tensor<f32, 2>(x.shape(0), x.shape(1));
        Inference.causalConv(out, x, weight, state);
        return out;
        }
    static tensor<f32, 2> causalConv(tensor<f32, 2> x, tensor<bf16, 2> weight, tensor<f32, 2> state)
        {
        tensor<f32, 2> out = new tensor<f32, 2>(x.shape(0), x.shape(1));
        Inference.causalConv(out, x, weight, state);
        return out;
        }
    // causalConv over a batch of right-padded sequences: x and out [batch,
    // seq, channels], weight [channels, width], state [batch, channels,
    // width - 1], lengths [batch] the valid positions (0 to seq). Each
    // sequence runs its positions in order as causalConv does; positions past
    // its length leave its state alone and are written zeros.
    static void causalConv(tensor<f32, 3> out, tensor<f32, 3> x, tensor<f32, 2> weight, tensor<f32, 3> state, tensor<i32, 1> lengths)
        {
        u8* op = "Inference.causalConv";
        u64 batch = x.shape(0);
        u64 seq = x.shape(1);
        u64 ch = x.shape(2);
        u64 width = weight.shape(1);
        _xt_inf_dim(op, "weight", "channels", weight.shape(0), "x", ch);
        if (width == 0)
            _xt_inf_fail(op, "the weight has ", 0, " taps for each of ", ch, " channels; it needs at least 1");
        _xt_inf_dim(op, "state", "batches", state.shape(0), "x", batch);
        _xt_inf_dim(op, "state", "channels", state.shape(1), "x", ch);
        _xt_inf_dim(op, "a row of state", "elements", state.shape(2), "the weight's width less one", width - 1);
        _xt_inf_dim(op, "out", "batches", out.shape(0), "x", batch);
        _xt_inf_dim(op, "out", "positions", out.shape(1), "x", seq);
        _xt_inf_dim(op, "a row of out", "elements", out.shape(2), "a row of x", ch);
        _xt_inf_dim(op, "lengths", "elements", lengths.shape(0), "x's batch", batch);
        i32* lp = lengths.data();
        u64 lst = lengths.stride(0);
        for (u64 b = 0; b < batch; b++)
            {
            i32 ln = lp[b * lst];
            if (ln < 0 || (u64)ln > seq)
                _xt_inf_fail(op, "sequence ", b, " has ", (u64)ln, " positions, more than the sequences give");
            }
        for (u64 b = 0; b < batch; b++)
            {
            u64 n = (u64)lp[b * lst];
            if (n < seq)
                out[b, n..seq, ..] = 0.0;
            if (n == 0)
                continue;
            Inference.causalConv(out[b, 0..n, ..], x[b, 0..n, ..], weight, state[b, .., ..]);
            }
        }
    static void causalConv(tensor<f32, 3> out, tensor<f32, 3> x, tensor<bf16, 2> weight, tensor<f32, 3> state, tensor<i32, 1> lengths)
        {
        tensor<f32, 2> wf = new tensor<f32, 2>(weight.shape(0), weight.shape(1));
        wf[.., ..] = weight;
        Inference.causalConv(out, x, wf, state, lengths);
        }
    static tensor<f32, 3> causalConv(tensor<f32, 3> x, tensor<f32, 2> weight, tensor<f32, 3> state, tensor<i32, 1> lengths)
        {
        tensor<f32, 3> out = new tensor<f32, 3>(x.shape(0), x.shape(1), x.shape(2));
        Inference.causalConv(out, x, weight, state, lengths);
        return out;
        }
    static tensor<f32, 3> causalConv(tensor<f32, 3> x, tensor<bf16, 2> weight, tensor<f32, 3> state, tensor<i32, 1> lengths)
        {
        tensor<f32, 3> out = new tensor<f32, 3>(x.shape(0), x.shape(1), x.shape(2));
        Inference.causalConv(out, x, weight, state, lengths);
        return out;
        }

    // ── deltaRule ────────────────────────────────────────────────────────
    //
    // One position of a gated DeltaNet layer's recurrence. q and k [keyHeads,
    // dk], v and out [valueHeads, dv], g and beta [valueHeads], state
    // [valueHeads, dk, dv]; valueHeads is a multiple of keyHeads, and value
    // head h reads key head h / (valueHeads / keyHeads). g is the log of the
    // decay (exp(g) multiplies the state), beta the write strength. For head
    // h, S = state[h], kq its key head:
    //
    //     f32 e = Math.exp(g[h]);
    //     S[i, j] = S[i, j] * e;
    //     kv[j] = sum over i in order, from +0.0, of S[i, j] * k[kq, i];
    //     d[j] = (v[h, j] - kv[j]) * beta[h];
    //     S[i, j] = S[i, j] + k[kq, i] * d[j];
    //     out[h, j] = sum over i in order, from +0.0, of S[i, j] * q[kq, i];
    //
    // The state is updated in place. q and k arrive as the layer uses them
    // (Qwen3.5 and Qwen3-Next divide each by its length and q by
    // sqrt(dk) first). One work item is one value head, on the CPU's threads.
    static void deltaRule(tensor<f32, 2> out, tensor<f32, 2> q, tensor<f32, 2> k, tensor<f32, 2> v, tensor<f32, 1> g, tensor<f32, 1> beta, tensor<f32, 3> state)
        {
        u8* op = "Inference.deltaRule";
        u64 kh = k.shape(0);
        u64 dk = k.shape(1);
        u64 vh = v.shape(0);
        u64 dv = v.shape(1);
        if (kh == 0 || vh % kh != 0)
            _xt_inf_fail(op, "v has ", vh, " heads, which is not a multiple of k's ", kh, "");
        _xt_inf_dim(op, "q", "heads", q.shape(0), "k", kh);
        _xt_inf_dim(op, "a row of q", "elements", q.shape(1), "a row of k", dk);
        _xt_inf_dim(op, "g", "elements", g.shape(0), "v's heads", vh);
        _xt_inf_dim(op, "beta", "elements", beta.shape(0), "v's heads", vh);
        _xt_inf_dim(op, "state", "heads", state.shape(0), "v", vh);
        _xt_inf_dim(op, "state", "rows", state.shape(1), "a row of k", dk);
        _xt_inf_dim(op, "a row of state", "elements", state.shape(2), "a row of v", dv);
        _xt_inf_dim(op, "out", "heads", out.shape(0), "v", vh);
        _xt_inf_dim(op, "a row of out", "elements", out.shape(1), "a row of v", dv);
        if (vh == 0 || dv == 0)
            return;
        _InfDeltaRows* c = new _InfDeltaRows();
        c.q = q.data();
        c.qh = q.stride(0);
        c.qt = q.stride(1);
        c.k = k.data();
        c.kh = k.stride(0);
        c.kt = k.stride(1);
        c.v = v.data();
        c.vh = v.stride(0);
        c.vt = v.stride(1);
        c.g = g.data();
        c.gs = g.stride(0);
        c.beta = beta.data();
        c.bs = beta.stride(0);
        c.s = state.data();
        c.sh = state.stride(0);
        c.si = state.stride(1);
        c.sj = state.stride(2);
        c.o = out.data();
        c.oh = out.stride(0);
        c.ot = out.stride(1);
        c.dk = dk;
        c.dv = dv;
        c.group = vh / kh;
        _xt_tensor_run((ParChunk*)c, (i64)vh, vh * dk * dv * 4, false);
        }
    static tensor<f32, 2> deltaRule(tensor<f32, 2> q, tensor<f32, 2> k, tensor<f32, 2> v, tensor<f32, 1> g, tensor<f32, 1> beta, tensor<f32, 3> state)
        {
        tensor<f32, 2> out = new tensor<f32, 2>(v.shape(0), v.shape(1));
        Inference.deltaRule(out, q, k, v, g, beta, state);
        return out;
        }
    // A run of positions of the delta rule, for prefill: out and v [seq,
    // valueHeads, dv], q and k [seq, keyHeads, dk], g and beta [seq,
    // valueHeads], state [valueHeads, dk, dv]. The positions run in order,
    // each with the one-position deltaRule's arithmetic and the state updated
    // in place, so a run and the same positions one at a time give the same
    // bits, and the next call carries on.
    static void deltaRule(tensor<f32, 3> out, tensor<f32, 3> q, tensor<f32, 3> k, tensor<f32, 3> v, tensor<f32, 2> g, tensor<f32, 2> beta, tensor<f32, 3> state)
        {
        u8* op = "Inference.deltaRule";
        u64 seq = q.shape(0);
        u64 kh = k.shape(1);
        u64 dk = k.shape(2);
        u64 vh = v.shape(1);
        u64 dv = v.shape(2);
        if (kh == 0 || vh % kh != 0)
            _xt_inf_fail(op, "v has ", vh, " heads, which is not a multiple of k's ", kh, "");
        _xt_inf_dim(op, "q", "key heads", q.shape(1), "k", kh);
        _xt_inf_dim(op, "a row of q", "elements", q.shape(2), "a row of k", dk);
        _xt_inf_dim(op, "k", "positions", k.shape(0), "q", seq);
        _xt_inf_dim(op, "v", "positions", v.shape(0), "q", seq);
        _xt_inf_dim(op, "g", "positions", g.shape(0), "q", seq);
        _xt_inf_dim(op, "a row of g", "elements", g.shape(1), "v's heads", vh);
        _xt_inf_dim(op, "beta", "positions", beta.shape(0), "q", seq);
        _xt_inf_dim(op, "a row of beta", "elements", beta.shape(1), "v's heads", vh);
        _xt_inf_dim(op, "state", "heads", state.shape(0), "v", vh);
        _xt_inf_dim(op, "state", "rows", state.shape(1), "a row of k", dk);
        _xt_inf_dim(op, "a row of state", "elements", state.shape(2), "a row of v", dv);
        _xt_inf_dim(op, "out", "positions", out.shape(0), "q", seq);
        _xt_inf_dim(op, "out", "heads", out.shape(1), "v", vh);
        _xt_inf_dim(op, "a row of out", "elements", out.shape(2), "a row of v", dv);
        if (seq == 0 || vh == 0 || dv == 0)
            return;
        _InfDeltaSeqRows* c = new _InfDeltaSeqRows();
        c.q = q.data();
        c.qb = 0;
        c.qs = q.stride(0);
        c.qh = q.stride(1);
        c.qt = q.stride(2);
        c.k = k.data();
        c.kb = 0;
        c.ks = k.stride(0);
        c.kh = k.stride(1);
        c.kt = k.stride(2);
        c.v = v.data();
        c.vb = 0;
        c.vs = v.stride(0);
        c.vh = v.stride(1);
        c.vt = v.stride(2);
        c.g = g.data();
        c.gb = 0;
        c.gs = g.stride(0);
        c.gv = g.stride(1);
        c.beta = beta.data();
        c.bb = 0;
        c.bs = beta.stride(0);
        c.bv = beta.stride(1);
        c.s = state.data();
        c.sb = 0;
        c.sh = state.stride(0);
        c.si = state.stride(1);
        c.sj = state.stride(2);
        c.o = out.data();
        c.ob = 0;
        c.os = out.stride(0);
        c.oh = out.stride(1);
        c.ot = out.stride(2);
        c.lens = (i32*)0;
        c.ls = 0;
        c.seq = seq;
        c.dk = dk;
        c.dv = dv;
        c.group = vh / kh;
        c.heads = vh;
        _xt_tensor_run((ParChunk*)c, (i64)vh, seq * vh * dk * dv * 4, false);
        }
    static tensor<f32, 3> deltaRule(tensor<f32, 3> q, tensor<f32, 3> k, tensor<f32, 3> v, tensor<f32, 2> g, tensor<f32, 2> beta, tensor<f32, 3> state)
        {
        tensor<f32, 3> out = new tensor<f32, 3>(q.shape(0), v.shape(1), v.shape(2));
        Inference.deltaRule(out, q, k, v, g, beta, state);
        return out;
        }
    // The delta rule over a batch of right-padded sequences: out and v
    // [batch, seq, valueHeads, dv], q and k [batch, seq, keyHeads, dk], g
    // and beta [batch, seq, valueHeads], state [batch, valueHeads, dk, dv],
    // lengths [batch] the valid positions (0 to seq). Each sequence runs its
    // positions in order with the one-position rule's arithmetic; positions
    // past its length leave its state alone and are written zeros.
    static void deltaRule(tensor<f32, 4> out, tensor<f32, 4> q, tensor<f32, 4> k, tensor<f32, 4> v, tensor<f32, 3> g, tensor<f32, 3> beta, tensor<i32, 1> lengths, tensor<f32, 4> state)
        {
        u8* op = "Inference.deltaRule";
        u64 batch = q.shape(0);
        u64 seq = q.shape(1);
        u64 kh = k.shape(2);
        u64 dk = k.shape(3);
        u64 vh = v.shape(2);
        u64 dv = v.shape(3);
        if (kh == 0 || vh % kh != 0)
            _xt_inf_fail(op, "v has ", vh, " heads, which is not a multiple of k's ", kh, "");
        _xt_inf_dim(op, "k", "batches", k.shape(0), "q", batch);
        _xt_inf_dim(op, "k", "positions", k.shape(1), "q", seq);
        _xt_inf_dim(op, "q", "key heads", q.shape(2), "k", kh);
        _xt_inf_dim(op, "a row of q", "elements", q.shape(3), "a row of k", dk);
        _xt_inf_dim(op, "v", "batches", v.shape(0), "q", batch);
        _xt_inf_dim(op, "v", "positions", v.shape(1), "q", seq);
        _xt_inf_dim(op, "g", "batches", g.shape(0), "q", batch);
        _xt_inf_dim(op, "g", "positions", g.shape(1), "q", seq);
        _xt_inf_dim(op, "g", "heads", g.shape(2), "v", vh);
        _xt_inf_dim(op, "beta", "batches", beta.shape(0), "q", batch);
        _xt_inf_dim(op, "beta", "positions", beta.shape(1), "q", seq);
        _xt_inf_dim(op, "beta", "heads", beta.shape(2), "v", vh);
        _xt_inf_dim(op, "lengths", "elements", lengths.shape(0), "q's batch", batch);
        _xt_inf_dim(op, "state", "batches", state.shape(0), "q", batch);
        _xt_inf_dim(op, "state", "heads", state.shape(1), "v", vh);
        _xt_inf_dim(op, "state", "rows", state.shape(2), "a row of k", dk);
        _xt_inf_dim(op, "a row of state", "elements", state.shape(3), "a row of v", dv);
        _xt_inf_dim(op, "out", "batches", out.shape(0), "q", batch);
        _xt_inf_dim(op, "out", "positions", out.shape(1), "q", seq);
        _xt_inf_dim(op, "out", "heads", out.shape(2), "v", vh);
        _xt_inf_dim(op, "a row of out", "elements", out.shape(3), "a row of v", dv);
        i32* lp = lengths.data();
        u64 lst = lengths.stride(0);
        for (u64 b = 0; b < batch; b++)
            {
            i32 ln = lp[b * lst];
            if (ln < 0 || (u64)ln > seq)
                _xt_inf_fail(op, "sequence ", b, " has ", (u64)ln, " positions, more than the sequences give");
            }
        if (batch == 0 || seq == 0 || vh == 0 || dv == 0)
            return;
        _InfDeltaSeqRows* c = new _InfDeltaSeqRows();
        c.q = q.data();
        c.qb = q.stride(0);
        c.qs = q.stride(1);
        c.qh = q.stride(2);
        c.qt = q.stride(3);
        c.k = k.data();
        c.kb = k.stride(0);
        c.ks = k.stride(1);
        c.kh = k.stride(2);
        c.kt = k.stride(3);
        c.v = v.data();
        c.vb = v.stride(0);
        c.vs = v.stride(1);
        c.vh = v.stride(2);
        c.vt = v.stride(3);
        c.g = g.data();
        c.gb = g.stride(0);
        c.gs = g.stride(1);
        c.gv = g.stride(2);
        c.beta = beta.data();
        c.bb = beta.stride(0);
        c.bs = beta.stride(1);
        c.bv = beta.stride(2);
        c.s = state.data();
        c.sb = state.stride(0);
        c.sh = state.stride(1);
        c.si = state.stride(2);
        c.sj = state.stride(3);
        c.o = out.data();
        c.ob = out.stride(0);
        c.os = out.stride(1);
        c.oh = out.stride(2);
        c.ot = out.stride(3);
        c.lens = lp;
        c.ls = lst;
        c.seq = seq;
        c.dk = dk;
        c.dv = dv;
        c.group = vh / kh;
        c.heads = vh;
        _xt_tensor_run((ParChunk*)c, (i64)(batch * vh), batch * seq * vh * dk * dv * 4, false);
        }
    static tensor<f32, 4> deltaRule(tensor<f32, 4> q, tensor<f32, 4> k, tensor<f32, 4> v, tensor<f32, 3> g, tensor<f32, 3> beta, tensor<i32, 1> lengths, tensor<f32, 4> state)
        {
        tensor<f32, 4> out = new tensor<f32, 4>(q.shape(0), q.shape(1), v.shape(2), v.shape(3));
        Inference.deltaRule(out, q, k, v, g, beta, lengths, state);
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
