---
title: Tensors
description: The tensor<T, R> value type — creating, indexing, views (slices, transpose, broadcast, view and reshape), element-wise expressions with broadcasting, matrix multiply, block-scaled (MX) storage, value semantics, bounds checks, par, C, loading and saving files, and inference operations.
---

A `tensor<T, R>` is an R-dimensional array of elements of type T, held as a
value. The value is a view of a buffer: a reference to the buffer's storage,
an element offset, R shapes and R strides. Copying the value copies the view;
the elements stay where they are, and every copy reads and writes the same
ones.

```c
tensor<f32, 2> m = new tensor<f32, 2>(3, 4);    // 3 rows of 4, zero-filled
m[1, 2] = 2.5;
m[1, 2] += 1.0;
f32 x = m[1, 2];                                // 3.5
```

Tensors work on every target except xt6502, whose functions return at most 16
bytes by value: a tensor value is wider, so using one there is an error.

## The type

`tensor<T, R>` names the element type T and the rank R:

- T is a scalar: `i8`, `u8`, `i16`, `u16`, `i32`, `u32`, `i64`, `u64`,
  `bool`, `f64`, `f32`, `f16`, `bf16`, `f8`, `f4`, or a pack of one of the
  small floats, as in `tensor<f8:pack(e5m2), 2>`, or a
  [block-scaled format](#block-scaled-storage) such as `mxfp4`. A class, a
  struct, a pointer or a typedef is refused.
- R is an integer literal from 1 to 8.

Each pair of T and R is a type of its own. A `tensor<f32, 2>` does not convert
to a `tensor<f32, 3>` or a `tensor<f16, 2>`.

## Creating a tensor

`new tensor<T, R>(d0, …)` takes one dimension for each index, R in all. Each is
an integer expression. The result is a contiguous row-major tensor whose
elements are all zero: its last stride is 1 and each stride before it is the
next stride times the next dimension.

```c
tensor<u8, 3> volume = new tensor<u8, 3>(depth, rows, cols);
```

The buffer is page-aligned, as a [`simd:` array](/compiler/language/par/#arrays-the-gpu-shares-simd-pointers)
is. Its size is the element count times the element's size; `f4` elements
take half a byte each, two to a byte, the first in the low nibble.

A tensor variable declared without a value has no storage. Index it only
after assigning a tensor to it.

## Elements

`t[i, j, …]` reads or writes one element and takes exactly R indices. An
index is an integer of any width. The element's address is the buffer plus
`offset + i0 × stride0 + i1 × stride1 + …` elements.

Reading and writing follow the usual conversions to and from the element
type: a literal takes the element's type (`h[0, 0] = 0.5` on a
`tensor<f16, 2>`), and a conversion that loses information needs a cast
(`h[0, 0] = (f16)x` for an `f32` x). Compound assignment works
(`t[i, j] += v`), and evaluates `t` and the indices once. Each element access
is a call of the tensor's accessor, which `-O2` inlines; at `-O0` it stays a
call. `t[i, j]++` and
`&t[i, j]` are not available.

Writing an `f4` element reads its byte, replaces one nibble and writes the
byte back. Two threads writing the two elements of one byte can lose a write,
as with C bitfields.

## Members

| Member | Gives |
|---|---|
| `t.rank` | R, a `u64` |
| `t.shape(k)` | the size of dimension k |
| `t.stride(k)` | the stride of dimension k, in elements |
| `t.offset()` | the element offset of `t[0, 0, …]` in the storage |
| `t.count` | the number of elements, the product of the shapes |
| `t.isContiguous` | `true` when the elements are packed row major with no gaps |
| `t.data()` | a `T*` to the first element, for C |
| `t.bytes()` | for `f4` only: a `u8*` to the byte holding the first element |

k may be a run-time value. An `f4` element has no byte address, so a
`tensor<f4, R>` has no `data()`; `bytes()` gives its bytes, two elements to
each.

## Views

A slice, a transpose, a permutation, a broadcast and a `view` are views: each
is a new tensor value over the same storage, with its own offset, shapes and
strides. No element is copied, and a write through a view is a write to the
storage, seen through every other value of it.

Each view is made from the header of the tensor it is taken from, so a view
of a view is one header like any other: the offsets add and the strides are
carried over. Strides count elements, not bytes, so a view of an `f4` tensor
may start at an odd element.

### Slicing

`t[…]` with a range among its positions is a slice. It takes R positions, one
for each dimension, and each is one of:

| Position | Keeps |
|---|---|
| `a..b` | elements a to b − 1 of the dimension |
| `a...b` | elements a to b |
| `a..` | elements a to the end |
| `..b`, `...b` | elements 0 to b − 1, or to b |
| `..` | the whole dimension |
| `i` | element i only, and drops the dimension |

Ranges and indices mix freely. The result is a `tensor<T, R'>`, where R' is R
less the number of indices; a subscript with no range at all is an element.

```c
tensor<f32, 3> c = new tensor<f32, 3>(2, 3, 4);
tensor<f32, 2> p = c[1, .., 1..3];       // shape 3 × 2, strides 4, 1
tensor<f32, 1> row = c[0, 2, ..];        // shape 4
tensor<f32, 2> q = p[1.., ..1];          // shape 2 × 1, offset 17
p[0, 0] = 5.0;                           // c[1, 0, 1] is 5.0 too
```

A slice starting at `start` in dimension k adds `start × stride_k` to the
offset, and a kept dimension's shape is its range's length, with the stride
unchanged. Bounds are integers of any width. Assigning to a slice writes
into the elements it views (see
[A new tensor, or a write in place](#a-new-tensor-or-a-write-in-place)).

A class's own [range index operator](/compiler/language/operators/#index-operators)
still takes a range alone in its brackets, with both bounds. Mixing ranges
with indices, and leaving a bound out, are for tensors.

### Transpose and permute

`t.transpose()`, on a rank-2 tensor, swaps the two dimensions: their shapes
and their strides. `t.permute(p0, …)` takes R integer literals, a permutation
of 0 to R − 1, and gives dimension k of the result the shape and stride of
dimension p_k of `t`. The permutation is checked as the program compiles.

```c
tensor<f32, 2> mt = m.transpose();       // mt[j, i] is m[i, j]
tensor<f32, 3> cp = c.permute(2, 0, 1);  // cp[k, i, j] is c[i, j, k]
```

### Broadcast

`t.broadcast(d0, …)` gives a view of rank R' ≥ R with the shapes `d0, …`. The
shapes line up from the last dimension. Each dimension of `t` either has the
target size, or has size 1 and repeats; each new leading dimension repeats
too. A repeated dimension has stride 0. Any other shape stops the program
with a report.

```c
tensor<f32, 1> bias = new tensor<f32, 1>(4);
tensor<f32, 2> b = bias.broadcast(3, 4); // b[i, j] is bias[j]
```

A broadcast view repeats elements, so a write through it would change every
element it repeats. Such a write is an error where the compiler sees it: on a
`broadcast(…)` result directly, or through a local set once from one. A write
through a broadcast view passed elsewhere writes the one storage element
behind all the positions it repeats.

### view and reshape

`t.view(d0, …)` gives a view of any rank over the same elements, in row-major
order, with the shapes `d0, …`. Their product must be `t.count`. The strides
must be able to give the new shape: a contiguous tensor can always be viewed,
and so can one whose dimensions are contiguous where the new shape merges or
splits them. A tensor that cannot be viewed stops the program with a report;
`m.transpose().view(12)` is one.

`t.reshape(d0, …)` gives the same result as `view` when the strides allow,
and otherwise copies the elements, in row-major order, into a new contiguous
storage. The element count must match.

Where the compiler knows every shape, it checks both as the program
compiles: a local made by `new tensor<…>(…)` with literal dimensions and
never assigned again, viewed or reshaped with literal shapes, perhaps after a
`transpose()` or a `permute(…)`. Otherwise the checks run with the program.

### copy

`t.copy()` gives a tensor with the same shapes and elements in a new
contiguous storage of its own. `t.isContiguous` says whether a tensor is
contiguous already.

## Expressions

Arithmetic, comparisons, unary minus, casts and some `Math` functions work on
whole tensors, element by element. The value of an expression is a new tensor:
each element is computed from the operands' elements at its position.

```c
tensor<f32, 2> a = new tensor<f32, 2>(3, 4);
tensor<f32, 1> b = new tensor<f32, 1>(4);
tensor<f32, 2> c = a * b + 1.0;          // c[i, j] is a[i, j] * b[j] + 1.0
tensor<f32, 2> d = Math.sqrt(a * a + c) - c;
tensor<bool, 2> big = d > 0.5;
```

### Operators and functions

| Form | Elements |
|---|---|
| `a + b`, `a - b`, `a * b`, `a / b` | any number type |
| `a % b` | integers |
| `-a` | any number type |
| `a < b`, `a <= b`, `a > b`, `a >= b` | any number type; the result is a `tensor<bool, R>` |
| `a == b`, `a != b` | any type, `bool` included; the result is a `tensor<bool, R>` |
| `(tensor<E, R>)a` | any type; a tensor of the same rank with elements of type E |
| `Math.sqrt`, `Math.exp`, `Math.ln`, `Math.sin`, `Math.cos`, `Math.tan`, `Math.atan` | `f64`, `f32`, `f16`, `bf16`, `f8`, `f4` and their packs |
| `Math.abs` | the floats above, and `i8`, `i16`, `i32` |
| `Math.pow(a, b)` | the floats above |

Either operand of a binary operator, and the second of `Math.pow`, may be a
scalar: `t * 2.0`, `1 - t`. Other operators (`&`, `<<`, `&&`, `~`, `!`) and
other `Math` functions take no tensors.

Each element is computed as the same expression on scalars would compute it.
Under the default goal, accuracy, `Math.exp`, `Math.ln`, `Math.pow` and
`Math.tanh` give the CPU's bits on every device that runs the element loop,
as they do on scalars; a `par` block under `:goal(accuracy)` prints those
routines as GPU helpers rather than using the device's approximations (see
[Speed or accuracy](/compiler/language/par/#speed-or-accuracy)).
An operation works in its operands' type and rounds its result to that type,
so an `f16` expression rounds after every operation, and `Math` functions on
`f16`, `bf16`, `f8` and `f4` work in `f32` and round the result. Integer
arithmetic wraps at the operands' width: two `u8` tensors add to a `u8`
tensor. A cast converts each element as a scalar cast does.

### Element types

Two operands of different element types mix only when one type holds every
value of the other, as for scalars: a wider integer of the same signedness, or
a wider signed integer for an unsigned one, and among floats `f16` and `bf16`
into `f32`, `f32` into `f64`, `f8` into `f16`, and `f4` into any float. The
result has the wider type. Integers and floats do not mix, and `bool` mixes
with nothing but `bool`. Anything else is an error that names the cast to
write:

```
error: 'tensor<f16, 1>' and 'tensor<bf16, 1>' have no common element type: neither holds every value of the other; cast one, as in (tensor<f32, 1>)x
```

A literal takes the element type of the tensor beside it: in `h * 0.5` on a
`tensor<f16, 1>`, the `0.5` is an `f16`. An integer literal must fit an
integer element type. A scalar variable mixes as its type does.

### Broadcasting

The operands' shapes line up from the last dimension. In each dimension the
sizes are equal, or one of them is 1 and repeats; a dimension an operand of
lower rank lacks counts as 1. The result has the larger rank and, in each
dimension, the larger size.

```c
tensor<f32, 2> m = new tensor<f32, 2>(3, 4);
tensor<f32, 2> col = new tensor<f32, 2>(3, 1);
tensor<f32, 1> row = new tensor<f32, 1>(4);
tensor<f32, 2> p = m * col + row;        // 3 × 4
tensor<f32, 2> q = col + row;            // 3 × 4
tensor<f32, 3> r = new tensor<f32, 3>(2, 3, 4) - m;  // 2 × 3 × 4
```

Where the compiler knows the shapes (locals made by `new tensor<…>(…)` with
literal dimensions and never assigned again), shapes that do not broadcast
are an error. Otherwise the program checks them as it runs, and stops with a
report and status 134:

```
=== xcc: tensor shapes that do not broadcast ===
  dimension 1 of the result: sizes 4 and 5; each must be the same, or 1
```

### A new tensor, or a write in place

`c = a + b` makes a new tensor with contiguous storage of its own, of the
broadcast shape; `c` refers to it from then on. Assigning a tensor variable
from another (`c = a`) copies the view, as before.

A slice on the left writes into the elements it views:

```c
m[.., ..] = m * 2.0 + row;               // every element of m
m[0, ..] = row;                          // row 0
m[1.., 2] = 0.0;                         // a scalar fills
```

The value broadcasts to the slice's shape; the slice does not broadcast.
`m[.., ..]` names all of `m`, so `m[.., ..] = expr` overwrites `m`'s elements
in place, where `m = expr` makes `m` refer to a new tensor. Each element
converts to the destination's element type when the type holds every value of
the value's type; otherwise a cast is needed (a `tensor<bool, R>` written into
float elements needs `(tensor<f32, R>)`).

A compound assignment, `t += u` (and `-=`, `*=`, `/=`, `%=`), writes in place
too, on a tensor variable or a slice: every value that refers to the storage
sees the change.

### Writes into a storage the value reads

A write in place may read the storage it writes, through the same tensor or
through a view of it. An operand at the destination's own offset and strides
(`a += a`, `a[.., ..] = a * 2.0`) reads each element before the element is
written, so the write needs nothing more. An operand that views the same
storage at another offset or with other strides (`a[1..] = a[..9] + 1`,
`m[.., ..] = m.transpose() - m`, `m += m[0, ..]`) would read elements the
write has already changed, so its value is computed into a temporary first
and then copied into the destination. Which of the two happens is decided as
the program runs, from the storages, offsets and strides, so it holds for
parameters and fields too. A result in a new tensor shares no storage with its
operands.

### One pass for each expression

An expression is computed by one loop over the result's elements, however
many operators it has: `Math.sqrt(a * b + c) - e` reads each element of `a`,
`b`, `c` and `e` once and makes no tensor for `a * b` or for the square root.
A name the expression reads twice is read once (`x * x`), and a part it
computes twice, with a `Math` function in it, is computed once. Each
statement is one loop; two statements are two, except as below.

When optimising (any `-O` but `-O0`), a tensor declared with its value and
read only by a later statement is computed in that statement's loop and
never made:

```c
tensor<f32, 2> s = 1.0 / (1.0 + Math.exp(-x));
dx += dy * s * (1.0 + x * (1.0 - s));        // one loop; s is never made
```

It is, when all of these hold:

- `s` is a local, declared alone, with its value;
- its value is an expression of operators, unary minus, casts and `Math`
  functions (not a call, a matrix product or a conversion into block-scaled
  storage);
- the operands of both are names, literals and fields (`v.grad`, where the
  class has a field of that name and no method of it with no arguments);
- the later statement reads `s` only as an operand of its expression: a
  declaration's or an assignment's value, or the one argument of a method
  call that names `s`, the call's other arguments names, literals or fields;
- nothing after that statement names `s`;
- any statement between the two only declares or assigns names of its own,
  calls nothing, and names neither `s` nor its operands.

Each read of `s` then reads the expression's value at that element, as a
value of `s`'s element type. Under the default `:goal(accuracy)` the result
is the same, bit for bit, as without it. Under `:goal(speed)` a GPU may
round the fused loop differently, as speed already allows within one loop.
A shape mismatch among `s`'s operands is reported at the later statement.
A temporary read by two statements, or by a reduction between the two, is
still made.

The loop is a [par block](/compiler/language/par/), so it runs where par
runs a block: on the CPU's threads or on a GPU, as `--par-style`, `XC_PAR`
and the learned choices decide (see [On a GPU](#on-a-gpu)). A result under
32768 elements, a write through a view that repeats elements (a broadcast),
and every expression on a target without threads (m68k) run on the calling
thread instead. `XC_PAR_THREADS` sets the number of threads. When the result
and every operand are contiguous with the same shape, the block is one flat
loop the vectoriser can take, element i of each at its offset plus i;
otherwise a second block computes each element's indices and reads every
operand through its offset and strides (a broadcast dimension has stride 0).
Which of the two runs is decided as the expression starts. `XC_PAR_REPORT`
names an expression's block by where it is, as `tensor file.xc:12
(contiguous)` or `(strided)`. A write into an
`f4` destination stays on the CPU's threads, split where a byte starts, so no
two threads write one byte.

When optimising, tensor statements next to each other of the same rank
share one loop when they run:

```c
tensor<f32, 2> g = 1.0 / (1.0 + Math.exp(-a));
h[.., ..] = g * b - g;                       // one loop with the line above
d += a * b;                                  // and with this one
```

The statements after the first must read only names and literals (no call
or field read, which could see what an earlier statement writes); every
operand is read once, before the loop. Each statement is computed in order
for each element, and a statement reading an earlier one's new tensor (`g`
above) takes that element as just computed. The shared loop is taken when
every destination and operand is contiguous, with the same shape, no
operand shares a destination's storage, and there are 32768 elements or
more; otherwise each statement runs as it would alone, in order. The
results are the same as without it. `XC_PAR_REPORT` names the shared loop
`tensor_region`.

A fused expression written in place runs as fast as the same computation
written as a par loop over the elements; see [Performance](#performance) below.

### Performance

`a * b + c` on `f32` tensors, timed against the same loop written as a CPU
par block over plain arrays, and against C built with clang `-O2`, serially
and with OpenMP. The first case has 10<sup>7</sup> contiguous elements; the
second is 4096 × 4096 with `a` and `b` transposed, so they are read with a
stride of 4096 elements. The machines are the arm64 macOS and x86-64 Linux
machines of the [performance page](/compiler/performance/), with all their
threads. Times are in milliseconds, each the median of three runs of a
program that reports the median of five.

| `a * b + c` | arm64 | x86-64 |
|---|---|---|
| 10<sup>7</sup>, new tensor (`e = a * b + c`) | 1.32 | 3.28 |
| 10<sup>7</sup>, in place (`d[..] = a * b + c`) | 1.11 | 2.78 |
| 10<sup>7</sup>, par block | 1.06 | 2.74 |
| 10<sup>7</sup>, clang `-O2` | 1.71 | 3.74 |
| 10<sup>7</sup>, clang `-O2 -fopenmp` | 1.03 | 2.70 |
| 4096 × 4096 strided, new tensor | 37.1 | 33.7 |
| 4096 × 4096 strided, in place | 36.7 | 33.9 |
| 4096 × 4096 strided, par block | 36.7 | 40.6 |
| 4096 × 4096 strided, clang `-O2` | 101.3 | 166.4 |
| 4096 × 4096 strided, clang `-O2 -fopenmp` | 36.8 | 32.9 |

Both cases are limited by memory bandwidth. A write in place runs at the
speed of the par block and of OpenMP; a new tensor takes longer by the time
it takes to allocate the 40 MB result and touch it for the first time.

## Matrix multiply

`a.matmul(b)` is the matrix product of two `tensor<f32, 2>` or two
`tensor<f64, 2>` values: a new m × n tensor for an m × k `a` and a k × n `b`.
`c.matmul(a, b)` writes the product into `c`, which must be m × n.

```c
tensor<f32, 2> a = new tensor<f32, 2>(64, 32);
tensor<f32, 2> b = new tensor<f32, 2>(32, 16);
tensor<f32, 2> c = a.matmul(b);              // 64 x 16
c.matmul(a, b);                              // the same product, written into c
tensor<f32, 2> g = a.transpose().matmul(a);  // 32 x 32
```

Each operand and the destination may be any view: a slice with an offset, a
row stride wider than the matrix, a transpose, a broadcast. A destination
that shares a storage with an operand, or that repeats elements, gets the
product through a new tensor, which is then copied in.

`a`'s columns must equal `b`'s rows, and a destination must have the
product's shape. Shapes known as the program compiles (locals made by
`new tensor<…>(…)` with literal dimensions, and their transposes) are
checked then; the others as the product starts, which stops the program with
status 134:

```
=== xcc: tensor shapes that do not multiply ===
  matmul of a 3 x 4 tensor by a 5 x 2 one: the first's columns must equal the second's rows
```

### Exactness

Each element is the sum of `a[i, k] * b[k, j]` in k order, starting from
+0.0. Under the default goal, accuracy, every multiply and every add is
rounded on its own, so the result is the one three plain loops give under
`:goal(accuracy)`, bit for bit, on the CPU and on every GPU.

Under `#goal speed` or `-fgoal=speed` a step may fuse its multiply into its
add. Where the product runs decides which:

| Where | Each step |
|---|---|
| Metal, CUDA, Vulkan, WebGPU | fused |
| a Raspberry Pi 5's GPU (V3D) | separate (its fused multiply-add is not fused) |
| arm64 CPU | fused (the matrix kernels, SME or NEON) |
| x86-64 CPU | separate (the matrix kernel multiplies, then adds) |
| a product with at most 8 rows or 8 columns whose other operand is row-contiguous (a transposed `[out, in]` weight), on the CPU | separate |
| a product under 32768 multiply-adds | the target's rule for a plain loop under speed |

WebGPU under Chrome on a Mac may flush subnormal values to zero.

The skinny product behind [`Inference.linear`](/compiler/api/inference/), an
f32 `x` of a few rows times the transpose of an f32, bf16 or f16 weight read
where it lies, follows the goals too. Under accuracy each element is the
chain above, k in order from +0.0, the weight widened to f32 exactly. Under
speed, with fewer than 16 rows, it is summed in 64 lanes, an order a vector
unit runs at its width:

1. lane l is the chain from +0.0 of the products whose k is l modulo 64,
   below the last whole multiple of 64;
2. the remaining products, the last `k % 64`, are added to lanes 0, 1, 2, …
   in order;
3. the result is the 64 lanes added in order from +0.0.

Every multiply and every add is rounded on its own in both orders.

From 16 rows, speed runs it as the product above under speed: the weight is
widened to f32 and the matrix kernel computes each element, fused on arm64.
The 64-lane order is promised bit for bit only below 16 rows; from 16 rows
the result is the matrix kernel's, which can depend on the number of rows.
Where there is no matrix kernel (iOS, Android, Windows, wasm32) the 64 lanes
are used at every size.

### Where it runs

A product under 32768 multiply-adds runs on the calling thread. A larger one
is a [par block](/compiler/language/par/) of one work item for each element
of the result, so it runs where par runs a block, as `--par-style`, `XC_PAR`
and the learned choices decide:

- On a GPU, the runtime computes the result in tiles held in workgroup
  memory (Metal, CUDA, Vulkan, WebGPU). Each view is its storage's buffer,
  with its offset and strides; a storage stays on the device between
  products until the CPU writes it.
- On the CPU, the result is cut into tiles of rows and columns, one thread
  each. On x86-64, and on arm64 under speed, each tile is a call of the
  target's matrix kernel. On arm64 under accuracy the kernels would fuse, so
  each tile runs loops that keep every multiply and add apart, vectorised
  along the row. An operand whose elements along k (for `a`) or along the
  row (for `b`) are not adjacent is copied into a contiguous block first;
  so is a destination whose row elements are not adjacent, which is copied
  back after.

A product started inside another par block runs on that block's thread, one
element after another. A product whose element indices pass 2<sup>31</sup>
runs on the calling thread. `XC_PAR_MATMUL=0` runs the block's own loops
instead of the tiles, on the CPU and on a GPU.

### Cost

`c.matmul(a, b)` and `c = a.matmul(b)` on n × n `f32` tensors, against the
same product written as three plain loops (CPU) and as a par block over
`simd:` arrays (GPU), the two forms the compiler already runs as tiles. The
CPU machines are the arm64 macOS and x86-64 Linux machines of the
[performance page](/compiler/performance/), with all their threads; the GPUs
are the Mac's, through Metal (wall time of each product), and a discrete
NVIDIA GPU through CUDA, with the operands kept on the device
(`XC_PAR_RESIDENT=1`). GFLOP/s, each the median of seven runs (five at 4096)
after a warm-up.

| arm64 CPU | 256 | 512 | 1024 | 2048 | 4096 |
|---|---|---|---|---|---|
| three loops | 1525 | 2165 | 2424 | 2730 | 2391 |
| `c.matmul(a, b)`, speed | 1243 | 2097 | 2322 | 2650 | 2384 |
| `c = a.matmul(b)`, speed | 1291 | 1778 | 1760 | 2639 | 2423 |
| `c.matmul(a, b)`, accuracy | 150 | 234 | 212 | 250 | 260 |

| x86-64 CPU | 256 | 512 | 1024 | 2048 | 4096 |
|---|---|---|---|---|---|
| three loops | 541 | 1152 | 1746 | 1176 | 1302 |
| `c.matmul(a, b)`, accuracy | 493 | 1152 | 1782 | 1212 | 1309 |
| `c = a.matmul(b)`, accuracy | 466 | 949 | 1175 | 1036 | 1409 |

| GPU | 256 | 512 | 1024 | 2048 | 4096 |
|---|---|---|---|---|---|
| Metal, par block | 96 | 361 | 869 | 3179 | 5280 |
| Metal, `c.matmul(a, b)`, speed | 57 | 369 | 865 | 3042 | 5184 |
| Metal, `c.matmul(a, b)`, accuracy | 93 | 332 | 756 | 2660 | 4495 |
| CUDA, par block | 101 | 3835 | 12783 | 18553 | 19919 |
| CUDA, `c.matmul(a, b)`, speed | 103 | 3728 | 12558 | 18694 | 19881 |
| CUDA, `c.matmul(a, b)`, accuracy | 230 | 2826 | 8260 | 11808 | 12956 |

Written in place, a product runs as fast as the loops or the par block it
stands for. On the arm64 CPU under accuracy it runs at about a tenth of the
speed: the matrix kernels fuse, so the exact loops take their place. On a GPU
accuracy costs a third (a multiply and an add for each step, where speed
issues one fused instruction). A new result each time costs its allocation
on the CPU; on a discrete GPU, assigning it to a variable that already holds
a result on the device copies that one back first, and the product falls to
1.7 TFLOP/s at 4096.

## Block-scaled storage

A block-scaled tensor keeps small elements in blocks that share one scale, as
the OCP microscaling (MX) formats do. Its element type is `mx<E, B>`:

- E is the element type: `f8` (E4M3), `f8:pack(e5m2)`, `f4` (E2M1) or `i8`.
- B is the block length, a constant from 1 to 256. An `f4` block holds an even
  number of elements, so each block starts on a byte.
- Each block has one scale, a power of two from 2^-127 to 2^127, stored in
  one byte as `f8:pack(ue8m0)` does: byte s is 2^(s − 127), and 255 is NaN.

Blocks run along the last dimension: a block is B neighbouring elements of
one row, and the last block of a row is shorter when the row's length is not
a multiple of B. `mx<E, B, axis: n>` runs the blocks along dimension n
instead.

The OCP formats have names of their own:

| Name | Means |
|---|---|
| `mxfp8` | `mx<f8:pack(e4m3), 32>` |
| `mxfp8e5` | `mx<f8:pack(e5m2), 32>` |
| `mxfp4` | `mx<f4, 32>` |
| `mxint8` | `mx<i8, 32>` |

`mx<…>` and these names are only a tensor's element type: `mxfp4 x;` is an
error. `mx<E, R x C, scale: S>` scales tiles of the last two dimensions
instead of blocks (see [Tile-scaled storage](#tile-scaled-storage)).

```c
tensor<mxfp4, 2> q = (tensor<mxfp4, 2>)w;   // a scale for each 32 elements
tensor<f32, 2> back = (tensor<f32, 2>)q;    // every element exactly
f32 x = q[3, 70];                           // the element times its scale
q[3, 70] = 1.25;                            // the whole block is rounded again
```

### Storage

The elements are in the storage's buffer, as for a `tensor<E, R>`: an `f4`
element takes half a byte. The scales are in a second page-aligned buffer, one
byte for each block, which the same storage holds, so the two go together.
`new tensor<mxfp4, R>(…)` gives zero elements, each block with the scale
2^-127 (byte 0).

`q.elements()` is a `tensor<E, R>` view of the elements, and `q.scales()` a
`tensor<u8, R>` view of the scales, whose blocked dimension is the tensor's
divided by B, rounded up. Loaders and C read and write the two areas through
them: safetensors stores MXFP8 and MXFP4 as these two arrays. A block-scaled
tensor has no `data()` or `bytes()`.

### Converting

The tensor cast converts both ways, from and to any element type. It is the
kernel of an element-wise expression, run on the CPU's threads or a GPU as
the others are (see [Computing with block-scaled
tensors](#computing-with-block-scaled-tensors)).

Into block-scaled storage, each block is quantised in `f32`:

1. amax is the block's largest finite magnitude, at least 1e-4.
2. The scale is the power of two at or above amax × (1 / max(E)), the factor
   rounded to `f32` first. max(E) is 448 for `f8`, 57344 for
   `f8:pack(e5m2)`, 6 for `f4` and 127/64 for `i8`. The scale is at most
   2^127.
3. Each element is v / scale rounded to the nearest element, a tie to the
   even one, saturating at the largest. An `i8` element is an integer times
   2^-6.

Every shape of `mx` uses this rule, blocks and tiles alike.

**This departs from the OCP MX v1.0 specification.** Its reference
conversion takes the power of two below, 2^(⌊log2(amax)⌋ − emax), so a
block's largest values can clip to max(E). xc rounds up, as the makers of
the published model checkpoints do, for three reasons:

- No element clips.
- A block's outliers matter more to a model than the last bit of its small
  values, which rounding up can cost.
- It reproduces the published checkpoints byte for byte. Requantising the
  dequantised weights gave the stored scales and elements for every MXFP8
  block of MiniMax-M3 checked (the OCP rule: 94% of the blocks), every `bf16`
  tile of the Qwen3.8 FP8 models and every `e8m0` tile of
  DeepSeek-V4.1-Flash.

Reading MX data is unaffected. Each element decodes as E × 2^X, as the
specification gives it, so xc reads MX data made by either rule.

Out of block-scaled storage, each element is E × 2^X. `f64` holds every such
value exactly, and `f32` holds every value of a tensor converted from `f32`.

| Value in a block | `f8` (E4M3) | `f8:pack(e5m2)` | `f4`, `i8` |
|---|---|---|---|
| NaN | that element is NaN | that element is NaN | the block's scale is NaN, so every element of the block is NaN |
| ±infinity | that element is NaN | that element is ±infinity | the block's scale is NaN |
| small elements | rounded to the subnormals or to zero | likewise | rounded to the nearest, or to zero |

A block of zeros keeps each zero's sign (`i8` has no −0) and takes the scale
of amax 1e-4: 2^-22 for `f8`, 2^-29 for `f8:pack(e5m2)`, 2^-15 for `f4` and
2^-14 for `i8`. A block whose values are all far below 1e-4 rounds to zeros.
A block whose amax is above max(E) × 2^127 (from `f64`, or from `f32` in `i8`)
takes the scale 2^127, and its elements saturate.

`f4` and `i8` have no NaN or infinity, so in those formats one non-finite
value poisons its whole block: every element of its 32 (or B) reads as NaN.
Clean non-finite values out of a tensor before converting it to `mxfp4` or
`mxint8` if the rest of the block matters.

### Elements

`q[i, j]` reads an element exactly, as an `f32`. A write re-rounds the whole
block: the block is decoded, the element replaced, the scale chosen again,
and every element of the block encoded again. A single-element write costs a
block. When the scale changes the block's other elements are rounded again:
a value beyond the block's largest raises the scale, and the small elements
lose bits.

### Views of block-scaled storage

A slice along the blocked dimension that starts and ends on block boundaries
is a view, as for any tensor; ending at the dimension's end counts as a
boundary. Any other slice along that dimension, and an index there, is a copy
into new blocks that start at the slice's start, so its elements are rounded
again. The compiler warns when it sees this: an index on the blocked
dimension, or a constant bound that is not a multiple of B. A bound known only
as the program runs copies without a warning. The other dimensions slice
freely. `copy()` copies every block exactly.

`q.transpose()` and `q.permute(…)` are views that move the blocked dimension
with its blocks: the result is blocked along the dimension the blocked one
goes to, so the transpose of a `tensor<mxfp4, 2>` is a
`tensor<mx<f4, 32, axis: 0>, 2>`, and transposing it again gives a
`tensor<mxfp4, 2>`. The scales are permuted with the elements, and nothing is
copied. `view`, `reshape` and `broadcast` could split or repeat a block, and
are errors: `copy()` or convert the tensor first.

A slice that is written, as the target of an assignment, must be a view:
one that does not start and end on block boundaries along the blocked
dimension would be a copy, and the write would be lost. A constant bound off
a boundary, or an index on the blocked dimension, is an error as the program
compiles; a bound known only as it runs stops the program with a report, as
a failed bounds check does.

### Computing with block-scaled tensors

A block-scaled tensor is an operand of any element-wise expression, and its
elements read as `f32`, so it mixes with any float operand by the usual
[element type rules](#element-types). In an `f64` expression its elements are
read in `f64`, where every element times every scale is exact. The kernel
reads each element through its own type and scales it by its block's scale
byte, exactly, so the result is what the same expression over `q[i, j]` gives.

```c
tensor<f32, 2> y = q * w + b;                  // q a tensor<mxfp8, 2>
tensor<mxfp4, 2> p = (tensor<mxfp4, 2>)(a * b); // encoded block by block
p[.., 0..64] = c[.., 0..64] * 2.0;              // two blocks of each row
p += a;                                         // reads its own blocks
```

A block-scaled destination (a new result of a cast, a slice written in
place, a compound assignment) is written a block at a time, never a part of
one: the kernel computes the block's values, chooses its scale by the rule
of [Converting](#converting), and encodes every value with that scale, so the
stored block is what converting those values gives. It takes any float value
(an integer tensor needs a cast); `f64` values are encoded from `f64`. A cast
from one block-scaled format to another goes through `f32`. An operand that
shares the destination's storage, or its scales, is copied first.

The work is split on block boundaries: each work item, on the CPU's threads
or on a GPU, writes whole blocks, so two of them never write one block. An
`f4` destination whose blocks do not all start on a byte (an odd stride, or
rows of odd length) is written on the calling thread.

### Block-scaled tensors in par blocks

A [`par` block](#in-a-par-block) may read block-scaled elements, with the
rules for any tensor; it runs on the CPU's threads, since an element read
follows the storage's scale bytes, which a GPU version cannot follow, and the
compiler says so. A block that writes block-scaled elements runs serially,
with a warning: each write re-rounds a whole block, which two work items
could share. A tensor expression writes whole blocks in parallel, and is the
way to fill a block-scaled tensor in parallel.

### Block-scaled tensors on a GPU

Every block-scaled expression has a Metal, CUDA, Vulkan and WebGPU version,
bit for bit the CPU's: the decoding and the encoding are integer operations
on the floats' bits, so a GPU that flushes subnormals gives the same bytes.
The kernel passes a block-scaled tensor as two buffers, its elements and its
scales, and par keeps each as it keeps any buffer, copying it only when the
device's copy is out of date. Indices are 32-bit, so the Raspberry Pi 5's GPU
runs these kernels too. Encoding `f64` values is done on the CPU.

### Matrix products of block-scaled tensors

`a.matmul(b)` takes a block-scaled `a`, `b` or both, rank 2. Each block-scaled
operand is converted to `f32` (to `f64` when the other operand is
`tensor<f64, 2>`) by a kernel that decodes it block by block, and the product
is that type's [matrix multiply](#matrix-multiply), so it is the product of
the operands' exact values, in tiles on the CPU's threads or a GPU. A
transposed operand is a view, so `a.matmul(q.transpose())` decodes `q`
blocked down its columns. The decoded copy costs one more pass and four bytes
an element. `c.matmul(a, b)` into a block-scaled `c` is an error;
`c[.., ..] = a.matmul(b)` encodes the product block by block.

### Tile-scaled storage

`mx<E, R x C, scale: S>` gives one scale to each R × C tile of a tensor's last
two dimensions, as the block-FP8 checkpoints of large language models store
their weights. R and C are constants from 1 to 256. E is any element type
`mx<E, B>` takes. S, the scale's type, is `e8m0` (also written `ue8m0`),
`bf16`, `f16` or `f32`. It is optional, and the default is `e8m0`: the
tensor then keeps one scale byte per tile, as a block does, and the
checkpoints of that layout use it. The tensor's rank is 2 or more; a rank-3
tensor has one grid of tiles for each leading index. Where a dimension is
not a multiple of the tile, the tiles at the bottom and the right edge are
shorter: a 2560 × 640 tensor in 128 × 128 tiles has 20 × 5 tiles.

Two layouts have names of their own:

| Name | Means |
|---|---|
| `fp8block` | `mx<f8:pack(e4m3), 128 x 128, scale: bf16>` |
| `fp8block32` | `mx<f8:pack(e4m3), 128 x 128, scale: f32>` |

```c
tensor<fp8block, 2> w = (tensor<fp8block, 2>)a;       // a bf16 scale per 128 x 128 tile
tensor<mx<f8, 32 x 32>, 2> v = (tensor<mx<f8, 32 x 32>, 2>)a;   // e8m0 scales
f32 x = w[300, 7];                                     // the element times its tile's scale
```

The layouts of the checkpoints this was built against:

| Model | Tile | Scale |
|---|---|---|
| Qwen3.8 FP8 models | 128 × 128 | bf16 |
| GLM-5.3 | 128 × 128 | f32 |
| LongCat-2.0-FP8 | 128 × 128 (config `weight_block_size`) | not located |
| DeepSeek-V4-Pro | 128 × 128 | e8m0 |
| DeepSeek-V4.1-Flash | 32 × 32 | e8m0 (its scale tensors are named `<x>.scale`) |

**Storage.** The elements are stored as for `mx<E, B>`, row-major. The scales
are a second buffer of S, shaped like the tensor with each of the last two
dimensions divided by its tile side, rounded up: the shape the checkpoints
give their `weight_scale_inv`. `q.elements()` is a `tensor<E, R>` view, and
`q.scales()` a `tensor<u8, R>` view for `e8m0` or a `tensor<S, R>` view for
the others. `new` gives zero elements and zero scales.

**Reading.** An element reads as its value times its tile's scale: the
scale multiplies, as a checkpoint's `scale_inv` does (value = element ×
scale_inv). With an `e8m0` scale the product is exact, as for `mx<E, B>`;
with `bf16` or `f16` it is exact in `f32`; with `f32` it is one `f32`
multiply, rounded to nearest. So `(tensor<f32, 2>)q` gives what
`element.float() * scale_inv` gives in Python.

**Converting.** The cast into tile-scaled storage quantises each tile by the
rule for blocks (see [Converting](#converting)), which is DeepSeek's
reference quantiser, with the scale rounded to S: up to a power of two for
`e8m0`, to nearest even for `bf16` and `f16` (saturating at their largest
finite value), and not at all for `f32`. With a scale other than `e8m0`, each
element is x / scale divided in `f32`.

Non-finite values follow the rules for blocks: in `f8` a NaN or an infinity
becomes that element's NaN, `f8:pack(e5m2)` keeps infinities, and in `f4` and
`i8` one non-finite value makes the tile's scale NaN.

**Writes and views.** These follow the rules for blocks. A write re-rounds
its whole tile: R × C elements decoded, one replaced, the scale chosen again
and the tile encoded again, so a single-element write of an `fp8block`
tensor costs 16384 elements. A slice keeps the last two dimensions as ranges;
it is a view when they start and end on tile boundaries (or at the
dimension's end), otherwise a copy into new tiles, rounded again, with the
warning blocks give. An index on either of the last two dimensions is an
error. The leading dimensions slice freely. `copy()` copies the elements and
the scales as they are. `transpose()`, `permute(…)`, `view`, `reshape` and
`broadcast` are errors for now: convert the tensor first.

**Computing.** A tile-scaled tensor is an operand of any element-wise
expression and of `matmul`, decoded as it is read. A tile-scaled destination
is written a tile at a time, on the CPU's threads or a GPU, bit for bit the
same everywhere: the division is done on the floats' bits in integers. An
`f4` destination is written on the calling thread. Values are quantised from
`f32`, so an `f64` expression is rounded to `f32` first. A tile is one work
item, so a tensor with few tiles uses few threads.

### Cost of block-scaled storage

Reading an mx operand costs a scale byte and a decode for each element;
writing an mx destination computes each block's values twice (once for the
scale, once to encode them) and encodes each in integer steps. A
single-element write `q[i, j] = v` costs a whole block.

At 2^24 elements, in milliseconds, each the median of seven runs after a
warm-up, writing into existing tensors (`q[.., ..] = a` encodes into an mx
tensor, `d[.., ..] = …` writes an `f32` one). The CPU machines are the arm64
macOS and x86-64 Linux machines of the [performance page](/compiler/performance/),
with all their threads; the GPUs are the Mac's, through Metal, and a discrete
NVIDIA GPU through CUDA with the tensors kept on the device
(`XC_PAR_RESIDENT=1`), both wall times.

| | arm64 CPU | x86-64 CPU | Metal | CUDA |
|---|---|---|---|---|
| `q[.., ..] = a`, mxfp8 | 15.1 | 12.5 | 3.4 | 1.3 |
| `q[.., ..] = a`, mxfp4 | 14.4 | 12.3 | 3.5 | 0.8 |
| `d[.., ..] = (tensor<f32, 2>)q`, mxfp8 | 4.8 | 3.9 | 4.5 | 0.3 |
| `d[.., ..] = (tensor<f32, 2>)q`, mxfp4 | 5.4 | 4.2 | 4.4 | 0.3 |
| `d[.., ..] = a * b + c`, all f32 | 1.0 | 5.3 | 5.8 | 0.5 |
| `d[.., ..] = a * b + c`, `a` mxfp8 | 6.3 | 4.7 | 5.6 | 0.4 |
| `d[.., ..] = a * b + c`, `a` mxfp4 | 6.8 | 5.1 | 5.0 | 0.4 |
| `q[.., ..] = a * b + c`, mxfp8 | 23.6 | 14.9 | 5.9 | 2.3 |

An mx operand moves a quarter (mxfp8) or an eighth (mxfp4) of an `f32`
operand's bytes, which pays where an expression waits on memory (the x86-64
CPU, the GPUs); the arm64 CPU, whose `f32` loop keeps up with its memory,
spends the difference on decoding. Encoding is the expensive direction on
the CPUs. The Metal times are mostly the cost of a dispatch at this size.

## Value semantics

A tensor value behaves like a [stack instance](/compiler/language/classes/#stack-instance)
of a class that refers to the storage:

- `tensor<f32, 2> b = a;`, passing `a` to a function, returning it and storing
  it in a field of a class each copy the view and add a reference to the
  storage.
- A struct cannot hold a tensor, since copying a struct copies its bytes and
  counts no references. Hold the tensor in a class.
- When a value goes out of scope, or is overwritten, its reference is dropped.
  The storage and its buffer are freed when the last value referring to them
  goes.
- `&t` follows the rules for a stack instance: the variable moves to the heap
  and its address is a strong reference.
- `==` and `!=` compare elements, as the other comparisons do (see
  [Expressions](#expressions)): `a == b` is a `tensor<bool, R>`, not a
  condition. To ask whether two values are views of one storage, compare
  their shapes, strides and `data()` pointers.

```c
tensor<i32, 1> a = new tensor<i32, 1>(4);
tensor<i32, 1> b = a;     // the same storage
b[0] = 7;                 // a[0] is 7 too
```

`TensorStorage.live()` gives the number of storages alive, for tests.

## Checked builds

With [`-fbounds-check`](/compiler/usage/cli/#checked-builds), each index is
checked against its dimension's shape before the element is reached. A
failure reports the subscript's site with the dimension, the index and the
shape, and stops the program with status 134:

```
=== xcc: out-of-bounds access ===
  at grid.xc:8:13, dimension 1
  array: index 3, but it holds 3 elements
```

A slice is checked before it is taken: each range must keep
`0 ≤ start ≤ end ≤ shape`, and each index in it must be below its
dimension's shape. A failure reports the slice's site, the dimension and the
bounds:

```
=== xcc: out-of-bounds slice ===
  at grid.xc:12:25, dimension 1
  slice 1..5, but the dimension holds 3 elements
```

`t.shape(k)` and `t.stride(k)` check k. Without the flag there are no checks.
The checks of `view`, `reshape` and `broadcast` run in every build.

## In a par block

A [`par` block](/compiler/language/par/) may read and write tensor elements,
and runs on the CPU's threads or a GPU as any block does (see
[On a GPU](#on-a-gpu)).

Two tensor values may share one storage, so the block's work items must be
independent in a form the compiler can check:

- The block writes through one tensor value only. Writes through two values
  are refused, even if they are different storages. The exception is two
  slices of one tensor that split its first dimension at the same place,
  `a = t[lo..h, …]` and `b = t[h.., …]`, with a, b and t each assigned only
  where they are declared (or parameters never assigned) and h the same
  expression in both, made of literals and such names. They share no element,
  so the block may write both.
- Every write to a tensor has one first index, `k × i + c` with k not 0, in
  the block's index i. Each work item then writes its own rows.
- A read of a written tensor has its first index too, and so does a read of
  any other tensor of the same element type, since it may share the written
  tensor's storage (a copy, a view, a parameter, a field). The exception is two
  tensors known to be different storages: locals that are each made by their
  own `new tensor<…>(…)` and never assigned again or have their address
  taken, or views of two such locals taken by slicing, `transpose()`,
  `permute(…)` or `view(…)`. The other one may be read anywhere. Tensors of
  another element type may be read anywhere.

A view's first index is not the storage's: a slice that starts at row 1, read
at the written row, reaches the next row of the storage. So when a block
writes a tensor that may share a storage with another tensor of its element
type that it reads, it checks as it starts whether the two are views of one
storage with different offsets or strides, and whether the written one
repeats elements (a broadcast). If either holds, the block runs on the
calling thread, one work item after another, as its source reads. A view
never counts as made by `new` for these rules.

A block that breaks a rule is refused, and the message says what to do:
"writes the tensor 't' and reads the tensor 'u' at a different row; they may
share storage: read 'u' at the same row, or copy it first". A loop that
`--par-style=auto` would make into a block runs serially instead.

```c
par scale
{
    for (u64 i in 0..rows)
        for (u64 j in 0..cols)
            out[i, j] = in[i, j] * 2.0 + in[rows - 1 - i, j];
}
```

## On a GPU

Tensor work runs on Metal, CUDA, Vulkan and WebGPU: a par block that reads
and writes tensor elements, and the kernel of every tensor expression, have
GPU versions, and par chooses the device as for any block. Results are the
CPU's, bit for bit, under the rules below.

- **Layout.** The kernel takes each tensor as its storage's elements (one
  buffer), its offset and its strides, and reads element (i, j, …) at
  offset + i × stride₀ + j × stride₁ + …, as the CPU does. Every view of
  one storage is the same buffer, so a transposed, sliced or broadcast view
  costs nothing to pass. An expression has a contiguous version and a strided
  one, chosen as it starts (above). A par block uses the strided form;
  `XC_PAR_REPORT=1` says how many tensors it passes that way.
- **Element types.** Every element type: integers, `bool`, `f32`, `f64`
  where the GPU has doubles (CUDA), and `f16`, `bf16`, `f8` and the packs,
  which the kernel converts in integer operations as on the CPU. An `f4`
  tensor is read on the GPU. A block that writes `f4` elements stays on the
  CPU, since a view's elements need not pair up into the bytes one GPU thread
  owns, and so does an expression that writes into an `f4` destination; a new
  `f4` result is computed on the GPU, two elements to a thread.
- **Copies.** A storage is copied to a device only when the device's copy is
  older than the host's, and back only when the device wrote it; a write on
  the CPU through any view makes every device copy stale. Apple GPUs share
  the memory and copy nothing. `XC_PAR_REPORT=1` names each copy, each buffer
  shared in place, and each output written whole on the device.
- **Overlap.** The run-time checks of [In a par block](#in-a-par-block) come
  first: a block whose tensors overlap in another layout runs on the calling
  thread, never on a GPU. An expression whose operand shares the
  destination's storage computes into a temporary and then copies it in,
  both steps on the device par picks.
- **Maths.** `+`, `-`, `*`, integer `/` and `%`, comparisons, `Math.abs` and
  `Math.sqrt` give the CPU's results on every GPU under either goal (division
  and square root through correctly rounded routines where the GPU's are
  not). `Math.sin`, `cos`, `tan`, `atan`, `exp`, `ln` and `pow` differ
  between each GPU's library and the CPU's: an expression that calls one
  stays on the CPU unless its goal is speed (`#goal speed`, `-fgoal=speed`),
  where the GPU's own versions are used. A par block follows par's rule
  for these functions ([Speed or accuracy](/compiler/language/par/#speed-or-accuracy)): under accuracy the Metal version is precise to about one ULP, and the other GPUs leave such a block on the CPU.
- **What keeps the CPU.** A block that passes a tensor to a function or reads
  its shape, members or bounds (`-fbounds-check`) has no GPU version, and the
  compiler says so. Offsets and strides are 64-bit integers, so a Vulkan
  device without them (the Raspberry Pi 5's) runs tensor work on the CPU,
  except [matrix products](#matrix-multiply) and
  [block-scaled expressions](#block-scaled-tensors-on-a-gpu), whose indices
  fit 32 bits.

## C

C has no tensor type. A function C calls or defines, written `extern`, cannot
take or return a tensor. Pass `t.data()` and the shape instead:

```c
extern void scale(f32* p, u64 n, f32 by);
scale(m.data(), m.count, 2.0);
```

## Across modules

Tensor types appear in a library's interface like any other type: a library
function `tensor<f32, 2> make(u64 r, u64 c)` can be called from a client that
has only the interface. So can one that returns a view, such as
`tensor<f32, 1> column(tensor<f32, 2> t, u64 j)` returning `t[.., j]`.

## Loading and saving

A `tensor<T, R>` has its element type and rank in its type. The Foundation
class [`Tensor`](/compiler/api/tensor/) holds one whose type is known only at
run time. It loads and saves safetensors files, and loads GGUF files:

```c
#import "Tensor.xc"

Map<String, Tensor>* w = Tensor.load("model.safetensors");   // throws a TensorError
tensor<bf16, 2> m = w.get(String.withCString("embed.weight")).as<bf16, 2>();
```

`as<T, R>()` checks the element type and rank once and gives a view of the
same storage, which for a loaded file is the mapped file itself.
`Tensor.of(t)` wraps a `tensor<T, R>` the same way, for `Tensor.save` or a
collection. A GGUF tensor of a quantised type, such as `Q4_K`, keeps its
blocks; `dequantize()` gives its values as an `F32` tensor.

## Inference operations

The Foundation class [`Inference`](/compiler/api/inference/) holds the
operations of a transformer's forward pass on `tensor<T, R>` values: rmsNorm,
rotary embeddings, softmax, silu and swiglu, grouped-query attention over a
`KVCache`, the embedding gather, and a `Sampler` with temperature, top-k and
top-p. Each gives the bits of a plain loop doing the same operations in the
same order. [`Qwen35`](/compiler/api/qwen35/) puts them together into a
decoder for Qwen3.5-architecture checkpoints.

```c
#import "Inference.xc"

tensor<f32, 2> h = Inference.rmsNorm(x, w, 1e-5);
Inference.ropeHalves(q, pos, 500000.0, 128);
cache.append(k, v);
tensor<f32, 3> o = Inference.attention(q, cache.keys(), cache.values(), true);
```

## Worked example

```c
#import "Stdio.xc"

tensor<f32, 2> identity(u64 n)
{
    tensor<f32, 2> m = new tensor<f32, 2>(n, n);
    for (u64 i = 0; i < n; i++)
        m[i, i] = 1.0;
    return m;
}

f32 trace(tensor<f32, 2> m)
{
    f32 s = 0.0;
    for (u64 i = 0; i < m.shape(0); i++)
        s += m[i, i];
    return s;
}

i32 main(void)
{
    tensor<f32, 2> m = identity(3);
    m[0, 2] = 2.5;
    m[1, 1] += 4.0;
    Stdio.printf("rank %d, %d x %d, %d elements\n", (i32)m.rank, (i32)m.shape(0), (i32)m.shape(1), (i32)m.count);
    Stdio.printf("strides %d %d, contiguous %d\n", (i32)m.stride(0), (i32)m.stride(1), m.isContiguous ? 1 : 0);
    Stdio.printf("trace %.1f\n", trace(m));

    tensor<f32, 2> view = m;          // the same storage
    view[2, 0] = 7.0;
    Stdio.printf("m[2, 0] %.1f\n", m[2, 0]);

    f32* p = m.data();                // row major: element [0, 2] is p[2]
    Stdio.printf("p[2] %.1f\n", p[2]);
    Stdio.printf("storages alive %d\n", (i32)TensorStorage.live());
    return 0;
}
```

```
rank 2, 3 x 3, 9 elements
strides 3 1, contiguous 1
trace 7.0
m[2, 0] 7.0
p[2] 2.5
storages alive 1
```
