---
title: Tensor
description: "A tensor whose element type and rank are known at run time: safetensors files loaded (mapped, zero copy) and saved, views as tensor<T, R>, block-scaled (MX) tensors from their elements and scales."
---

`Tensor` holds a tensor whose element type and rank are known only at run
time: one read from a file, or one kept in a collection beside others of other
types. It loads and saves [safetensors](https://github.com/huggingface/safetensors)
files. All computation happens on [`tensor<T, R>`](/compiler/language/tensors/)
values; a `Tensor` gives one with `as<T, R>()`, and `Tensor.of` wraps one.
Neither copies: both share the storage.

```c
#import "Tensor.xc"        // not in the Foundation umbrella: import it by name
```

## Overview

```c
try
    {
    Map<String, Tensor>* w = Tensor.load("model.safetensors");
    Tensor* e = w.get(String.withCString("embed.weight"));
    Stdio.printf("%s %s, rank %d\n", e.dtype().cString(), e.elementType().cString(), (i32)e.rank);
    tensor<bf16, 2> m = e.as<bf16, 2>();               // a view: no copy

    Map<String, Tensor>* out = new Map();
    out.set(String.withCString("embed.weight"), Tensor.of(m.transpose()));
    Tensor.save(out, "transposed.safetensors");
    }
catch (TensorError err)
    {
    Stdio.printf("%s\n", err.message().cString());
    }
```

A `Tensor` has a name, a dtype, a rank from 0 to 8, a shape and strides
counted in elements, a metadata map of strings, and a
[`TensorStorage`](/compiler/language/tensors/) shared with every
`tensor<T, R>` made from it or wrapped by it.

:::note[Availability]
Every target with tensors (all but xt6502).
:::

## Topics

**Loading and saving** · [load](#load) · [save](#save) · [The file format](#the-file-format) · [Storage](#storage)

**Views** · [as&lt;T, R&gt;](#ast-r) · [of](#of)

**What it holds** · [name](#name) · [dtype](#dtype) · [elementType](#elementtype) · [rank, shape, stride](#rank-shape-stride) · [count, bits, byteCount](#count-bits-bytecount) · [bytes](#bytes) · [metadata](#metadata)

**Block-scaled tensors** · [mx](#mx) · [combineMx](#combinemx)

**Errors** · [TensorError](#tensorerror) · [What a file is checked for](#what-a-file-is-checked-for)

---

## Loading and saving

### load
```c
static Map<String, Tensor>* load(String* path) throws
static Map<String, Tensor>* load(u8* path) throws
```
Every tensor of the safetensors file at `path`, by name, in the order of their
data in the file. Each gets the file's `__metadata__` map (one map, shared by
all of them; empty when the file has none). Throws a
[`TensorError`](#tensorerror) for a file that cannot be read or is not a valid
safetensors file. The file is checked whole before any tensor is made.

### save
```c
static void save(Map<String, Tensor>* tensors, String* path) throws
static void save(Map<String, Tensor>* tensors, u8* path) throws
```
Writes `tensors` to `path`, each under its key in the map. A tensor that is a
view (transposed, sliced) is written in row-major order. The metadata written
is that of all the tensors; two that give one key different values are an
error.

The file is laid out as the reference safetensors writer lays one out: the
tensors with the larger elements first, then by name; the metadata first,
its keys in byte order; the header padded with spaces to a multiple of 8
bytes. Every element is then aligned in the file, and a file loaded and saved
again is the same bytes.

`save` throws for a key `__metadata__`, a tensor with no storage, a
block-scaled tensor (save its `elements()` and `scales()` as two tensors), an
element type safetensors has no dtype for (`f8:pack(e4m3, ieee)` and the other
packs but `e5m2`), and a file that cannot be written.

### The file format

An 8-byte little-endian length N, N bytes of JSON, then the data:

```
{"__metadata__":{"format":"pt"},
 "a":{"dtype":"F32","shape":[2,3],"data_offsets":[0,24]}, …}
```

`data_offsets` count from the start of the data. The dtypes and the element
types they view as:

| dtype | `tensor<T, R>` element | dtype | `tensor<T, R>` element |
|---|---|---|---|
| `F64` | `f64` | `I64` | `i64` |
| `F32` | `f32` | `I32` | `i32` |
| `F16` | `f16` | `I16` | `i16` |
| `BF16` | `bf16` | `I8` | `i8` |
| `F8_E4M3` | `f8` | `U64` | `u64` |
| `F8_E5M2` | `f8:pack(e5m2)` | `U32` | `u32` |
| `F4` | `f4`, two a byte, the first in the low nibble | `U16` | `u16` |
| `F8_E8M0` | `u8`, the scale bytes | `U8` | `u8` |
| `BOOL` | `bool` | | |

`F6_E2M3`, `F6_E3M2` and `C64` load and save, and have no element type:
`elementType()` is null and `as<T, R>()` refuses them; `bytes()` reaches their
data.

### Storage

On macOS, iOS, Linux, Android and Windows the file is mapped, and each
tensor's storage borrows its bytes from the mapping. The mapping stays until
the last tensor using it is released. A tensor whose data lies in the file's
first 64 bytes, or at an address that is not a multiple of its element's size,
is copied into a storage of its own, so every element is aligned. A file the
reference writer wrote has every tensor aligned.

The mapping is private. A write to a loaded tensor changes the program's copy
of that page (the system copies it on the first write), and never the file.
Writes therefore behave as they do on any tensor: every view of the storage
sees them.

On wasm32, the Atari ST and armv7 the file is read into a storage for each
tensor; files there are limited to 2 GB.

A par block or tensor expression that reads a mapped tensor runs on the CPU:
the storage is in no block the GPU runtimes know. `copy()` the
`tensor<T, R>` to compute on a GPU.

[↑ Topics](#topics)

## Views

### as&lt;T, R&gt;
```c
tensor<T, R> as<T, R>()
```
A `tensor<T, R>` over the tensor's storage, with its shape, strides and
offset: no copy. T and R are written as in a tensor type, as in
`t.as<f8:pack(e5m2), 2>()` or `t.as<mxfp4, 3>()`.

The element type and rank are checked once, here. A tensor that holds another
stops the program with status 134, as a view the strides cannot express does,
saying what it holds and what was asked:

```
=== xcc: a Tensor viewed as a tensor it does not hold ===
  'embed.weight' holds tensor<bf16, 2> [32000, 4096] (BF16), not tensor<f32, 2>
  aborting
```

A file that may hold either is tested first, with
[`elementType()`](#elementtype) and `rank`. The compiler writes `as<T, R>()`
for each `tensor<T, R>` a unit names this way.

### of
```c
static Tensor* of(tensor<T, R> t)
```
A `Tensor` over `t`'s storage, with its shape, strides and offset: no copy.
Its name is empty and its metadata map new and empty. A view stays a view
(`Tensor.of(m.transpose())`); `save` writes it in row-major order. The
compiler writes `of` for each tensor type the unit has.

[↑ Topics](#topics)

## What it holds

### name
```c
String* name(void)
void setName(String* n)
```
The name a file gave it; empty for `Tensor.of`. `save` writes each tensor
under its key in the map, not its name.

### dtype
```c
String* dtype(void)
```
The safetensors dtype, as in `"F32"`. Empty for an element type safetensors
has none for, and for a block-scaled tensor.

### elementType
```c
String* elementType(void)
```
The element type `as<T, R>()` takes, as it is written: `"f32"`,
`"f8:pack(e5m2)"`, `"mxfp4"`. Null for `F6_E2M3`, `F6_E3M2` and `C64`.

### rank, shape, stride
```c
u64 rank(void)
u64 shape(u64 k)
u64 stride(u64 k)
u64 offset(void)
bool isContiguous(void)
```
As on a `tensor<T, R>`. A safetensors scalar (shape `[]`) has rank 0.

### count, bits, byteCount
```c
u64 count(void)
u64 bits(void)
u64 byteCount(void)
```
How many elements, the size of one in bits, and the bytes they take laid out
contiguously.

### bytes
```c
u8* bytes(void)
TensorStorage* storage(void)
```
The byte holding the first element, and the storage.

### metadata
```c
Map<String, String>* metadata(void)
void setMetadata(Map<String, String>* m)
```
The metadata map: the file's `__metadata__` for a loaded tensor.

[↑ Topics](#topics)

## Block-scaled tensors

### mx
```c
static Tensor* mx(Tensor* elements, Tensor* scales) throws
```
A [block-scaled](/compiler/language/tensors/#block-scaled-storage) tensor,
blocks of 32 along the last dimension, from its elements and its scale bytes
as checkpoints keep them. `scales` is `U8` or `F8_E8M0`, one byte a block,
shaped `[..., nb]`. `elements` is one of:

| elements | gives |
|---|---|
| `U8` `[..., nb, 16]`: two f4 elements a byte, the first in the low nibble | `mxfp4` `[..., nb * 32]` |
| `F4` `[..., n]` | `mxfp4` `[..., n]` |
| `F8_E4M3` `[..., n]` | `mxfp8` `[..., n]` |
| `F8_E5M2` `[..., n]` | `mxfp8e5` `[..., n]` |
| `I8` `[..., n]` | `mxint8` `[..., n]` |

with `nb` = n / 32 rounded up. The result shares both storages (on wasm32, the
Atari ST and armv7 it copies them); `as<mxfp4, R>()` gives the
`tensor<mxfp4, R>`. Its name is the elements' without a `_blocks` suffix.
Throws when the shapes do not match, naming both tensors.

### combineMx
```c
static Map<String, Tensor>* combineMx(Map<String, Tensor>* tensors) throws
```
`tensors` with each pair `<x>_blocks` and `<x>_scales` (the convention of
MXFP4 checkpoints) replaced by `Tensor.mx` of the two, under `<x>`. Every other
tensor is kept as it was.

```c
Map<String, Tensor>* w = Tensor.combineMx(Tensor.load("model.safetensors"));
tensor<mxfp4, 3> up = w.get(String.withCString("experts.up_proj")).as<mxfp4, 3>();
```

[↑ Topics](#topics)

## Errors

### TensorError
```c
class TensorError <Error>
String* message(void)
```
What `load`, `save`, `mx` and `combineMx` throw. A file's message names the
file and, where one is at fault, the tensor:

```
safetensors: model.safetensors: tensor 'a': data_offsets [0, 24] hold 24 bytes, but F32 [2, 2] takes 16
```

### What a file is checked for

A hostile file never reads or writes outside the file or a tensor. Before any
tensor is made, `load` refuses:

- a file shorter than 8 bytes, a header longer than 100,000,000 bytes, or one
  that runs past the end of the file;
- a header that is not UTF-8, not JSON, not an object, or has text after the
  object; nesting deeper than 64 in a value it skips;
- a tensor with no dtype, shape or data_offsets, or two of one, an unknown
  dtype, a rank above 8, a shape whose element count overflows 64 bits, a
  sub-byte dtype that does not fill whole bytes, or data_offsets whose size
  is not the dtype times the shape;
- a name used twice, or `__metadata__` twice, or a metadata value that is not
  a string;
- data_offsets past the end of the data, tensors that overlap, a gap between
  tensors or before the first, and bytes after the last.

[↑ Topics](#topics)
