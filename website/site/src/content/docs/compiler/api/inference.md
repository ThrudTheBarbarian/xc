---
title: Inference
description: "The operations of a transformer's forward pass and its sampling on tensor<T, R> values: rmsNorm, rotary embeddings, softmax and logSoftmax, log-probabilities, silu and swiglu, grouped-query attention with a KV cache, batched attention, causalConv and the gated DeltaNet over sequences, embedding, projections on stored bf16 weights, and seeded sampling with temperature, top-k and top-p."
---

`Inference` holds the operations a transformer's forward pass is made of, as
static functions on [`tensor<T, R>`](/compiler/language/tensors/) values.
`KVCache` keeps the keys and values of the positions seen so far, `Sampler`
draws the next token from a row of logits, and `SeededRandom` is the
random number generator it draws with.

```c
#import "Inference.xc"     // not in the Foundation umbrella: import it by name
```

## Overview

One attention block of a decode step, for one new token at position `pos`.
The projections are [matrix products](/compiler/language/tensors/#matrix-multiply);
their weights may be `f32` or block-scaled (`tensor<mxfp4, 2>` and the other
MX formats). For `bf16` or `f16` weights as a checkpoint stores them
([out, in]), [linear](#linear) computes `x` times the weight's transpose
without an `f32` copy.

```c
tensor<f32, 2> h = Inference.rmsNorm(x, normWeight, 1e-5);       // [1, 4096]
tensor<f32, 3> q = h.matmul(wq).view(1, 32, 128).permute(1, 0, 2); // [32, 1, 128]
tensor<f32, 3> k = h.matmul(wk).view(1, 8, 128).permute(1, 0, 2);  // [8, 1, 128]
tensor<f32, 3> v = h.matmul(wv).view(1, 8, 128).permute(1, 0, 2);
Inference.ropeHalves(q, pos, 500000.0, 128);
Inference.ropeHalves(k, pos, 500000.0, 128);
cache.append(k, v);
tensor<f32, 3> o = Inference.attention(q, cache.keys(), cache.values(), true);
```

and the last step:

```c
Sampler* sampler = Sampler.withSeed(42);
sampler.setTemperature(0.7);
sampler.setTopP(0.9);
u64 token = sampler.sample(logits);
```

:::note[Availability]
Every target with tensors (all but xt6502).
:::

## Topics

**Exactness** · [The reference loops](#the-reference-loops) · [Where each part runs](#where-each-part-runs)

**Operations** · [rmsNorm](#rmsnorm) · [ropePairs, ropeHalves](#ropepairs-ropehalves) · [positions](#positions) · [softmax](#softmax) · [logSoftmax, logProb](#logsoftmax-logprob) · [silu, swiglu](#silu-swiglu) · [attention](#attention) · [embedding](#embedding) · [argmax](#argmax)

**Gated DeltaNet and projections** · [linear](#linear) · [swigluLinear](#swiglulinear) · [l2Norm](#l2norm) · [rmsNormGated](#rmsnormgated) · [sigmoid](#sigmoid) · [causalConv](#causalconv) · [deltaRule](#deltarule)

**Classes** · [KVCache](#kvcache) · [Sampler](#sampler) · [SeededRandom](#seededrandom)

**Errors and cost** · [Shapes it refuses](#shapes-it-refuses) · [Cost](#cost)

---

## Exactness

### The reference loops

Each operation's result is, bit for bit, what the plain `f32` loop given
under it computes on the same machine: the same operations, each rounded on
its own, in the same order. This holds under the default goal, accuracy. With
`#goal speed` or `-fgoal=speed` the compiler may reorder the sums and fuse a
multiply into an add, so results can differ in their last bits.

`Math.exp`, `Math.sin`, `Math.cos` and `Math.pow` come from each platform's
library, so results can differ in their last bits between platforms, never
between runs.

### Where each part runs

- The element-wise parts are [tensor expressions](/compiler/language/tensors/#expressions):
  rmsNorm's scaling, the rotation of the rotary embeddings, silu and swiglu,
  the embedding's rows, the KV cache's writes. They run where any tensor
  expression runs: on the calling thread under 32768 elements, otherwise on
  the CPU's threads or a GPU as par decides. Under accuracy an expression
  calling `Math.exp` (silu, swiglu) stays on the CPU.
- The row reductions (rmsNorm's sum of squares, softmax, logSoftmax,
  logProb) and attention run on the CPU's threads, a row (or, for attention,
  a query position of a group of heads, of a sequence in the batched form)
  to a thread, each sum in index order. So do linear (the skinny product
  tensor matmul uses) and deltaRule (a value head, of a sequence in the
  batched form, to a work item); causalConv runs on the calling thread.
- argmax and sampling run on the calling thread.

On a GPU the element-wise parts give the CPU's bits; see
[On a GPU](/compiler/language/tensors/#on-a-gpu).

---

## Operations

Most operations come in two forms: one that makes a new tensor for its
result, and one that writes into `out`, a tensor of the result's shape the
caller made, so a loop over tokens allocates nothing. `out` may be a view.

Every operation on rows takes a matrix of tokens: row `i` of `x` is one
token, and each row's result is, bit for bit, what the same call on that row
alone gives (`linear` in its default order, and in its `speed` order below
16 rows; from 16 rows the `speed` order is the matrix kernel's, within its
rounding of the row alone). `rmsNorm`, `l2Norm`,
`rmsNormGated`, `softmax`, `logSoftmax`, `logProb`, `silu`, `swiglu`,
`sigmoid`, `embedding` and the rotary embeddings are used that way to run a
prompt through a layer; `attention`, `causalConv` and `deltaRule` also have
forms over a sequence and over a batch of right-padded sequences below.

### rmsNorm
```c
static tensor<f32, 2> rmsNorm(tensor<f32, 2> x, tensor<f32, 1> weight, f32 eps)
static tensor<f32, 2> rmsNorm(tensor<f32, 2> x, tensor<f16, 1> weight, f32 eps)
static tensor<f32, 2> rmsNorm(tensor<f32, 2> x, tensor<bf16, 1> weight, f32 eps)
static void rmsNorm(tensor<f32, 2> out, tensor<f32, 2> x, tensor<f32, 1> weight, f32 eps)
static void rmsNorm(tensor<f32, 2> out, tensor<f32, 2> x, tensor<f16, 1> weight, f32 eps)
static void rmsNorm(tensor<f32, 2> out, tensor<f32, 2> x, tensor<bf16, 1> weight, f32 eps)
```
Each row of `x` [rows, n] divided by its root mean square and multiplied by
`weight` [n]. An `f16` or `bf16` weight is widened to `f32`, which holds
each of its values. `out` may be `x`. A rank-1 or rank-3 `x` is viewed as
rank 2 first: `x.view(1, n)`.

```c
f32 ss = 0.0;
for (u64 k = 0; k < n; k++)
    ss = ss + x[i, k] * x[i, k];
f32 r = 1.0 / Math.sqrt(ss / (f32)n + eps);
for (u64 k = 0; k < n; k++)
    out[i, k] = x[i, k] * r * (f32)weight[k];
```

### ropePairs, ropeHalves
```c
static void ropePairs(tensor<f32, 3> x, tensor<i32, 1> positions, f32 theta, u64 rotaryDim)
static void ropePairs(tensor<f32, 3> x, u64 start, f32 theta, u64 rotaryDim)
static void ropeHalves(tensor<f32, 3> x, tensor<i32, 1> positions, f32 theta, u64 rotaryDim)
static void ropeHalves(tensor<f32, 3> x, u64 start, f32 theta, u64 rotaryDim)
```
Rotary position embedding, in place. `x` is [heads, seq, d] and row i of
every head is at position `positions[i]`, or `start + i`. The first
`rotaryDim` elements of each row turn in pairs; the others are left as they
are (partial rotary). `rotaryDim` is even and at most d.

The two layouts pair the elements differently:

| Function | Pair p is | Used by |
|---|---|---|
| `ropePairs` | elements 2p and 2p + 1 | GPT-J, the original LLaMA weights |
| `ropeHalves` | elements p and p + rotaryDim / 2 | GPT-NeoX, the Hugging Face LLaMA, Mistral and Qwen weights |

For pair p of row i, with a and b its two elements:

```c
f32 inv = 1.0 / Math.pow(theta, (f32)(2 * p) / (f32)rotaryDim);
f32 angle = (f32)positions[i] * inv;
f32 c = Math.cos(angle);
f32 s = Math.sin(angle);
a2 = a * c - b * s;
b2 = a * s + b * c;
```

The angles are computed on the calling thread; the rotation is two tensor
expressions over views of `x`. `x`'s last dimension must have stride 1 for
`ropePairs`, which views it as pairs.

### positions
```c
static tensor<i32, 1> positions(u64 start, u64 count)
```
`start`, `start + 1`, …, `count` of them: the positions of a run of tokens.

### softmax
```c
static tensor<f32, 2> softmax(tensor<f32, 2> x)
static void softmax(tensor<f32, 2> out, tensor<f32, 2> x)
```
The softmax of each row of `x` [rows, n], with the row's largest element
subtracted first so that no `exp` overflows. `out` may be `x`.

```c
f32 m = x[i, 0];
for (u64 j = 1; j < n; j++)
    if (x[i, j] > m)
        m = x[i, j];
f32 s = 0.0;
for (u64 j = 0; j < n; j++)
    {
    e[j] = Math.exp(x[i, j] - m);
    s = s + e[j];
    }
for (u64 j = 0; j < n; j++)
    out[i, j] = e[j] / s;
```

### logSoftmax, logProb
```c
static tensor<f32, 2> logSoftmax(tensor<f32, 2> x)
static void logSoftmax(tensor<f32, 2> out, tensor<f32, 2> x)
static tensor<f32, 1> logProb(tensor<f32, 2> logits, tensor<i32, 1> ids)
static void logProb(tensor<f32, 1> out, tensor<f32, 2> logits, tensor<i32, 1> ids)
```
`logSoftmax` gives the natural logarithm of `softmax` for each row of `x`
[rows, n], as its plain loop computes it: the row's largest `m`, the sum `s`
of `Math.exp(x[i, j] - m)` from `+0.0`, then

```c
f32 l = Math.ln(s);
out[i, j] = (x[i, j] - m) - l;
```

`out` may be `x`. `logProb` computes one log-probability for each row of
`logits` [rows, vocab] at the token `ids[i]` (0 to vocab − 1; any other id
stops the program with a report): the same `m`, `s` and `l` over the whole
row, then `(logits[i, ids[i]] - m) - l`, without writing the row's other
log-probabilities. `logSoftmax` and `logProb` agree bit for bit on every
entry; a sum of `logProb` over a continuation's positions, from `+0.0` in
token order, is its conditional log-probability.

### silu, swiglu
```c
static tensor<f32, 2> silu(tensor<f32, 2> x)
static void silu(tensor<f32, 2> out, tensor<f32, 2> x)
static tensor<f32, 2> swiglu(tensor<f32, 2> gate, tensor<f32, 2> up)
static void swiglu(tensor<f32, 2> out, tensor<f32, 2> gate, tensor<f32, 2> up)
```
`silu(x)` is `x / (1.0 + Math.exp(-x))`, and `swiglu(gate, up)` is
`gate / (1.0 + Math.exp(-gate)) * up`, element by element: the gate of a
LLaMA-style feed-forward block. Each is one tensor expression, so it reads
its operands once; `up` broadcasts to `gate`. Large negative values give
`-0.0` (`Math.exp` overflows to infinity), and `silu(-infinity)` is NaN.

### attention
```c
static tensor<f32, 3> attention(tensor<f32, 3> q, tensor<f32, 3> k, tensor<f32, 3> v, bool causal)
static void attention(tensor<f32, 3> out, tensor<f32, 3> q, tensor<f32, 3> k, tensor<f32, 3> v, bool causal)
static void attention(tensor<f32, 3> out, tensor<f32, 3> q, tensor<f32, 3> k, tensor<f32, 3> v, bool causal, f32 scale)
static tensor<f32, 4> attention(tensor<f32, 4> q, tensor<f32, 4> k, tensor<f32, 4> v, tensor<i32, 1> lengths, bool causal)
static void attention(tensor<f32, 4> out, tensor<f32, 4> q, tensor<f32, 4> k, tensor<f32, 4> v, tensor<i32, 1> lengths, bool causal)
static void attention(tensor<f32, 4> out, tensor<f32, 4> q, tensor<f32, 4> k, tensor<f32, 4> v, tensor<i32, 1> lengths, bool causal, f32 scale)
```
Scaled dot-product attention. `q` and `out` are [heads, seq, d], `k` and `v`
[kvHeads, kvLen, d]. heads must be a multiple of kvHeads (grouped-query
attention, multi-query when kvHeads is 1); head h reads kv head
h / (heads / kvHeads). The queries are the last seq of the kvLen positions,
so a decode step has seq 1 and a prefill has seq equal to kvLen (a causal
mask over the prompt block), or equal to a block appended to a
[KVCache](#kvcache) (kvLen = cached + seq). With `causal`, query i sees the
keys 0 to kvLen − seq + i. The scale is
`1.0 / Math.sqrt((f32)d)` unless given.

The rank-4 forms take a batch of right-padded sequences: `q` and `out` are
[batch, heads, seq, d], `k` and `v` [batch, kvHeads, kvLen, d], and
`lengths` [batch] gives each sequence's valid positions (0 to kvLen; more
stops the program with a report). Query i of a sequence of length n sees the
keys 0 to i with `causal` or 0 to n − 1 without; a query at or past n writes
zeros. Each query of each sequence is computed as the rank-3 form computes
it, so for example sequence b of length n equals
`attention(q[b, .., 0..n], k[b, .., 0..n], v[b, .., 0..n], causal)` bit for
bit, and a block over a prompt of length n appended to a cache equals n
rank-3 decode calls one token at a time bit for bit.

For query i of head h, reading kv head g, with lim the number of keys it
sees:

```c
for (u64 j = 0; j < lim; j++)
    {
    f32 dot = 0.0;
    for (u64 t = 0; t < d; t++)
        dot = dot + q[h, i, t] * k[g, j, t];
    s[j] = dot * scale;
    }
// s[0 .. lim) becomes its softmax, as softmax computes it
for (u64 t = 0; t < d; t++)
    {
    f32 acc = 0.0;
    for (u64 j = 0; j < lim; j++)
        acc = acc + s[j] * v[g, j, t];
    out[h, i, t] = acc;
    }
```

The work is split over the CPU's threads by query position and kv head:
each work item computes one position for every head that reads one kv head,
so the group's keys and values are read once for all of them. Within an item
the loops run along j for each t when the keys' position stride is 1 (as in
a [KVCache](#kvcache)), and along t for each j when the values' element
stride is 1, so the vectoriser takes them while each sum keeps its order.

### embedding
```c
static tensor<f32, 2> embedding(tensor<f32, 2> table, tensor<i32, 1> ids)
static tensor<f32, 2> embedding(tensor<f16, 2> table, tensor<i32, 1> ids)
static tensor<f32, 2> embedding(tensor<bf16, 2> table, tensor<i32, 1> ids)
static void embedding(tensor<f32, 2> out, tensor<f32, 2> table, tensor<i32, 1> ids)
static void embedding(tensor<f32, 2> out, tensor<f16, 2> table, tensor<i32, 1> ids)
static void embedding(tensor<f32, 2> out, tensor<bf16, 2> table, tensor<i32, 1> ids)
```
Row i of the result is row `ids[i]` of `table` [vocab, dim], widened to
`f32`. An id below 0 or at least vocab stops the program with a report.

### argmax
```c
static u64 argmax(tensor<f32, 1> x)
```
The lowest index holding the largest element. NaN elements are passed over;
a tensor of NaNs, or an empty one, gives 0.

### linear
```c
static tensor<f32, 2> linear(tensor<f32, 2> x, tensor<f32, 2> w)
static tensor<f32, 2> linear(tensor<f32, 2> x, tensor<f16, 2> w)
static tensor<f32, 2> linear(tensor<f32, 2> x, tensor<bf16, 2> w)
static tensor<f32, 2> linear(tensor<f32, 2> x, tensor<f32, 2> w, bool speed)
static tensor<f32, 2> linear(tensor<f32, 2> x, tensor<f16, 2> w, bool speed)
static tensor<f32, 2> linear(tensor<f32, 2> x, tensor<bf16, 2> w, bool speed)
static void linear(tensor<f32, 2> out, tensor<f32, 2> x, tensor<f32, 2> w)
static void linear(tensor<f32, 2> out, tensor<f32, 2> x, tensor<f16, 2> w)
static void linear(tensor<f32, 2> out, tensor<f32, 2> x, tensor<bf16, 2> w)
static void linear(tensor<f32, 2> out, tensor<f32, 2> x, tensor<f32, 2> w, bool speed)
static void linear(tensor<f32, 2> out, tensor<f32, 2> x, tensor<f16, 2> w, bool speed)
static void linear(tensor<f32, 2> out, tensor<f32, 2> x, tensor<bf16, 2> w, bool speed)
```
`x` [rows, k] times the transpose of `w` [n, k], giving [rows, n]: a layer's
projection with its weight laid out as a Hugging Face checkpoint stores it,
output features first. An `f16` or `bf16` weight is widened to `f32` element
by element as the product reads it, so the weights of a
[loaded](/compiler/api/tensor/#load) checkpoint are used where they are
mapped, with no `f32` copy. `out` may share `x`'s storage; `x` is then copied
first, as it is when its elements in a row are not adjacent. A `w` that is
the transpose of a `[k, n]` weight with adjacent elements in its rows
(`W.transpose()`) is read where it lies, along `W`'s rows, with the same sums
in the same order. Any other weight whose elements in a row are not adjacent
is copied once.

The product is the skinny product [tensor matmul](/compiler/language/tensors/)
uses for a few rows. By default each output element is the k-ordered chain,
as under the accuracy goal:

```c
f32 s = 0.0;
for (u64 j = 0; j < k; j++)
    s = s + x[r, j] * (f32)w[o, j];
out[r, o] = s;
```

With `speed` true and fewer than 16 rows the sum runs in 64 lanes, an order
a vector unit runs at its width: product j goes into partial sum j % 64, and
the partial sums are then added in order.

```c
f32 acc[64];                                  // each +0.0
for (u64 j = 0; j < k; j++)
    acc[j % 64] = acc[j % 64] + x[r, j] * (f32)w[o, j];
f32 s = 0.0;
for (u64 l = 0; l < 64; l++)
    s = s + acc[l];
out[r, o] = s;
```

Each multiply and add is rounded on its own in both orders.

From 16 rows, `speed` runs the product as a `tensor` matrix product whose
goal is speed: the weight is widened to `f32`, and the CPU's matrix kernel
computes the sums in its own order (on arm64 each multiply is fused into its
add). The 64-lane result is promised only below 16 rows; from 16 rows the
result is the matrix kernel's, which can depend on the number of rows. On a
target without a matrix kernel (iOS, Android, Windows, wasm32) the 64 lanes
are used at every size. The default order does not change.

On an M4 Max, a
bf16 weight of 17408 × 5120 times one row takes about 1.5 ms by default and
about 1 ms with `speed`. [Qwen35](/compiler/api/qwen35/) uses `speed` unless
its [speed](/compiler/api/qwen35/#speed) field is false.

The product is a [par block](/compiler/language/par/), so the CPU's threads
or a GPU run it as par decides, on every target with a GPU runtime. In a
browser (wasm32) the CPU's share runs on the calling thread, and WebGPU runs
both orders as the skinny kernel, an `f16` or `bf16` weight widened as the
kernel reads it, with the CPU's bits. A GPU takes products of up to 8 rows
of a weight with contiguous rows, which keep the orders above; larger
products and transposed weights run on the CPU.

### swigluLinear
```c
static tensor<f32, 2> swigluLinear(tensor<f32, 2> x, tensor<f32, 2> gate, tensor<f32, 2> up)
static tensor<f32, 2> swigluLinear(tensor<f32, 2> x, tensor<f16, 2> gate, tensor<f16, 2> up)
static tensor<f32, 2> swigluLinear(tensor<f32, 2> x, tensor<bf16, 2> gate, tensor<bf16, 2> up)
static tensor<f32, 2> swigluLinear(tensor<f32, 2> x, tensor<f32, 2> gate, tensor<f32, 2> up, bool speed)
static tensor<f32, 2> swigluLinear(tensor<f32, 2> x, tensor<f16, 2> gate, tensor<f16, 2> up, bool speed)
static tensor<f32, 2> swigluLinear(tensor<f32, 2> x, tensor<bf16, 2> gate, tensor<bf16, 2> up, bool speed)
static void swigluLinear(tensor<f32, 2> out, tensor<f32, 2> x, tensor<f32, 2> gate, tensor<f32, 2> up)
static void swigluLinear(tensor<f32, 2> out, tensor<f32, 2> x, tensor<f16, 2> gate, tensor<f16, 2> up)
static void swigluLinear(tensor<f32, 2> out, tensor<f32, 2> x, tensor<bf16, 2> gate, tensor<bf16, 2> up)
static void swigluLinear(tensor<f32, 2> out, tensor<f32, 2> x, tensor<f32, 2> gate, tensor<f32, 2> up, bool speed)
static void swigluLinear(tensor<f32, 2> out, tensor<f32, 2> x, tensor<f16, 2> gate, tensor<f16, 2> up, bool speed)
static void swigluLinear(tensor<f32, 2> out, tensor<f32, 2> x, tensor<bf16, 2> gate, tensor<bf16, 2> up, bool speed)
```
A gated feed-forward block's two projections and the activation between
them: `swiglu(linear(x, gate), linear(x, up))`, with both products and the
activation in one pass over blocks of outputs. `gate` and `up` are [n, k]
weights of the same element type, `f32`, `f16` or `bf16`; `speed` is
[linear](#linear)'s. Every element of `out` is, bit for bit, what the three
calls give in that order:

```c
tensor<f32, 2> g = Inference.linear(x, gate, speed);
tensor<f32, 2> u = Inference.linear(x, up, speed);
Inference.swiglu(out, g, u);
```

Under the default order, and under `speed` below 16 rows, with both weights
laid out as stored (adjacent elements in each row) and `out`'s columns
adjacent, the two products run as blocks of outputs through the kernels and
loops `linear` uses: each block's gate products are written straight into
`out` and its up products into a block of scratch, and each element is then
replaced by `gate / (1.0 + Math.exp(-gate)) * up`. One dispatch over the
blocks replaces two. From 16 rows under `speed` on arm64, with both weights
laid out as stored, the two products and the activation run in one pass
over blocks of the weights' rows through the matrix kernel, each block's
gate and up products into two scratch buffers. Other cases — a weight as
the transpose of a `[k, n]` tensor, a weight whose elements in a row are not
adjacent, `out` with a column stride other than 1 below 16 rows, 16 rows or
more under `speed` on another target (x86-64's matrix kernel keeps the three
calls' order), or 16 rows or more under `speed` on arm64 where the matrix
kernel takes the weight by another layout — run the three calls, with the
same bits.

The fused paths run on the CPU: a GPU's skinny kernel takes one weight. A
GPU's orders match the CPU's for the same `speed`, so the result has the
same bits whether the three calls would have run on the CPU or a GPU. `out`
may share `x`'s storage, as for `linear`. [Qwen35](/compiler/api/qwen35/)
uses `swigluLinear` for its feed-forward blocks.

### l2Norm
```c
static tensor<f32, 2> l2Norm(tensor<f32, 2> x, f32 eps)
static void l2Norm(tensor<f32, 2> out, tensor<f32, 2> x, f32 eps)
```
Each row of `x` divided by its length. `out` may be `x`.

```c
f32 ss = 0.0;
for (u64 k = 0; k < n; k++)
    ss = ss + x[i, k] * x[i, k];
f32 r = 1.0 / Math.sqrt(ss + eps);
for (u64 k = 0; k < n; k++)
    out[i, k] = x[i, k] * r;
```

### rmsNormGated
```c
static tensor<f32, 2> rmsNormGated(tensor<f32, 2> x, tensor<f32, 1> weight, tensor<f32, 2> gate, f32 eps)
static tensor<f32, 2> rmsNormGated(tensor<f32, 2> x, tensor<bf16, 1> weight, tensor<f32, 2> gate, f32 eps)
static void rmsNormGated(tensor<f32, 2> out, tensor<f32, 2> x, tensor<f32, 1> weight, tensor<f32, 2> gate, f32 eps)
static void rmsNormGated(tensor<f32, 2> out, tensor<f32, 2> x, tensor<bf16, 1> weight, tensor<f32, 2> gate, f32 eps)
```
[rmsNorm](#rmsnorm) multiplied by `silu(gate)`, `gate` of `x`'s shape: the
output norm of a gated DeltaNet layer. With r rmsNorm's scale for row i:

```c
out[i, k] = x[i, k] * r * (f32)weight[k] * (gate[i, k] / (1.0 + Math.exp(-gate[i, k])));
```

### sigmoid
```c
static tensor<f32, 2> sigmoid(tensor<f32, 2> x)
static void sigmoid(tensor<f32, 2> out, tensor<f32, 2> x)
```
`1.0 / (1.0 + Math.exp(-x))`, element by element: the output gate of a gated
attention layer, or a DeltaNet's write strength.

### causalConv
```c
static tensor<f32, 2> causalConv(tensor<f32, 2> x, tensor<f32, 2> weight, tensor<f32, 2> state)
static tensor<f32, 2> causalConv(tensor<f32, 2> x, tensor<bf16, 2> weight, tensor<f32, 2> state)
static void causalConv(tensor<f32, 2> out, tensor<f32, 2> x, tensor<f32, 2> weight, tensor<f32, 2> state)
static void causalConv(tensor<f32, 2> out, tensor<f32, 2> x, tensor<bf16, 2> weight, tensor<f32, 2> state)
static tensor<f32, 3> causalConv(tensor<f32, 3> x, tensor<f32, 2> weight, tensor<f32, 3> state, tensor<i32, 1> lengths)
static tensor<f32, 3> causalConv(tensor<f32, 3> x, tensor<bf16, 2> weight, tensor<f32, 3> state, tensor<i32, 1> lengths)
static void causalConv(tensor<f32, 3> out, tensor<f32, 3> x, tensor<f32, 2> weight, tensor<f32, 3> state, tensor<i32, 1> lengths)
static void causalConv(tensor<f32, 3> out, tensor<f32, 3> x, tensor<bf16, 2> weight, tensor<f32, 3> state, tensor<i32, 1> lengths)
```
A depthwise causal convolution over time. `x` and `out` are [seq, channels],
`weight` [channels, width] (a checkpoint's [channels, 1, width] viewed as
rank 2), and `state` [channels, width − 1] holds each channel's previous
width − 1 inputs, oldest first; a new state is zero. The positions run in
order, each updating the state, so a whole prompt in one call and the same
positions one at a time give the same bits, and the next call carries on.
For each position s and channel c:

```c
f32 a = 0.0;
for (u64 j = 0; j < width - 1; j++)
    a = a + state[c, j] * weight[c, j];
a = a + x[s, c] * weight[c, width - 1];
// state[c, ..] moves one place towards 0 and takes x[s, c] last
out[s, c] = a;
```

The activation is the caller's (silu in a gated DeltaNet layer). `out` may be
`x`.

The rank-3 forms take a batch of right-padded sequences: `x` and `out`
[batch, seq, channels], `state` [batch, channels, width − 1], and `lengths`
[batch] the valid positions (0 to seq). Sequence b runs its first
`lengths[b]` positions as the rank-2 form runs them (with `state[b]`), so the
result and the state match the same sequence run alone bit for bit;
positions past its length leave its state alone and are written zeros.

### deltaRule
```c
static tensor<f32, 2> deltaRule(tensor<f32, 2> q, tensor<f32, 2> k, tensor<f32, 2> v, tensor<f32, 1> g, tensor<f32, 1> beta, tensor<f32, 3> state)
static void deltaRule(tensor<f32, 2> out, tensor<f32, 2> q, tensor<f32, 2> k, tensor<f32, 2> v, tensor<f32, 1> g, tensor<f32, 1> beta, tensor<f32, 3> state)
static tensor<f32, 3> deltaRule(tensor<f32, 3> q, tensor<f32, 3> k, tensor<f32, 3> v, tensor<f32, 2> g, tensor<f32, 2> beta, tensor<f32, 3> state)
static void deltaRule(tensor<f32, 3> out, tensor<f32, 3> q, tensor<f32, 3> k, tensor<f32, 3> v, tensor<f32, 2> g, tensor<f32, 2> beta, tensor<f32, 3> state)
static tensor<f32, 4> deltaRule(tensor<f32, 4> q, tensor<f32, 4> k, tensor<f32, 4> v, tensor<f32, 3> g, tensor<f32, 3> beta, tensor<i32, 1> lengths, tensor<f32, 4> state)
static void deltaRule(tensor<f32, 4> out, tensor<f32, 4> q, tensor<f32, 4> k, tensor<f32, 4> v, tensor<f32, 3> g, tensor<f32, 3> beta, tensor<i32, 1> lengths, tensor<f32, 4> state)
```
One position of a gated DeltaNet layer's recurrence (Qwen3.5, Qwen3-Next).
`q` and `k` are [keyHeads, dk], `v` and `out` [valueHeads, dv], `g` and
`beta` [valueHeads], `state` [valueHeads, dk, dv]. valueHeads is a multiple
of keyHeads, and value head h reads key head h / (valueHeads / keyHeads).
`g` is the log of the decay and `beta` the strength of the write. The state
is updated in place. For head h, with S its state and kq its key head:

```c
f32 e = Math.exp(g[h]);
S[i, j] = S[i, j] * e;                                    // every i, j
kv[j] = sum over i in order, from +0.0, of S[i, j] * k[kq, i];
d[j] = (v[h, j] - kv[j]) * beta[h];
S[i, j] = S[i, j] + k[kq, i] * d[j];
out[h, j] = sum over i in order, from +0.0, of S[i, j] * q[kq, i];
```

`q` and `k` arrive as the layer uses them: Qwen3.5 divides each by its
length ([l2Norm](#l2norm)) and `q` then by sqrt(dk). One work item is one
value head, on the CPU's threads; with a state whose last stride is 1 the
inner loops run along j and the vectoriser takes them.

The rank-3 form runs a sequence: `out` and `v` are [seq, valueHeads, dv],
`q` and `k` [seq, keyHeads, dk], `g` and `beta` [seq, valueHeads], `state`
[valueHeads, dk, dv]. The positions run in order, each with the one-position
rule's arithmetic and the state updated in place, so a run and the same
positions one at a time give the same bits and the next call carries on.
The rank-4 form runs a batch of right-padded sequences: `out` and `v`
[batch, seq, valueHeads, dv], `q` and `k` [batch, seq, keyHeads, dk], `g`
and `beta` [batch, seq, valueHeads], `state` [batch, valueHeads, dk, dv],
and `lengths` [batch] the valid positions (0 to seq). One work item is one
value head of one sequence, on the CPU's threads; positions past a
sequence's length leave its state alone and are written zeros.

---

## Classes

### KVCache

The keys and values of the positions a layer has seen, in two tensors
allocated once: the values as [kvHeads, capacity, d] and the keys as
[kvHeads, d, capacity], each key a column, which is the layout attention
reads fastest. `append` writes new positions after the old ones; `keys()`
and `values()` are views [kvHeads, length, d] of the filled part (the keys a
permuted view), so the cache never copies what it holds as it grows.

```c
static KVCache* withCapacity(u64 kvHeads, u64 capacity, u64 d)
void append(tensor<f32, 3> k, tensor<f32, 3> v)
tensor<f32, 3> keys(void)
tensor<f32, 3> values(void)
u64 length(void)
u64 capacity(void)
void truncate(u64 n)
```

`append` takes k and v of [kvHeads, n, d], the next n positions, and may
read any view (a permuted projection, for instance). Appending past the
capacity stops the program with a report. `truncate(n)` forgets the
positions from n on, to start a new sequence or to roll back.

```c
KVCache* cache = KVCache.withCapacity(8, 4096, 128);
cache.append(k, v);                          // k, v [8, n, 128]
tensor<f32, 3> o = Inference.attention(q, cache.keys(), cache.values(), true);
```

### Sampler

Draws a token from a row of logits [vocab], in these steps:

1. A temperature of 0 (or less, or NaN) gives `Inference.argmax(logits)`,
   and draws no number.
2. Each logit is divided by the temperature, in `f32`, giving z. NaN logits
   are left out.
3. With a top-k above 0, the candidates are the top-k tokens with the
   largest z; of two equal values the lower id comes first. Otherwise every
   token is a candidate.
4. The candidates' probabilities are their softmax, taken in order of their
   ids: m is the largest z, e = `Math.exp(z - m)`, s is the sum of e
   starting at `0.0`, and p = e / s.
5. With a top-p between 0 and 1, the candidates are ordered by p, largest
   first, a tie going to the lower id, and the kept ones are the shortest run
   from the first whose p, summed in that order from 0.0, reach top-p or
   more. A top-p of 0 or less keeps the first of that order; 1 or more keeps
   every candidate.
6. One number u is drawn from the generator, in [0, 1). With t = u × (the
   kept p summed in order of their ids), the token is the first kept
   candidate, in that order, at which the running sum of p exceeds t, or the
   last kept one if rounding leaves none.

Only top-k and top-p order the candidates, and only as far as they need: a
heap of the best k for top-k; for top-p, the candidates whose probabilities
can reach top-p, found by summing the probabilities in buckets of their
leading bits. Temperature alone costs one pass over the logits and one
`Math.exp` for each.

```c
static Sampler* withSeed(u64 seed)
u64 sample(tensor<f32, 1> logits)
u64 filter(tensor<f32, 1> logits)
u64 count(void)
u64 candidate(u64 i)
f32 probability(u64 i)
f32 temperature(void)          void setTemperature(f32 t)     // 1.0 to start
u64 topK(void)                 void setTopK(u64 k)            // 0, off, to start
f32 topP(void)                 void setTopP(f32 p)            // 1.0, off, to start
SeededRandom* random(void)     void setRandom(SeededRandom* r)
```

`sample` runs all six steps. `filter` runs steps 1 to 5 and returns the
number of candidates kept; `candidate(i)` and `probability(i)` then give the
i-th in order of their ids, with its probability from step 4.
A sampler keeps its buffers between calls, so sampling allocates nothing
once the first call has sized them.

The same seed, settings and logits give the same tokens on every machine
where the logits are the same bits.

### SeededRandom

A PCG32 generator (O'Neill's PCG XSH RR, 64-bit state), whose numbers depend
only on the seed and stream:

```c
static SeededRandom* withSeed(u64 seed, u64 stream)
static SeededRandom* withSeed(u64 seed)          // stream 0
u32 nextU32(void)
f32 nextFloat(void)                              // [0, 1), 24 bits
```

```c
u64 old = state;
state = old * 6364136223846793005 + inc;
u32 x = (u32)(((old >> 18) ^ old) >> 27);
u32 rot = (u32)(old >> 59);
return (x >> rot) | (x << ((32 - rot) & 31));
```

`withSeed(seed, stream)` sets `inc` to `stream * 2 + 1` and `state` to 0,
steps once, adds `seed` to `state` and steps again, as the PCG reference's
`pcg32_srandom` does; `withSeed(42, 54)` gives `a15c02b7 7b47f409 ba1d3330 …`
like the reference's demonstration. `nextFloat` is the top 24 bits of
`nextU32` times 2^-24.

---

## Errors and cost

### Shapes it refuses

A shape an operation cannot take stops the program with a report and status
134, as the tensor checks do:

```
=== xcc: tensor shapes that Inference.attention cannot take ===
  heads 6 not a multiple of kv heads 4
  aborting
```

Each operation checks its operands' shapes against each other and against
`out`'s, the head counts of attention and deltaRule, the rotary dimension, a causal mask over fewer keys than queries,
embedding ids outside the table, logProb ids outside the vocabulary, the
batched forms' lengths beyond a sequence's positions, and appending past a
KV cache's capacity.

### Cost

The time of each operation for one decode step of a model with hidden size
4096, 32 heads, 8 kv heads, head dimension 128 and 4096 positions in the
cache, and for a 512-token prefill, on the arm64 macOS machine of the
[performance page](/compiler/performance/) (all its threads, and one). Each
time is the median of 7 to 11 runs, in microseconds, under the default goal.

| Decode step | threads | 1 thread |
|---|---|---|
| `rmsNorm`, [1, 4096], `f32` weight | 9.4 | 9.4 |
| `rmsNorm`, `bf16` weight | 9.8 | 9.6 |
| `ropeHalves`, q [32, 1, 128] and k [8, 1, 128] | 30.6 | 29.1 |
| `ropePairs`, q | 22.6 | 22.1 |
| `softmax`, [32, 4096] | 73 | 312 |
| `swiglu`, [1, 14336] | 22 | 22 |
| `attention`, 32 / 8 heads, 4096 cached positions | 339 | 2451 |
| `KVCache.append`, one position | 6.9 | 6.9 |
| `embedding`, one token from a `bf16` table | 1.2 | 1.2 |
| `argmax`, 128256 logits | 100 | 95 |
| `linear`, [1, 5120] by a `bf16` [17408, 5120] weight | 1111 | 10945 |
| `linear`, the same with an `f32` weight | 1470 | |
| `sample`, temperature 0.7, top-k 40, top-p 0.9 | 370 | 370 |
| `sample`, temperature 1, top-p 0.9 (9912 kept) | 1993 | 2034 |

`linear` reads its 178 MB `bf16` weight at 160 GB/s (the `f32` one at
243 GB/s). The same product as `x.matmul(w.transpose())` with an `f32`
weight takes 15052 µs, and 7383 µs with the weight stored transposed: the
matrix tiles are built for products with many rows.

The decode step's element-wise parts have fewer than 32768 elements, so they
run on the calling thread wherever par would put a larger one. The sampling
rows use random logits spread over 30, flatter than a model's, so top-p keeps
thousands of tokens.

| Prefill, 512 tokens | threads | 1 thread | Metal | Metal, speed |
|---|---|---|---|---|
| `rmsNorm`, [512, 4096] | 674 | 5298 | 1952 | 1646 |
| `ropeHalves`, q [32, 512, 128] | 2576 | 15510 | 5828 | 5952 |
| `softmax`, [256, 4096] | 338 | 2496 | 339 | 338 |
| `swiglu`, [512, 14336] | 1032 | 11322 | 1041 | 1424 |
| `attention`, causal | 27671 | 321525 | 28380 | 31902 |

The Metal columns run with `XC_PAR=gpu`: the element-wise expressions go to
the GPU, and the row reductions and attention stay on the CPU's threads.
Under accuracy `swiglu` calls `Math.exp`, so it stays on the CPU; with
`#goal speed` it runs on the GPU. Where the GPU takes a part, it is slower
than the CPU's threads at these sizes: each expression is one pass over
memory the two share, and a dispatch costs more than the pass.
