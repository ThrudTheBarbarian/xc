---
title: Qwen35
description: "A decoder for the Qwen3.5 text architecture (gated DeltaNet and gated attention layers): a Hugging Face checkpoint loaded from its safetensors shards, one token or a whole prompt at a time, and batched conditional log-probabilities, in f32 on mapped bf16 weights."
---

`Qwen35` runs checkpoints of the Qwen3.5 architecture (`model_type`
`qwen3_5`: Qwen3.5 and its successors with the same layout): a token at a
time (`step`) or a whole prompt as a matrix (`prefill`), and the
log-probability of a continuation after each of many prompts in one batched
pass (`logProbs`). It is built from the
[`Inference`](/compiler/api/inference/) operations and reads the checkpoint
with [`Tensor`](/compiler/api/tensor/).

```c
#import "Qwen35.xc"        // not in the Foundation umbrella: import it by name
```

## Overview

Greedy decoding after a prompt of token ids:

```c
Qwen35* m = Qwen35.load(String.withCString("Qwen3.8-27B"), 4096);
tensor<f32, 1> logits;
for (u64 i = 0; i < n; i++)
    logits = m.step(prompt[i]);
for (u64 t = 0; t < 20; t++)
    {
    u64 next = Inference.argmax(logits);
    Stdio.printf("%d\n", (i32)next);
    logits = m.step(next);
    }
```

`examples/inference/decode.xc` in the compiler's tree is this loop with timing:
`decode <model directory> <tokens> <prompt ids>…`. A
[`Sampler`](/compiler/api/inference/#sampler) draws from the logits instead of
taking the argmax.

A prompt in one pass, then greedy decoding:

```c
tensor<f32, 1> logits = m.prefill(prompt)[n - 1, ..];
for (u64 t = 0; t < 20; t++)
    {
    u64 next = Inference.argmax(logits);
    logits = m.step(next);
    }
```

and the conditional log-probability of a continuation after a prompt, or of
one after each of several prompts at once:

```c
f32 lp = m.logProb(ids, promptLength);       // ids = prompt + continuation
// four right-padded prompts in one pass; results in lp4[0..4)
tensor<f32, 1> lp4 = m.logProbs(idsBatch, lengths, promptLengths);
```

:::note[Availability]
Every target with tensors (all but xt6502). A checkpoint is mapped on macOS,
Linux, Android and Windows; elsewhere each tensor is read into memory, and
files are limited to 2 GB.
:::

## Topics

**Loading** · [load](#load) · [speed](#speed) · [What it reads](#what-it-reads)

**Decoding** · [step](#step) · [prefill](#prefill) · [reset](#reset) · [position](#position) · [The forward pass](#the-forward-pass)

**Log-probabilities** · [logProbs](#logprobs) · [logProb](#logprob)

**Cost** · [Cost](#cost)

---

## Loading

### load
```c
static Qwen35* load(String* dir, u64 capacity) throws
```
The model in directory `dir`: `config.json`, and the safetensors shards that
`model.safetensors.index.json` lists, or `model.safetensors` when there is no
index. `capacity` is the number of positions the attention layers' KV caches
hold. Throws a [`TensorError`](/compiler/api/tensor/#tensorerror) for a file
that cannot be read, a tensor that is missing or has the wrong shape or type,
or a configuration it cannot use, and a [`JSONError`](/compiler/api/json/#jsonerror)
for a `config.json` that is not JSON.

The configuration's sizes are fields of the model: `hidden`, `layerCount`,
`heads`, `kvHeads`, `headDim`, `rotaryDim`, `intermediate`, `vocab`,
`keyHeads`, `valueHeads`, `keyDim`, `valueDim`, `convWidth`, `eps`, `theta`
and `capacity`.

### speed
```c
bool speed
```
The order of every product: true (the default) asks
[linear](/compiler/api/inference/#linear) for its `speed` order, false for
its default order, the k-ordered chains. With `speed` false, `prefill` and
`logProbs` give, row for row, the same bits as `step` one token at a time
on the CPU. With `speed` true they do on blocks of fewer than 16 tokens;
from 16 tokens the products run in the CPU's matrix kernel, whose sums can
differ in their last bits from the 64 lanes `step` uses, so results are
within that kernel's rounding of `step`'s.

### withWeights
```c
static Qwen35* withWeights(String* config, Map<String, Tensor>* weights, u64 capacity) throws
```
The model from the text of its `config.json` and its weights already loaded
(each shard's [Tensor.load](/compiler/api/tensor/#load), merged into one
map): `load` without the files. It throws as `load` does.

### loadResources
```c
static void loadResources(Bundle* b, String* baseUrl, u64 capacity, block done void(Qwen35*, String*))
```
The same files as resources of the [Bundle](/compiler/api/bundle/) `b`:
`config.json`, then `model.safetensors.index.json` and each shard it names
(or `model.safetensors` when the index is not found). Each is the bundle's
installed resource when there is one, else its cached copy, else fetched
from `baseUrl` + `/` + the file's name and kept in the cache
([dataForResourceWithSourceUrl](/compiler/api/bundle/#dataforresourcewithsourceurl)). `done` gets the
model and null, or null and why it could not be loaded. In a browser, where
a page has no files, this is how a model is loaded; it works the same on
every target.

It answers as a fetch does: natively on the fetch's thread, so the program
waits for it; in a browser from the page's event loop after `main` has
returned (or between `main`'s operations; see
[RunLoop on wasm32](/compiler/api/runloop/#on-wasm32)), where a `par` block,
decoding included, can run on WebGPU.

```c
Qwen35.loadResources(Bundle.main(), String.withCString("https://example.org/qwen"), 4096,
    block void(Qwen35* m, String* err) {
        if (m == 0) { Stdio.printf("%s\n", err.cString()); return; }
        u64 next = Inference.argmax(m.step(42));
        });
```

### What it reads

- `config.json`, or its `text_config` in a multimodal checkpoint
  (`Qwen3_5ForConditionalGeneration`): the sizes, `layer_types`,
  `rms_norm_eps`, and `rope_parameters` (`rope_theta`,
  `partial_rotary_factor`).
- The tensors under `model.language_model.` (or `model.` in a text-only
  checkpoint) and `lm_head.weight` (the embedding table when the checkpoint
  has none). Vision tensors and the multi-token prediction head (`mtp.`) are
  not read.
- The projection matrices and the embedding table must be `BF16`. They stay
  in the mapped files, and [linear](/compiler/api/inference/#linear) widens
  each element as it reads it, so memory holds no `f32` copy of them; the
  decoder asks linear for its `speed` order unless [speed](#speed) is
  false. The
  norms, convolution weights, `A_log` and `dt_bias` may be `BF16` or `F32`
  and are copied to `f32`.

## Decoding

### step
```c
tensor<f32, 1> step(u64 token)
```
Runs `token` at the next position through every layer and returns the
logits [vocab] for the position after it. A prompt goes in one `step` per
token. Past `capacity` positions an attention layer's cache stops the program
with a report.

### prefill
```c
tensor<f32, 2> prefill(tensor<i32, 1> ids)
```
Runs the tokens of `ids` at the next positions in one pass: the prompt as a
matrix of tokens through every layer, the cached keys and values and the
convolution and recurrent states carried on as `step` leaves them, and
`position` advanced by `ids`' length. Returns the logits [n, vocab], row i
for the token after `ids[i]`; row n − 1 is what `step(ids[n - 1])` returns.
Every row is bit for bit the logits `step` gives for that token one at a
time on the CPU with [speed](#speed) false, or with `speed` true for fewer
than 16 tokens; from 16 tokens with `speed` true, within the matrix kernel's
rounding of them. An empty `ids` returns an empty
tensor and changes nothing; past `capacity` positions an attention layer's
cache stops the program with a report.

### reset
```c
void reset(void)
```
Forgets every position: the KV caches empty, the convolution and recurrent
states zero.

### position
```c
u64 position(void)
```
The number of positions run since loading or the last `reset`.

### The forward pass

Everything is computed in `f32`. Every RMS norm but the gated one multiplies
by `1 + weight`: the checkpoint stores each such weight as its offset from 1.

```
h = embed_tokens[token]
each layer:
    h = h + mixer(rmsNorm(h, 1 + input_layernorm))
    h = h + down_proj(swiglu(gate_proj x, up_proj x)),  x = rmsNorm(h, 1 + post_attention_layernorm)
logits = lm_head rmsNorm(h, 1 + norm)
```

The mixer is the layer's kind in `layer_types`:

- **full_attention.** `q_proj` gives each head its query and then its gate.
  q and k are each RMS-normalised per head (`1 + q_norm`, `1 + k_norm`), and
  rotated in the first `rotaryDim` elements of each head (rotate-half
  layout; Qwen3.5's multimodal rope is this rope for text). Grouped-query
  [attention](/compiler/api/inference/#attention) over a
  [KVCache](/compiler/api/inference/#kvcache), the output multiplied by
  [sigmoid](/compiler/api/inference/#sigmoid)(gate), then `o_proj`.
- **linear_attention**, a gated DeltaNet. `in_proj_qkv` gives q, k and v,
  which go through a [causalConv](/compiler/api/inference/#causalconv) with
  its state and silu. q and k are divided by their length per head
  ([l2Norm](/compiler/api/inference/#l2norm), eps 1e-6) and q by
  sqrt(`keyDim`). beta = sigmoid(`in_proj_b` x), g = −exp(`A_log`) ×
  softplus(`in_proj_a` x + `dt_bias`) (softplus(t) = t past 20).
  [deltaRule](/compiler/api/inference/#deltarule) updates each value head's
  state, then [rmsNormGated](/compiler/api/inference/#rmsnormgated) with
  `in_proj_z` x as the gate, then `out_proj`.

## Log-probabilities

### logProbs
```c
tensor<f32, 1> logProbs(tensor<i32, 2> ids, tensor<i32, 1> lengths, tensor<i32, 1> promptLengths)
```
The conditional log-probability of a continuation after each of a batch of
prompts, in one batched pass. `ids` is [batch, width]: row b holds
`lengths[b]` tokens in its first `lengths[b]` entries, the rest ignored
(they may be any value); `promptLengths[b]` of them are the prompt (0 when
the row is empty, otherwise at least 1 and at most `lengths[b]`). The result
[b] is the sum, from `+0.0` in token order, of the log-probability of each
continuation token `ids[b, j]` for j from `promptLengths[b]` to
`lengths[b] − 1` given `ids[b, 0..j-1]`: [Inference.logProb](/compiler/api/inference/#logsoftmax-logprob)
on the row's logits at position j − 1 against the continuation id. A row
with no continuation tokens gives `+0.0`.

The pass starts every row at position 0 with state of its own (one layer's
keys and values, convolution state and recurrent state at a time, freed
after the layer), and leaves the model's `position` and the caches `step`
and `prefill` use untouched. The output head runs only on the positions
whose logits are needed. Each row's result is bit for bit the one
`step` and [Inference.logProb](/compiler/api/inference/#logsoftmax-logprob)
give for that sequence alone on the CPU with [speed](#speed) false, or with
`speed` true when the batch holds fewer than 16 tokens in all; from 16
tokens with `speed` true, within the matrix kernel's rounding of it. Lengths are
limited by the ids' width, not by `capacity`; out-of-range lengths and prompt
lengths stop the program with a report.

### logProb
```c
f32 logProb(tensor<i32, 1> ids, u64 promptLength)
```
The same for one sequence: `ids` holds `promptLength` prompt tokens and then
the continuation, and the result is the sum of the continuation tokens'
log-probabilities as `logProbs` computes it with one row. As `logProbs`, it
leaves the model's position and caches untouched.

## Cost

One decode step of Qwen3.8-27B (64 layers, hidden 5120, 51.2 GB of `bf16`
weights read per token) on the arm64 macOS machine of the
[performance page](/compiler/performance/), all its threads, after the
weights are in memory. The mean of 10 steps after 4, in milliseconds; other
work kept the machine's load average near 7.

| Part | ms | weights read | GB/s |
|---|---|---|---|
| MLP products (gate, up, down) | 204.2 | 34.2 GB | 168 |
| DeltaNet in/out products | 78.0 | 11.1 GB | 143 |
| attention q/k/v/o products | 22.7 | 3.4 GB | 148 |
| lm_head product | 15.6 | 2.5 GB | 163 |
| embedding, residuals, swiglu, argmax | 12.2 | | |
| deltaRule (48 layers) | 4.8 | | |
| rmsNorm | 2.6 | | |
| gated norm, l2Norm, decay and write gates | 2.5 | | |
| causalConv and silu | 2.4 | | |
| attention: norms, rope, cache, attend, gate | 1.5 | | |
| total | 346.6 | 51.2 GB | |

That is 2.9 tokens a second. The products take 92% of the step, at about
160 GB/s of weights, a third of the machine's memory bandwidth: widening each
`bf16` element and keeping the 64 lanes' sums costs more instructions than
the loads (one thread reaches 16 GB/s). On first use the weights come from
the disk through the mapping, so the first step takes as long as reading the
files.
