---
title: Tensor
description: "A tensor whose element type and rank are known at run time: safetensors files loaded (mapped, zero copy) and saved, GGUF files loaded with their metadata and quantised blocks, views as tensor<T, R>, block-scaled (MX) tensors from their elements and scales."
---

`Tensor` holds a tensor whose element type and rank are known only at run
time: one read from a file, or one kept in a collection beside others of other
types. It loads and saves [safetensors](https://github.com/huggingface/safetensors)
files, and loads [GGUF](https://github.com/ggml-org/ggml/blob/master/docs/gguf.md)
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

**DLPack** · [fromDLPack](#fromdlpack) · [fromDLPackOwned](#fromdlpackowned) · [toDLPack](#todlpack) · [dropDLPack](#dropdlpack)

**What it holds** · [name](#name) · [dtype](#dtype) · [elementType](#elementtype) · [rank, shape, stride](#rank-shape-stride) · [count, bits, byteCount](#count-bits-bytecount) · [bytes](#bytes) · [metadata](#metadata)

**Block-scaled tensors** · [mx](#mx) · [mxTiles](#mxtiles) · [combineMx](#combinemx) · [weightBlockSize](#weightblocksize)

**GGUF files** · [loadGGUF](#loadgguf) · [GGUFFile](#gguffile) · [GGUFValue](#ggufvalue) · [ggml types](#ggml-types) · [dequantize](#dequantize) · [ggmlType, blockLength, blockBytes](#ggmltype-blocklength-blockbytes)

**Errors** · [TensorError](#tensorerror) · [What a file is checked for](#what-a-file-is-checked-for)

---

## Loading and saving

### load
```c
static Map<String, Tensor>* load(String* path) throws
static Map<String, Tensor>* load(u8* path) throws
```
Every tensor of the safetensors or GGUF file at `path`, by name, in the order
of their data in the file. A file that starts with the bytes `GGUF` is read as
GGUF (see [GGUF files](#gguf-files)); any other as safetensors. Each tensor of
a safetensors file gets the file's `__metadata__` map (one map, shared by all
of them; empty when the file has none). Throws a
[`TensorError`](#tensorerror) for a file that cannot be read or is not a valid
file of its kind. The file is checked whole before any tensor is made.

```c
static Map<String, Tensor>* load(Data* bytes, String* name) throws
```
The same from a file's bytes already in memory: a
[Bundle](/compiler/api/bundle/) resource, or a download. `name` names the
file in an error's message. The tensors use the bytes where they lie, as
they use a mapped file (an element at an address that is not a multiple of
its size is copied), and keep `bytes` while any of them is alive. In a
browser, where a page has no files, this is how weights are loaded.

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
block-scaled tensor (save its `elements()` and `scales()` as two tensors), a
tensor of a ggml block type such as `Q4_K` (save its `dequantize()`), an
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

### `as<T, R>`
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

## DLPack

[DLPack](https://dmlc.github.io/dlpack/latest/) is how numpy, PyTorch, JAX
and others hand each other a tensor without copying it: a `DLManagedTensor`,
which says where the elements are, their type, shape and strides, and how to
release them. These three take one in and give one out, on arm64, x86-64 and
Windows. `xcc --emit-python` uses them to pass tensors to and from Python
(see [the command line](/compiler/usage/cli/)).

### fromDLPack
```c
static Tensor* fromDLPack(pointer managed) throws
```
A `Tensor` viewing the memory of the `DLManagedTensor` at `managed`, which
it takes over: no copy. The tensor's own deleter runs when the last view of
its memory goes. View it as a `tensor<T, R>` with
[`as<T, R>()`](#ast-r).

The memory is the CPU's, or a device's that the CPU addresses: pinned host
memory (`kDLCUDAHost`, `kDLROCMHost`) and CUDA managed memory
(`kDLCUDAManaged`), taken as the CPU's. Throws a
[`TensorError`](#tensorerror), after running the deleter, for a tensor in
memory the CPU cannot address, whose element type no `tensor<T, R>`
has (DLPack's integers, floats, bfloat16 and bool of one lane are taken), whose
rank is not 1 to 8, which has a negative stride, or which starts part way
into an element.

[↑ Topics](#topics)

### fromDLPackOwned
```c
static Tensor* fromDLPackOwned(pointer managed, pointer host, Object* owner) throws
```
`fromDLPack` for memory only a GPU addresses, which `owner` has already taken
over and stands for at `host`: the tensor views `host` and keeps `owner`,
whose last release gives the memory back. The par runtime adopts a tensor in
CUDA memory this way for `xcc --emit-python`'s modules: a `par` block on that
device works on it in place, and any other access to its elements stops the
program with a run-time error naming the device. A refused tensor is left to
`owner`.

[↑ Topics](#topics)

### toDLPack
```c
static pointer toDLPack(Tensor* t) throws
```
A `DLManagedTensor` viewing `t`'s storage, with its shape, strides and offset:
no copy. It keeps the storage until its deleter runs, which whoever takes it
calls once. Throws a [`TensorError`](#tensorerror) for an element type DLPack
has no code for: `f4`, the `f8` types and block-scaled ones.

[↑ Topics](#topics)

### dropDLPack
```c
static void dropDLPack(pointer managed)
```
Releases a `DLManagedTensor` without taking it: its deleter runs. Nothing
for a null pointer.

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
The safetensors dtype, as in `"F32"`; for a tensor of a ggml block type, the
ggml type's name, as in `"Q4_K"`. Empty for an element type safetensors has
none for, and for a block-scaled tensor.

### elementType
```c
String* elementType(void)
```
The element type `as<T, R>()` takes, as it is written: `"f32"`,
`"f8:pack(e5m2)"`, `"mxfp4"`. Null for `F6_E2M3`, `F6_E3M2`, `C64` and the
ggml block types.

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
contiguously. For a ggml block type `bits` is 0 (elements share their block's
bytes) and `byteCount` is the blocks times the bytes of one.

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
The metadata map: the file's `__metadata__` for a tensor loaded from
safetensors; for one loaded from GGUF, every metadata value that is not an
array, as text (see [GGUFValue](#ggufvalue)'s `text`).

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
When the shapes do not fit blocks of 32 but fit tiles of the last two
dimensions, or the scales are `BF16`, `F16` or `F32`, it is
[`mxTiles`](#mxtiles) with the tile the shapes say. Throws when the shapes
fit neither, naming both tensors.

### mxTiles
```c
static Tensor* mxTiles(Tensor* elements, Tensor* scales, u64 rows, u64 cols) throws
```
A [tile-scaled](/compiler/language/tensors/#tile-scaled-storage) tensor,
`tensor<mx<E, rows x cols, scale: S>, R>`, from its elements and its scales as
block-FP8 checkpoints keep them. `elements` is `F8_E4M3`, `F8_E5M2`, `F4` or
`I8`, shaped `[..., r, c]`; `scales` holds one scale per tile of the last two
dimensions, shaped `[..., r / rows, c / cols]`, each rounded up:

| scales | S |
|---|---|
| `U8` or `F8_E8M0` | `e8m0` |
| `BF16` | `bf16` (`F8_E4M3` in 128 × 128 tiles is `fp8block`) |
| `F16` | `f16` |
| `F32` | `f32` (`F8_E4M3` in 128 × 128 tiles is `fp8block32`) |

An element's value is its pattern's value times its tile's scale: a
checkpoint's `weight_scale_inv` multiplies. The result shares both storages
(on wasm32, the Atari ST and armv7 it copies them); `as<fp8block, 2>()` gives
the tensor. Throws when the shapes do not fit the tile.

### combineMx
```c
static Map<String, Tensor>* combineMx(Map<String, Tensor>* tensors) throws
```
```c
static Map<String, Tensor>* combineMx(Map<String, Tensor>* tensors, String* configPath) throws
```
`tensors` with each block- or tile-scaled pair replaced by one tensor. The
conventions recognised:

- `<x>_blocks` and `<x>_scales`, as MXFP4 checkpoints store them, under `<x>`;
- `<x>` with `<x>_scale_inv`, as MXFP8 checkpoints (`quant_method: mxfp8`)
  store them: F8_E4M3, F8_E5M2 or I8 elements, and U8 or F8_E8M0 scales with
  one byte per 32 elements along the last dimension, under `<x>`;
- `<x>` with `<x>_scale_inv`, as block-FP8 checkpoints (`quant_method: fp8`)
  store them: F8_E4M3 or F8_E5M2 elements and one scale per tile of the last
  two dimensions (U8, F8_E8M0, BF16, F16 or F32), under `<x>`, by
  [`mxTiles`](#mxtiles);
- `<y>.weight` with `<y>.scale`, DeepSeek's naming of the same, under
  `<y>.weight`.

A tile is what the shapes say: the smallest power of two that fits both
dimensions, else each dimension divided exactly. With `configPath`, the
checkpoint's `config.json`, its `weight_block_size` is used where it fits.
Every other tensor is kept as it was. `I8` weights pair only as MXFP8 blocks:
an `I8` tensor beside tile scales is often packed `f4` pairs, which tiles of
`i8` would misread.

```c
Map<String, Tensor>* w = Tensor.combineMx(Tensor.load("model.safetensors"));
tensor<mxfp4, 3> up = w.get(String.withCString("experts.up_proj")).as<mxfp4, 3>();
Map<String, Tensor>* q = Tensor.combineMx(Tensor.load("model-00002-of-00131.safetensors"),
                                          String.withCString("config.json"));
tensor<fp8block, 2> g = q.get(String.withCString("mlp.experts.0.gate_proj.weight")).as<fp8block, 2>();
```

### weightBlockSize
```c
static u64 weightBlockSize(String* configPath, u64 k)
```
The `weight_block_size` of a checkpoint's `config.json`, wherever it is in
the file: its rows for k 0, its columns for k 1. 0 when the file or the key
is missing.

[↑ Topics](#topics)

## GGUF files

GGUF is ggml's file format (llama.cpp's models). Versions 2 and 3,
little-endian, load. A file is a header (`GGUF`, the version, the tensor and
metadata counts), the metadata as typed key/value pairs, an info for each
tensor (name, dimensions, ggml type, offset), then the data at
`general.alignment` (32 when the file does not set it).

`Tensor.load` gives the tensors. Each tensor's [`metadata`](#metadata) map
holds the file's metadata values that are not arrays, as text:
`general.architecture` is `"llama"`, `llama.rope.freq_base` is `"1e+06"`.
Arrays, such as the tokenizer's tokens, scores and merges, are reached through
`loadGGUF`, which keeps every value with its type.

GGUF lists a tensor's dimensions innermost first; a `Tensor`'s shape is
row-major, so it is the reverse. A GGUF tensor with dimensions `[4096, 32000]`
has shape `[32000, 4096]`.

### loadGGUF
```c
static GGUFFile* loadGGUF(String* path) throws
static GGUFFile* loadGGUF(u8* path) throws
```
The GGUF file at `path`: its tensors, as `load` gives them, and its metadata.

```c
static GGUFFile* loadGGUF(Data* bytes, String* name) throws
```
The same from a file's bytes already in memory, as `load(bytes, name)`.

```c
try
    {
    GGUFFile* f = Tensor.loadGGUF("model.gguf");
    Stdio.printf("%s\n", f.get("general.architecture").stringValue().cString());
    GGUFValue* tokens = f.get("tokenizer.ggml.tokens");
    for (u64 i = 0; i < 5 && i < tokens.count(); i++)
        Stdio.printf("token %d: %s\n", (i32)i, tokens.stringAt(i).cString());
    Tensor* q = f.tensors().get(String.withCString("blk.0.attn_q.weight"));
    Stdio.printf("%s, %d bytes\n", q.dtype().cString(), (i32)q.byteCount());   // Q4_K
    tensor<f32, 2> w = q.dequantize().as<f32, 2>();
    }
catch (TensorError err)
    {
    Stdio.printf("%s\n", err.message().cString());
    }
```

### GGUFFile
```c
u32 version(void)
u64 alignment(void)
u64 dataOffset(void)
Map<String, Tensor>* tensors(void)
Map<String, GGUFValue>* metadata(void)
Array* keys(void)
Array* tensorNames(void)
GGUFValue* get(u8* key)
GGUFValue* get(String* key)
String* path(void)
```
The version (2 or 3), the alignment, the byte where the data starts, the
tensors by name, the metadata by key, the keys and the tensor names in the
file's order, and one key's value (null when the file has none).

### GGUFValue
```c
u32 type(void)
String* typeName(void)
bool isArray(void)
u32 elementType(void)
u64 count(void)
i64 intValue(void)
u64 uintValue(void)
f64 floatValue(void)
bool boolValue(void)
String* stringValue(void)
i64 intAt(u64 i)
u64 uintAt(u64 i)
f64 floatAt(u64 i)
bool boolAt(u64 i)
String* stringAt(u64 i)
GGUFValue* at(u64 i)
String* text(void)
```
One metadata value. `type` is GGUF's type number: 0 `u8`, 1 `i8`, 2 `u16`,
3 `i16`, 4 `u32`, 5 `i32`, 6 `f32`, 7 `bool`, 8 `string`, 9 `array`, 10 `u64`,
11 `i64`, 12 `f64`; `typeName` is the name. An array has an element type and a
count, and its items are of any type, arrays included.

The scalar accessors convert between number types as a C cast does, a bool
reading as 0 or 1; they give 0 for a string or an array. `stringValue` is null
for anything but a string. The `…At` accessors read item `i` of an array of
numbers or bools the same way, and `stringAt` an array of strings; past the
end they give 0, false or null. `at(i)` gives any item as a value of its own,
and is how an array of arrays is read.

`text` is the value as text: a string as it is, an integer in decimal, a
float in the fewest digits that read back as the same value (written as C's
`%g` writes them), `true` or `false`, and an array as `[a, b, …]` with its
strings quoted as in JSON.

### ggml types

| ggml type | Loads as |
|---|---|
| `F32`, `F16`, `BF16`, `F64` | `f32`, `f16`, `bf16`, `f64`, the dtypes of the same names |
| `I8`, `I16`, `I32`, `I64` | `i8`, `i16`, `i32`, `i64` |
| `MXFP4` | `mxfp4`, the [block-scaled](#block-scaled-tensors) storage |
| every other type | its blocks, as the file has them |

The plain types borrow their bytes from the mapping, as a safetensors file's
tensors do (see [Storage](#storage)).

An `MXFP4` block is a scale byte and 16 bytes whose low nibbles are the first
16 elements and high nibbles the last 16. The values are those of `mxfp4`
(f4 elements times 2^(scale - 127)), so loading lays the elements out in order
and the scales apart, with no rounding. A scale byte of 255 is kept; `mxfp4`
reads it as NaN.

Any other type (the `Q` and `K` quantisations, `IQ`, `TQ`, `NVFP4`, …) loads
as its blocks, in the file's byte order on every target. `dtype()` names it,
`elementType()` is null, `as<T, R>()` refuses it, and `bytes()` reaches the
blocks. A tensor's innermost dimension is a whole number of blocks.

### dequantize
```c
Tensor* dequantize(void) throws
```
A new `F32` tensor of the same shape and name, holding the values. It decodes
`Q4_0`, `Q4_1`, `Q5_0`, `Q5_1`, `Q8_0`, `Q2_K`, `Q3_K`, `Q4_K`, `Q5_K`,
`Q6_K` and `Q8_K` as ggml's reference code does, operation for operation in
f32, so each value is the one ggml gives. It also converts `mxfp4` and every
plain number type (floats, integers, bool). Any other type throws a
`TensorError` saying the type is not supported for conversion yet.

### ggmlType, blockLength, blockBytes
```c
i32 ggmlType(void)
u64 blockLength(void)
u64 blockBytes(void)
```
The ggml type number of a tensor loaded from GGUF (0 `F32`, 12 `Q4_K`, 39
`MXFP4`, …), else -1; the elements one block of a ggml block type holds (256
for `Q4_K`), else 1; the bytes one block takes (144 for `Q4_K`), else 0.

[↑ Topics](#topics)

## Errors

### TensorError
```c
class TensorError <Error>
String* message(void)
```
What `load`, `loadGGUF`, `save`, `mx`, `combineMx` and `dequantize` throw. A
file's message names the file and, where one is at fault, the tensor or the
metadata key:

```
safetensors: model.safetensors: tensor 'a': data_offsets [0, 24] hold 24 bytes, but F32 [2, 2] takes 16
gguf: model.gguf: key 'general.alignment': 48, which is not a power of two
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

A GGUF file is checked as strictly. Every count and length is checked against
the bytes left in the file before anything is read or allocated for it.
`load` and `loadGGUF` refuse:

- a version other than 2 or 3, and a big-endian file;
- a metadata or tensor count that the rest of the file cannot hold, and a
  string, array or tensor name that runs past the end of the file;
- a value type or array element type GGUF does not define, a bool other than
  0 or 1, arrays nested more than 16 deep, a key used twice;
- a `general.alignment` that is not a `u32` or not a power of two;
- a tensor of more than 8 dimensions, a dimension above 2^63 - 1, an element
  count or byte size that overflows 64 bits, an unknown ggml type, or an
  innermost dimension that is not a whole number of blocks;
- an offset that is not a multiple of the alignment, data past the end of the
  file, and a name used twice;
- in offset order, a first tensor not at 0, a tensor that does not start where
  the one before ends (padded to the alignment), so that tensors overlap or
  leave gaps, and bytes after the last tensor's padding.

`dequantize` throws for a type it does not convert, naming the tensor.

[↑ Topics](#topics)
