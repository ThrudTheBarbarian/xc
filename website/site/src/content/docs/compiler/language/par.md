---
title: Parallel blocks
description: par blocks — a loop whose iterations run in parallel, with reductions — on the CPU's threads and on the GPU (Metal, CUDA, Vulkan and WebGPU).
---

 A `par` block marks a loop whose iterations are independent, so
the compiler may run them in parallel: on the CPU's threads, or on the GPU
where there is one (see below). The same source has to run on both, which is
why the rules about what a block may contain are stricter than for an ordinary
loop.

```c
#import "Par.xc"

u32 a[100000];
u32 sum = 0;
u32 best = 0;
par fill :reduce(+ sum) :reduce(max best)
    {
    for (u32 i in 0..100000)
        {
        a[i] = (i * 3) % 1000;
        sum = sum + a[i];
        if (a[i] > best)
            best = a[i];
        }
    }
```

A program that uses `par` imports `Par.xc`, its runtime.

## The shape

`par [name] (:reduce(op variable))* { for (T i in a..b) { … } }`

or, for a running total, `par [name] :scan(op variable) [:goal(…)] { for (T i in a..b) { … } }`

or, `par [name] :grid(w, h[, d]) (:reduce(op variable))* { … }`
over the points of a grid (see [Grids](#grids)).

- The body is **one ascending loop** over a range: `a..b` (up to but not
  including `b`) or `a...b` (including `b`), stepping by one. Each iteration is
  a work item.
- The **name** is optional (`par fill`). It names the block in messages, in
  `XC_PAR_REPORT=1`, and to [`Par.device`](#which-device), which sets one block's
  device; an unnamed block goes by `file:line`.
- `par` is not a reserved word: it starts a block only where a block can start,
  so a variable called `par` still works.

## Grids

 `:grid(w, h)` or `:grid(w, h, d)` makes the
work items the points of a 2-D or 3-D grid, and the body is then any code,
run once for each point, rather than one loop:

```c
#import "Par.xc"

#define W 1920
#define H 1080

u32 image[W * H];

par shade :grid(W, H)
    {
    if (par.x == 0 || par.y == 0)
        {
        image[par.y * par.width + par.x] = 0;
        return;
        }
    image[par.y * par.width + par.x] = par.x ^ par.y;
    }
```

- **`par.x`, `par.y` and `par.z`** are the work item's point, from 0. In a
  2-D grid `par.z` is 0.
- **`par.width`, `par.height` and `par.depth`** are the grid's size. In a 2-D
  grid `par.depth` is 1.
- The sizes are any integer expressions, worked out once before the block
  runs. All of these values are `u32`, and a grid has at most 2³² points.
- **`return;` ends the work item.** It takes no value, and it may not be
  inside a loop of the body's own, where it would only end that loop. To leave
  such a loop early, `break` out of it and return after it.
- `break` and `continue` work inside the body's own loops and switches. A
  `break` that would leave the body is refused; use `return`.
- Reductions and `:goal` work as they do for the loop form.
- Inside a `:grid` body, `par.x` and the others always mean the grid, even
  where a variable called `par` is in scope.

Points are numbered with `x` changing fastest, so `par.y * par.width + par.x`
(or `(par.z * par.height + par.y) * par.width + par.x` in 3-D) is the work
item's own element of a row-major array. The compiler knows that index is
different for every work item, so writing through it needs no warning (see
[Independent work items](#independent-work-items)); the same holds
when the grid's size is a constant and the index spells it out, as
`par.y * 640 + par.x` under `:grid(640, 480)` does.

A grid block has the same limits as the loop form (see
[What a body may contain](#what-a-body-may-contain)). It runs on the CPU's threads or on the GPU in the same way.

## What the body sees

The body reads the variables around it, and works on arrays declared outside it:

- **Arrays** are shared: every work item reads and writes the same array, so
  `a[i] = …` lands in the caller's array.
- **Scalars and structs** are copied into each work item. The body may read them
  but may not assign to them, because every work item has its own copy and the
  write would be lost. The compiler refuses such an assignment and says why.
- To combine values across work items, use a **reduction**.
- Names beginning `__par_` are the block's own: it cannot capture a variable
  so named. A struct cannot be captured under one of the names the block's
  class uses (`run`, `go`, `lo`, `hi`, `merge`, `copyChunk`, `parName`,
  `gpuSource`, `gpuLength`, `gpuGlobal`, `gpuGlobalBytes`, `gpuReadsOnly`,
  `gpuReadsOnlyGlobal` or `gpuWritesAll`); a number, a pointer or an array
  may have any of those names. The compiler names a capture it refuses.

## Reductions

`:reduce(op variable)` names a variable declared before the block and the
operator that combines it: `+`, `*`, `&`, `|`, `^`, `min` or `max`. Inside the
body the variable is updated as usual (`sum = sum + a[i]`, or
`if (a[i] > best) best = a[i]`). Each thread works on its own copy, and the
copies are combined at the end with the variable's value before the block, so
`sum` above ends as its starting value plus every element.

Integer reductions give the same result whatever the number of threads. A
floating-point sum can differ in its last bits from a sequential one, because
addition in a different order rounds differently.

`:reduce(op array[])` names an array instead, for a body that updates it
through an index read from data, such as a histogram:

```c
u32 hist[256];
par count :reduce(+ hist[])
{
    for (u32 i in 0..n)
        hist[key[i]] = hist[key[i]] + 1;
}
```

The operator is `+`, `|`, `&` or `^`, and the array is a local or global
one-dimensional array of integers whose size is known when the program is
built. The body may use the array only to update an element with the
operator, as `h[k] op= x`, `h[k]++` (for `+`) or `h[k] = h[k] op x` with the
same index on both sides. Each thread updates its own copy of the array, filled with the
operator's identity, and the copies are combined into the array when the block
ends, so the result is the sequential loop's.

The operator can also be `min` or `max`, for a body that keeps each element
the smallest or largest value it sees:

```c
u32 low[256];                   // filled with 0xffffffff before the block
par lowest :reduce(min low[])
{
    for (u32 i in 0..n)
        if (v[i] < low[key[i]])
            low[key[i]] = v[i];
}
```

The update is a test of the value against the element followed by a store of
that same value: `<` or `<=` for `min`, `>` or `>=` for `max`, written either
way round (`low[k] > x` is `x < low[k]`). The element's type decides whether
the comparison is signed. Each thread's copy starts from the identity of the
operator (the type's largest value for `min`, its smallest for `max`).

A block whose array holds 8-, 16- or 32-bit integers also has a GPU version
on Metal, CUDA, Vulkan and WebGPU. The GPU works on 32-bit elements: an 8- or
16-bit array is copied into a 32-bit one before the block (a signed one
sign-extended) and the result is copied back, which gives the same elements
as the CPU, since `+`, `|`, `&` and `^` keep the low bits alike and a minimum
or maximum is one of the values. An array of up to 16 KB (4096 32-bit
elements) is updated in a copy each workgroup keeps in its own memory, with
atomic operations, and each copy is folded into the array with one atomic
operation per element it changed. A larger array is updated with atomic
operations on the array itself. The GPU updates the array in place, so such a
block runs on one device at a time: the GPU or the CPU's threads, never split
between them. `min` and `max` use the GPU's signed or unsigned atomic minimum
and maximum. Over 64-bit integers the block runs on the CPU's threads, and
the compiler says why.

## Running totals: `:scan`

`:scan(op variable)` turns a running total into a block: a loop that updates
a variable and stores its value at each element.

```c
i64 total = 0;
par prefix :scan(+ total)
{
    for (u32 i in 0..n)
    {
        total += x[i];      // inclusive: out[i] includes x[i]
        out[i] = total;
    }
}
```

Storing before the update (`out[i] = total; total += x[i];`) gives the
exclusive form, where `out[i]` holds the total of the elements before `i`.
After the block `total` holds the overall total, as with `:reduce`.

The operator is `+`, `|`, `&`, `^`, `min` or `max`. In the body the variable
is updated with the operator (`total += e`, `total = total + e` or `total++`
for `+`; `if (e < low) low = e;` for `min` and `if (e > high) high = e;` for
`max`) and stored with `a[i] = total;`, where `i` is the loop's counter and
`a` an array the body uses for nothing else. The compiler reports any other
use. The block's body is the one loop, and the loop has no `break`,
`return` or `goto`.

The loop runs as two blocks, on the CPU's threads or the GPU like any
other block. The range is split into slices of 256 elements. The first
block runs each slice in order, with its own running value starting at the
operator's identity, and stores those values. The slices' totals are then
combined in order, and the second block combines each slice's starting
offset into its elements. The body runs once per element. Integer results
match the sequential loop exactly, on every device. A `float` or `double`
scan takes `+` only. Under `:goal(speed)`, the default, it runs as blocks,
and like a floating-point reduction it can differ from the sequential loop
in its last bits. Under `:goal(accuracy)` the loop runs sequentially. The
blocks can go to the GPU when the loop's range starts at a constant, such
as `0..n`; a range that starts at a variable runs on the CPU's threads. A
range of fewer than 65536 elements runs as the loop, sequentially, since
waking the threads would cost more than the work.

A scan with nothing else in its loop is limited by memory bandwidth, and it
gains most when the loop also does work around the running total.

## Threads

The range is split into one contiguous chunk per CPU thread (`Thread.cpuCount`).
Setting `XC_PAR_THREADS=<n>` in the environment chooses the number of threads for
one run; `XC_PAR_THREADS=1` runs the block on the calling thread alone. On
targets without threads (`xt6502`, `m68k`), and on `wasm32`, where threads
would make the page need cross-origin isolation, the whole range runs on the
calling thread (or on the GPU through WebGPU).

On Linux each of the block's threads is pinned to its own CPU, taken from the
CPUs the process may use, so `taskset` and container limits still apply.
The calling thread keeps the CPU it runs on when its first block starts, and
the other threads take the CPUs after it, so programs running blocks at the
same time spread over the machine. `XC_PAR_PIN=0` leaves the threads unpinned.

### Small floats on the GPU

A block that computes in `f16`, `bf16`, `f8`, `f4` or another 16- or 8-bit
pack has a kernel for every GPU interface, and its results are the CPU's, bit
for bit: each operation is rounded to the element type, whatever the block's
goal.

| GPU interface | `f16` | `bf16` | `f8` and the other packs |
|---|---|---|---|
| Metal | converted to and from `float` in Metal's `half`; `+ - * /` in `float`, rounded back | converted in the kernel; `+ - * /`, square roots and comparisons in integer arithmetic | converted in the kernel; arithmetic in `float` |
| CUDA | converted in the kernel; arithmetic in `float` | converted in the kernel; arithmetic in `float` | converted in the kernel; arithmetic in `float` |
| Vulkan and WebGPU | converted in the kernel; arithmetic in `float` | as Metal | converted in the kernel; arithmetic in `float` |

"Converted in the kernel" means integer operations that every GPU has, the
same steps as the CPU's routines, so no device feature is needed (no
`shaderFloat16`, no `shader-f16`) and every device runs these kernels. The
arrays are 16- and 8-bit buffers, as `u16` and `u8` arrays are; an f4 array is
a buffer of its bytes. One `float`
rounding gives the correctly rounded `f16`, `bf16` or `f8` result, so the
rounded `float` operation is exact. The kernels use the precise forms of the
`float` operations even when the block's goal is speed: correctly rounded
division (Metal's own; Vulkan and WebGPU divide in integer arithmetic, as for
an accuracy block), and Metal compiles them without fast maths.

`bf16` values, and the products and quotients of `f16:pack(e7m8)` values,
reach below `float`'s smallest normal value, and GPUs may flush such `float`s
to zero (Apple's do, through Metal and through WebGPU). A block in those packs
does its `float` `+ - * /`, square roots and comparisons in integer
arithmetic on Metal, Vulkan and WebGPU, so subnormals are kept as the CPU
keeps them. CUDA keeps subnormals in its own arithmetic.

A NaN result is a NaN on every device, but which NaN (its payload and sign)
an operation returns is the device's own, as it differs between CPUs.
`XC_PAR_REPORT=1` names the packs a block converts each time it runs on the
GPU:

```
par: scale: computes in f16, bf16 on the GPU, converting in the kernel
```

A block that writes an f4 array runs on the GPU with the layout the next
section describes, and `XC_PAR_REPORT=1` says so:

```
par: quant: f4 pairs per thread: 2 items a thread, each thread's first on the block's parity, so no two threads write one byte
```

### f4 arrays

An f4 array packs two elements to a byte, and writing an element rewrites its
byte (see [f4 arrays](/compiler/language/types/#f4-and-f4-arrays)), so two
threads must never write the two elements of one byte. A block that writes an
f4 array at the item's own element, `a[k * i + c]`, has its range split so
that every chunk but the first starts where `k * i + c` is even: each chunk is
a whole number of bytes, and a chunk can be one item longer or shorter than an
equal split. With an even `k` the items never share a byte, and the split is
the usual one.

On a GPU the same rule holds for every thread: each one runs an even number of
items, at least two, and the first item of each has the parity that makes
`k * i + c` even, so every thread writes whole bytes. When the range itself
starts on the other parity, its first item runs on the CPU before the rest,
and the rest starts on the parity. A range of odd length ends with a thread
that runs fewer items, and no other thread shares its last byte. A block run
as tiles across several devices has tiles of an even number of items, so the
tiles start on the parity too; CUDA and Vulkan devices do not take tiles of a
block that writes an f4 array, and such a block runs on one of them in one
launch. A block that only reads f4 arrays has no such rule.

A block whose f4 writes cannot be kept apart this way is refused: one that
writes an f4 array at an index computed from data (`a[idx[i]]`), or one
element from every item (`a[0]`), and one that writes at offsets of both
parities (`a[i]` and `b[i + 1]`). A loop `--par-style=auto` would lift stays a
loop instead.

### Tensors

A block may read and write [tensor](/compiler/language/tensors/) elements on
the GPU too. The kernel takes each tensor as its storage's elements, one
buffer for every view of the storage, with the view's offset and strides, and
the run-time checks for tensors that share a storage run first: a block they
send to one thread never reaches a GPU. A block that writes f4 tensor
elements, passes a tensor to a function or reads its shape stays on the CPU
([On a GPU](/compiler/language/tensors/#on-a-gpu) has the details).

## Blocks next to each other run as one

Two blocks with nothing between them run as one block when the second needs only what the first wrote at the same index:

```c
par scale
{
    for (u32 i in 0..n)
        y[i] = x[i] * 2.0 + 1.0;
}
par square :reduce(+ total)
{
    for (u32 i in 0..n)
    {
        z[i] = y[i] * y[i];
        total = total + z[i];
    }
}
```

These two run as one loop, `scale+square`, in which each item computes `y[i]` and then `z[i]`. Each item's `y[i]` is still in a register or in cache when it is read, and the block starts once instead of twice. The answer is the same as running the blocks one after the other. Reductions in either block are kept.

`xcc` decides this when it builds the program, before any device is chosen. Two blocks run as one only when all of these hold:

- Both bodies are one counted loop over the same range, with loop variables of the same type. Each bound is made of numbers and of variables neither body writes.
- They have the same `:goal`, and neither has `:grid`, `:scan`, `:device` or `:constant`.
- Every array one block writes is touched by the other only at index `i`, in both blocks. A read of `y[i - 1]` keeps the blocks apart.
- Two arrays of different names are known to be different memory. Each is a fixed-size array, or a local set once with `new` and never set again in the function. A pointer argument may point anywhere, so a block that writes through one stays apart from a block that touches another array.
- Neither uses the other's reduction variable, and they reduce different variables.
- The bodies call only maths functions (`sqrt`, `sin`, `Math.sqrt`, …) and contain no `return`, `goto` or `break` out of the loop.
- Neither uses `double`. A GPU without `double` (Apple's) could then run neither part, so such a block stays on its own.

The same holds for loops that [`--par-style`](#loops-that-become-blocks---par-style) turns into blocks: adjacent loops are merged first and the merged loop becomes one block, named after all of them (`f.xc:12+f.xc:14`). If the block is later run as a plain loop, it is the merged loop, which computes what the loops did one after the other.

An array used only to pass values from one part of a fused block to the next is not kept at all. If it is a local set once with `new`, the fused block writes and reads it only at index `i`, and nothing else in the function uses it, each item's value stays in a register, so the array is neither read nor written and is never sent to a GPU. `-Wpar-auto` names each array kept this way.

Blocks written in different functions or methods run as one too, once the optimiser inlines the calls that hold them and finds them next to each other. `c = a.mul(2.0).add(b)`, where `mul` and `add` each hold a block, becomes one block, named after both (`vec.xc:9+vec.xc:10`). Values the second block reads from objects made before the first are read ahead of it, and a check before the two compares their addresses with the arrays the first block writes. If they overlap, the two blocks run as written. Blocks written side by side in one function are left to the rules above. `XC_PAR_FUSE_INLINE=0`, set when compiling, keeps blocks from different functions apart and leaves the rest as it is.

More than two blocks in a row can run as one this way. A fused block is measured, placed and reported under its own name (`scale+square`), so nothing `auto` learned about the separate blocks applies to it. `-Wpar-auto` says which blocks ran as one and, for neighbours that stayed apart, why. `-fno-par-fuse` keeps every block separate, for comparison.

## Running on the GPU

**macOS on Apple silicon, and Windows with an NVIDIA GPU. Also Linux, Windows with any GPU, Android, and the browser.** A block that can
run on the GPU does so when that is faster. The compiler gives each block a GPU
version of its loop, and a program needs no extra flags, libraries or SDKs, only
the driver that comes with the GPU:

| Target | GPU interface | Needs |
|---|---|---|
| `arm64` (macOS) | Metal | Apple silicon |
| `win64` | NVIDIA's driver (CUDA), else Vulkan | an NVIDIA GPU, or any GPU with a Vulkan driver |
| `x86_64` (Linux) | Vulkan | a Vulkan driver (`libvulkan.so.1`); a program linked with `-static` stays on the CPU |
| `arm64-linux` (a Raspberry Pi 5) | Vulkan | the V3D driver (Mesa's, installed with Raspberry Pi OS's desktop image) |
| `android` | Vulkan | a device whose Vulkan driver has 64-bit integers |
| `wasm32` | WebGPU | a browser with WebGPU and JavaScript promise integration (JSPI), such as Chrome |

Results are the same as on the CPU: integer reductions match exactly, because
each of the seven operators gives the same integer whatever order its values
are combined in. The GPU combines a block's reductions itself, in
groups of 256 work items (on CUDA and Metal so far), rather than handing every
work item's value back to be combined on the CPU. A floating-point reduction can
therefore differ in its last bits between the CPU and the GPU, as it can between
two numbers of CPU threads; on one device it gives the same result every run. A block that cannot run on the GPU stays on the CPU, as do all blocks
when there is no GPU.

If a Vulkan GPU is lost while the program runs (the driver refuses a
submission or answers `VK_ERROR_DEVICE_LOST`), the program says so once,
naming the GPU, and the block's remaining work and every later block run
without it, on the CPU or the other devices; if that GPU was writing an array
it shares in place (an integrated GPU that imports host memory), the program
stops with a message instead, since what that array holds is unknown.

A block runs on the GPU when it works on arrays (captured locals or globals),
scalars, reductions, and helper functions that take and return plain values.
Anywhere, a block that calls a helper that takes a pointer or an array, or that
uses a global itself, runs on the CPU. What else each GPU can hold:

- On an Apple GPU, which has no 64-bit floating point, a block that uses
  `double` runs on the CPU.
- On an NVIDIA GPU through CUDA, `double` values are fine, but an array of them
  still keeps the block on the CPU.
- Through Vulkan, `double` is used where the GPU has it. A GPU without 64-bit
  integers, such as the Raspberry Pi 5's V3D, runs each block in a 32-bit
  form: a block whose GPU version needs 64-bit integers, or whose range of
  items does not fit in a signed 32-bit number, stays on the CPU, and
  `XC_PAR_REPORT=1` says why. Desktop GPUs have 64-bit integers. 8- and 16-bit values and `bool`s,
  alone or in arrays, are exact on every Vulkan GPU, and they can be reduced
  there and through WebGPU too.
- Through WebGPU, which has only 32-bit numbers, 64-bit integers are worked in
  two halves and 8- and 16-bit values exactly, as through Vulkan; a block that
  uses `double` runs on the CPU. 64-bit integers are divided and
  converted to and from `float` there too, with the CPU's results. A block that needs more arrays, or a larger
  one, than the device can hold runs on the CPU.

An array of structs is a GPU array too: a global one, or a local one the block
captures, and in a C program a global one. Its fields are numbers or `bool`s
of 1, 2, 4 or 8 bytes, and structs of those; the GPU sees the struct as the
CPU lays it out, padding included, and reads and writes each field in place.
A block that uses a field of 8 bytes needs what a value of that type needs on
the GPU: 64-bit integers for an `i64` (so not the Raspberry Pi 5's V3D), and
`double` for a `double`. A block that copies a whole element, or uses a field's address
other than to read or write it, runs on the CPU, as does a block over a heap
array of structs (`new P[n]`). A field narrower than the word the GPU holds
the struct in (a `u8` beside an `i32`, say) is written together with the rest
of its word, so a block that writes one runs on the GPU only when it writes
it at the work item's own element, `a[i]`; otherwise it runs on the CPU and
the compiler says why.

A block that uses only some fields of a captured array of structs can also
run in a sliced form: each field it touches is an array of its own on the
GPU, so only the fields it uses are copied there (one it only writes as well,
since it may write it for some elements alone), and only the fields it writes
come back. A block that reads `x` and `vx` of a 32-byte particle and
writes `x` moves 8 bytes an element up and 4 back, where the plain form moves
32 each way. A block has a sliced form when it uses no element whole, writes
only its own elements, and touches fewer bytes than an element, with at most
eight arrays in all. `-Wpar-fields` lists, for each block, the fields it uses
and what a sliced copy would move.

`auto` times the plain form and the sliced one on the first runs of a block,
each after a run of its own, and keeps the faster; `XC_PAR_SLICE=1` asks for
the sliced form, `0` for the plain one, and `XC_PAR_REPORT` says which ran and
what it moved. A sliced form's copies of an array of 64 KB and more (or a
`simd:` one) are kept from run to run on macOS, Linux and Windows; a smaller
array, and every array on WebGPU, is copied at each run. A kept field is
copied to the GPU again only when the host has changed the array since, and
a field the block writes stays in its copy: on the GPU where arrays stay there
between runs (CUDA, Vulkan), in memory the CPU and GPU share on Apple GPUs.
The host's next access to the array, or a run that uses it whole, puts those
fields back into it first. So runs again with nothing on the host between
them move only what changed, and a chain of blocks that use some fields each
keeps those fields from one block to the next; in a chain a block takes the
form `auto` has already kept for it, and is not timed there. A run split
across devices takes the plain form.

`benchmark/par/fields_run.py` measures the two forms against each other. Over
a million 64-byte particles on an RTX 5070, a block that writes one field from
another takes a fifth of the plain form's time through CUDA (a quarter
through Vulkan) with arrays kept on the GPU, and a thirtieth (an eleventh)
with them copied back after each run; a chain of two such blocks takes under
half through CUDA. A host read of the array after every run levels the two
through CUDA, since each read brings back what the run kept, and the sliced
form still wins through Vulkan, whose copies back are slower. Through Vulkan
a chain whose blocks keep their fields at different bindings moves one back
to the host between them, and loses to the plain form; `auto` keeps the plain
form for a block it has only seen in a chain. On Apple GPUs the plain form shares the CPU's memory and copies
nothing, so the sliced form can only win there by the kernel itself touching
fewer cache lines; `auto` measures, block by block, whether it does.

On Windows and Linux with an NVIDIA GPU, a block can reach it through CUDA or
Vulkan. Both need only NVIDIA's driver; on Linux the program has to be linked
dynamically (the default), since it loads the driver's `libcuda.so.1` and
Vulkan's loader at run time, and a `-static` one runs every block on the CPU.
`auto` tries CUDA first: where CUDA runs a block it is used, and Vulkan is
measured only for a block CUDA cannot run (see [Which device](#which-device)).
`XC_PAR_GPU=vulkan` or `XC_PAR_GPU=cuda` in the environment picks one
interface where both work, and `XC_PAR=gpu` uses CUDA unless
`XC_PAR_GPU=vulkan` is set. Where a machine has more than one Vulkan GPU,
a discrete one is chosen first; `XC_PAR_VULKAN_DEVICE=<n>` picks the n-th
instead, counting from 0 in the driver's order.

On the web the loader runs the GPU's work while the program waits for it, so a
page needs nothing but the usual `<script src="prog.js">`; `XC_PAR` and the
other settings below come from `globalThis.xccEnv`, an object of strings the
page sets before the script.

When you compile for a target with a GPU, the compiler warns at each block that
cannot run there and says why, for example:

```
blur.xc:12:5: warning: this 'par' block runs on the CPU only, because it uses
double, which Apple GPUs do not have
```

`-Wno-par-gpu` turns the warning off, for a program that keeps some blocks on
the CPU on purpose.

### Read-only data the GPU broadcasts: `:constant`

 A block's header may name captured arrays the body only reads
as constant data:

```c
u32 table[256];
par lookup :constant(table)
{
    for (u32 i in 0..n)
        ys[i] = table[xs[i] & (u32)255];
}
```

A `:constant` array is bound in Metal's constant address space, which is
read-only, cached and broadcast to every thread, the right home for a small
table every item reads; the other GPU forms and the CPU path take it as any
other read-only array. It is a hint, never a change of meaning: the result is
the same with or without it. Each name must be a captured array, or a pointer
to numbers, that the body indexes and never writes; anything else is refused
at the `par`. Keep it small, a few kilobytes to a few tens: a constant buffer
is cached, not streamed.

### Arrays the GPU shares: `simd:` pointers

 A block's arrays are copied to the GPU before a run and back
after it. On a discrete card that is the bus, and unavoidable; on a
unified-memory GPU — Apple silicon, or an integrated GPU on Linux — it is a
copy the hardware never needed. A heap array can be declared so that such a
GPU uses it where it lies:

```c
simd: u32* xs = new u32[N];
simd: u32* ys = new u32[N];
par saxpy
{
    for (u32 i in 0..N)
        ys[i] = (u32)3 * xs[i] + ys[i];
}
```

`simd:` is a pointer qualifier, written where `weak:` is. A `new T[N]` into a
`simd:` pointer allocates the array page-aligned, on whole 16 KB pages, so a
GPU can map it; `.length`, `delete` and reference counting work as for any
heap array. A block that indexes a `simd:` pointer takes it as a GPU array,
sized from the block the pointer points into, and on Apple silicon Metal binds
the pages in place, with no copy either way; so does a Linux integrated GPU
whose Vulkan driver imports host memory (`VK_EXT_external_memory_host`, which
Mesa's drivers have). A discrete card copies a `simd:` array as it copies any
other; a CUDA card pins a page-aligned block of a megabyte or more
where it lies for as long as the block exists, so every copy is a transfer
straight from the program's memory rather than a copy into the driver's own
buffer first.

**Resident data.** A CUDA card also keeps what it was sent: a
block's array that the program has not written since its last upload is not
sent again, so a block run over the same arrays again uploads nothing, and
`XC_PAR_REPORT=1` says "already on the GPU". The runtime sees a write by
making the array's pages read-only after an upload and absorbing the first
write's page fault, whoever writes (a library, a `memcpy`), so there is nothing
to declare. One fault per array per upload is the cost. Under a debugger that
fault is reported as an access violation, or as SIGBUS on macOS and SIGSEGV on
Linux, before the runtime handles it: tell lldb `process handle SIGBUS SIGSEGV
-s false -n false`, gdb `handle SIGSEGV nostop noprint`, and in Visual Studio
continue past the first-chance exception.

**Most arrays need no qualifier.** The runtime keeps a registry of
its page-aligned blocks, and allocates every numeric array of 64 KB or more
(`new u32[N]`, no qualifier) page-aligned and registered as well, at a cost of
at most two pages per array. A block that indexes any pointer to numbers asks
the registry for the block it points into, so a plain `new u32[1 << 20]` is a
GPU array like a `simd:` one, and a pointer offset into either (`xs + 4096`)
is sized from where it points to the block's end; Metal binds the block at
that offset when the offset is a multiple of 256 bytes, and copies otherwise.
A pointer into no registered block — a small array or a stack array — keeps
the block on the CPU, as a plain pointer always did. `simd:` is for arrays
under 64 KB that a GPU should still share, and for the contract below.

**Global arrays.** A global array of a numeric type, 64 KB or more
(`float xs[1 << 22];`), is laid out the same way: on a page of its own and
padded to whole 16 KB pages, and registered with the same registry the first
time a block runs. A block that uses it shares it as it shares a heap array:
Metal and an integrated Vulkan device use it in place, and a CUDA card keeps
an unwritten copy on the card between runs. A C program's global arrays (see
[C programs](/compiler/usage/c-programs/)) are laid out so too, in the half
clang compiles. On the 64-bit targets; a program with no par block keeps its
layout.

Because the promise rides on the type, a `simd:` pointer may hold only what
`new[]` returned or what another `simd:` pointer holds, and arithmetic on one
keeps the qualifier. A plain pointer stored into one — passed where a function
declares a `simd:` parameter, or as an initialiser, an assignment or a return
value — is an error, since the holder may hand it to a GPU with no copy, and a
cast says that is meant; `nil` is fine. The 8-,
16- and 32-bit targets accept `simd:` and allocate as plain `new` does.

### Matrix products on the GPU

A block that computes one element of a matrix product per work item runs on
the GPU as tiles:

```
par gemm :grid(n, m)
    {
    float s = 0.0;
    for (u32 k = 0; k < kk; k++)
        s = s + a[par.y * kk + k] * b[k * n + par.x];
    c[par.y * n + par.x] = s;
    }
```

The GPU's own version of such a block reads A and B from memory for every
multiply-add. The runtime runs its own kernel instead: each group of 256 GPU
threads computes a square tile of C, 64 x 64 on Apple GPUs and 128 x 128 on
NVIDIA's, with each thread holding a block of C in registers and the group
sharing slices of A and B through workgroup memory. It does so through Metal,
CUDA, Vulkan and WebGPU, for `float` and, through CUDA and Vulkan, `double`.

The block qualifies when its body is that loop and that store and nothing
else: the sum starts at `0.0`, `k` counts from 0 to a captured integer or a
constant, and each index is an offset plus `par.x`, `par.y` and `k`, each
times a captured integer or a constant. So a view into a larger matrix, a row
stride wider than the matrix and a transposed operand qualify too. A run whose
indices would pass an array's end or 2^31 runs the block's own kernel, as
does every block when `XC_PAR_MATMUL=0` is set. `XC_PAR_REPORT=1` says when a
block ran as tiles.

The result is the CPU's, bit for bit. Each element is the same sum in the same
order of `k`, from `+0.0`: under `:goal(accuracy)` each multiply and add is
rounded on its own; under `:goal(speed)` each step is one fused multiply-add,
which is what an arm64 build of the loop computes. Through WebGPU, which
builds kernels with fast maths on Apple GPUs, subnormal values may be flushed
to zero.

### Speed or accuracy

A block's goal says whether the compiler may trade exactness for speed in it:
`:goal(speed)`, the default for a block written in the source, or
`:goal(accuracy)`.

```c
par waves :reduce(+ high)                       // the goal is speed
    { … }
par measure :reduce(+ total) :goal(accuracy)    // precise maths
    { … }
```

Under speed:

- A multiply whose product is added straight away (`s + a * b`, `a * b - c`)
  may become one fused multiply-add, rounding once instead of twice. The CPU
  code does this on arm64, and on x86-64 wherever the processor has FMA (the
  compiler's AVX2 and AVX-512 code); a GPU's driver may do it too.
- The GPU uses its fast maths. On a Mac that is Metal's fast mode,
  which also lets the GPU reorder float arithmetic and assume there are no NaNs
  or infinities. On an NVIDIA GPU, and through Vulkan and WebGPU, `sin`, `cos`,
  `exp`, `ln` and `pow` of `float` values use the hardware's approximations. Float results can then differ from
  the CPU's in the last few bits; integer results are the same either way.
- A loop that `--par-style` makes a block of may add up `float` and `double`
  values in any order, but only when speed is asked for: by the loop's own
  `:goal(speed)`, the loop or block around it, a `#goal speed` line or
  `-fgoal=speed`, the only one a C program has. Without one, a float sum
  stays a serial loop (see [Loops that become blocks](#loops-that-become-blocks---par-style)).
- The SME kernel that stands in for a matrix multiply leaves out its NaN check
  ([`:goal` on a loop](/compiler/language/statements/#speed-or-accuracy-goal)
  explains).

Under accuracy, every `float` and `double` `+`, `-` and `*` is rounded on its
own, on the CPU and on the GPU, so those give the same bits whichever device
runs the block. `Math.exp`, `Math.ln`, `Math.pow` (including its
integer-exponent overloads) and `Math.tanh` are deterministic: they give the
CPU's bits on every CPU and, for `float`, on every GPU that runs the block.
Metal, CUDA, Vulkan and WebGPU print the routines as helpers in the GPU's own
language; for `double` they are deterministic on CUDA too, and a block that
calls them on `double` on Metal, WebGPU or a Vulkan device without `double`
runs on the CPU. Their bounds are on the [Math
page](/compiler/api/math/#where-the-results-come-from). Under the default
goal, speed, the GPU keeps its fast approximations. Other maths functions are
precise on Metal and within about one ULP of the CPU's where they run: NVIDIA
GPUs, Vulkan and WebGPU have no precise `sin` or `cos`, so a block whose goal
is accuracy and that calls them runs on the CPU. Vulkan and WebGPU
round `+`, `-` and `*` exactly, and through Vulkan a block whose goal is
accuracy forbids the driver to fuse a multiply into the add after it, but not
division or square roots; a
block whose goal is accuracy divides and takes square roots of `float`s there
in integer arithmetic, correctly rounded, so its results are the CPU's.

Some GPUs flush subnormal `float`s (non-zero values below about 1.2e-38) to
zero, as values they read, make and pass on. Apple GPUs always do, whatever
the maths mode, so a block whose goal is accuracy and that computes in
`float` does not run on Metal: it runs on the CPU (with `XC_PAR_REPORT=1`
the report says why). Through Vulkan, such a block asks the device to keep
subnormals (`DenormPreserve`), which the NVIDIA driver does although it
reports otherwise; NVIDIA's CUDA keeps them. The four deterministic
routines handle subnormals as bit patterns on every GPU. A block that only
copies `float`s, or converts integers to them, is not affected, and neither
is one whose goal is speed, which accepts the GPU's own float arithmetic.

Choose accuracy for a block that depends on NaN or infinity, or on exact
float results.

#### The order a reduction adds in, under accuracy

Under `:goal(accuracy)` a `float` or `double` `:reduce(+ …)` or
`:reduce(* …)` combines its values in one fixed order, which depends on the
number of items alone:

1. Each item's own updates, in the order the body makes them, starting from
   the operation's identity (`-0.0` for `+`, which leaves every value as it
   is; `1.0` for `*`).
2. Items `0` to `255` of the range, `256` to `511`, and so on, each group
   combined by a fixed tree: for `s` = 128, 64, … 1, element `i` becomes
   element `i` op element `i + s`. A group cut short by the end of the range
   is filled out with the identity.
3. The groups' values combined by the same tree, 256 at a time, level after
   level, until one is left.
4. The variable's starting value, op that one.

The CPU's threads use this order whatever their number (`XC_PAR_THREADS`)
and however the range is split among them, so a block gives the same bits
on 1 thread or 16. A GPU uses it too, with Metal, Vulkan, CUDA and WebGPU
alike: each workgroup of 256 is one group of items (a GPU thread takes one
item), and the groups' values are combined by the same tree, level by
level, so a block gives the CPU's bits on a GPU as well. (A GPU that
flushes float subnormals to zero, an Apple GPU among them, does not run
such a block; see above.) A run split across
devices as tiles keeps it too: each tile is whole groups of 256 from the
range's start, and the groups' values are combined as one run's would be,
on the CPU, Metal, Vulkan and CUDA, and on another machine's GPU: its
daemon sends back each group's value, and the program combines them. Under
`:goal(speed)` the order is not fixed.

Even under accuracy, a NaN's payload bits are not kept from one device to
another. A NaN stays a NaN and every other value is exact, but an operation
on a NaN returns the device's own NaN (a GPU's is not the CPU's). Code that
looks at a NaN's bits, rather than asking whether a value is NaN, should mark
its loops `: serial`, so they are never made blocks and stay on the CPU.

A block's `:reduce` over `float` or `double` values combines partial results,
whatever the goal (see [Reductions](#reductions)).

#### Which goal applies

The goal of a block or a loop is the first of these that gives one:

1. Its own `:goal(speed)` or `:goal(accuracy)`.
2. The goal of the block or loop it sits in: a block's goal holds for the
   loops in its body, and a loop's for the loops inside it, down to one that
   sets its own.
3. The file's `#goal speed` or `#goal accuracy` line.
4. The build's `-fgoal=speed` or `-fgoal=accuracy`.
5. The built-in default: speed for a `par` block written in the source and for
   a loop `--par-style` makes a block of, and accuracy for a plain loop.

So without any setting a plain loop that stays a loop gives the answer its C
reading gives, and a block, written or made from a loop, favours speed.
`-fgoal=accuracy` gives the C reading's answer everywhere.

```c
#goal accuracy                                  // this file's default
par waves { … }                                 // accuracy, from the file
par fast :goal(speed)                           // speed, its own
    {
    for (u32 k in 0..K) { … }                   // speed, from the block
    for (u32 k in 0..K) :goal(accuracy) { … }   // accuracy, its own
    }
```

### Which device

By default each block's device is chosen automatically, by measuring it. A block
without a GPU version runs on the CPU. Otherwise the block's first runs are
measured on each candidate in turn: the GPU first, while the card is still at
speed, then the CPU's threads, then one CPU thread, and, where the machine has
them, the GPUs together and every device together. A block that does little
work per item, where copying its arrays to a GPU across a bus costs more than
the work, is known from its cost figures and settles on the CPU without being
timed on that GPU; a heavy one settles on the GPU, however few items it has.
Each device's first run of a block is a warm-up and is not counted: it pays
one-off costs, such as building the GPU version and starting threads, that
later runs do not. Every one of these runs is a real run of the program's
block.

Blocks that run one after another with nothing between them that touches their
arrays (a time-step loop whose body is two blocks, say) run as a chain: on a
GPU, their arrays stay on the device from one block to the next. `auto` places
a chain as one unit, by its first block. That block's runs are timed together
with the runs of the blocks after it, up to its next run or the end of the
chain, on each candidate, and the blocks after it run wherever it runs without
being measured on their own. A chain that loses as a whole runs on the CPU,
even if one of its blocks alone would win on the GPU. A chain's first block is
timed on a GPU across a bus even when it does little work per item, since the
chain's arrays do not cross the bus between its blocks. `-fno-par-chain`
builds the program without chains, for comparison.

Opening the GPU itself costs the most: about half a second for a CUDA card, a
few tens of milliseconds for Metal or Vulkan. When a run will use a GPU,
because `XC_PAR` asks for one or because `auto` has learned that a block runs
faster there, the program opens it on a thread of its own from the start of
`main`. The work the program does before its first block hides the wait. A
block that comes before the GPU is open waits for it, so it runs on the same
device, with the same results, as in any other run. `XC_PAR_WARMUP=0` turns
this off (see [Environment variables](/compiler/usage/environment/)).

What `auto` measures is kept, so a program measures once on a machine
rather than on every run. It is kept in the program's own settings store (see
[Settings](/compiler/api/settings/): the system's store on macOS, Windows and
the web, else `~/.config/<program>.conf`), under `par.learned.…` keys, as size
thresholds for each block: the largest number of items the CPU won at, and the
smallest each other arrangement won from. A run whose size falls outside those is decided
without measuring; one between them is measured once and narrows them. The keys
include a hash of the machine's GPU and CPU, so a new GPU is measured afresh
(and the old one's values wait for it to come back), and a hash of the block's
GPU version, so a block that changes is measured afresh too. Where
both CUDA and Vulkan work, the value also names the interface `auto`
chose (`…,cuda` or `…,vulkan`).

#### How `auto` learns across runs of different sizes

For each block, `auto` keeps the largest number of items the CPU has won at,
and the smallest number each other arrangement (the GPU, the GPUs together,
every device, remote GPUs) has won from. Any of them may be unknown. Each time
the block starts, its number of items (`n`) is compared with them:

| `n` is… | the block runs on | and `auto`… |
|---|---|---|
| at least an arrangement's smallest win | that arrangement | measures nothing (the GPU alone is checked now and then, below) |
| at most the CPU's largest win | the CPU | measures nothing |
| between them, or they are unknown | each candidate in turn, GPUs first | measures this size and learns from it |

Measuring a size takes several runs of the block in one run of the program,
because each device's first run is a warm-up: each candidate runs twice and
its second run is timed. If the CPU finishes in under a millisecond before any
GPU has been timed, the CPU wins at `n`. The GPU wins only when its time is
under nine tenths of the CPU's: one timed run does not show costs that come
back only now and then, and a near tie gains nothing on the GPU. A size the block meets once and never
again is not measured to the end in one run, unless the program runs with
`XC_PAR_PROBE=1`, which measures each block to the end on its first run (see
below); one it meets repeatedly is, and partial measurements carry over to the
program's next run.

The win moves the matching number: a CPU win at `n` raises the CPU's largest
win to `n`, another arrangement's win lowers its smallest win to `n`. A win that contradicts the other number (the GPU
winning at a size the CPU had won at, say) drops that number, so the newer
measurement is the one kept. Both numbers are saved straight away.

While a size is being measured, a run more than twice as large, or less than
half as large, starts the measurement again at the new size. The devices stay
warm, so no second warm-up is needed. Without this rule, a block whose size
never repeats would never finish measuring.

An example, for one block whose GPU version is worth it on large inputs:

| program run | sizes it calls the block with | what `auto` does | kept afterwards (CPU up to, GPU from) |
|---|---|---|---|
| 1st | 1,000, several times | the CPU takes 0.2 ms: a CPU win | 1,000, unknown |
| 1st, later | 1,000,000, several times | above the CPU's win, so measured: CPU 40 ms, GPU 8 ms | 1,000, 1,000,000 |
| 2nd | 1,000 and 1,000,000 | both decided at once, nothing measured | 1,000, 1,000,000 |
| 2nd, later | 300,000, several times | between the two, so measured: CPU 12 ms, GPU 4 ms | 1,000, 300,000 |
| 3rd | 2,000,000 | above the GPU's win: the GPU, nothing measured | 1,000, 300,000 |

So the gap between the two numbers narrows only at sizes the program really
uses, and a size outside it is never measured again. The numbers belong to one
machine and one version of the block. A new GPU, or a change to the block,
starts from nothing; the old values stay in the store for when the old GPU or
block comes back.

To start again, delete the block's `par.learned.…` keys from the settings store,
or set the block's own setting (below), which `auto` never overrides.
`XC_PAR_REPORT=1` prints each decision, each measurement and each change to
the two numbers as it happens.

#### Checking a GPU choice

A GPU win rests on one timed run of each device, which a busy machine or a
cost that comes only now and then can mislead. So when the learned numbers
send a run to the GPU, `auto` adds up the whole time of each such run (its
arrays shared or copied, the launch, the wait and the results back), for
sizes within a factor of four of each other, and every so often runs the
block on the CPU instead to compare. It does so after at least eight GPU runs
at those sizes, when:

- the GPU's time a run has come within a tenth of the CPU's, or above it;
- the GPU's time a run is twice what was measured, and the GPU time spent
  is four times the CPU's time;
- the CPU's time is not known; or
- the GPU time spent since the last check is 32 times the CPU's time, so the
  checks cost about 3% at most. Each check the GPU wins doubles this, up to
  4096 times.

The CPU runs the block on all its threads, and then once more on one thread
when the threads took under a millisecond, beat the GPU, or took so little
that one thread, even that many times slower, costs no more than twice the
GPU time spent since the last check. The faster counts. When the CPU's
time is under nine tenths of the GPU's time a run at that size, the CPU wins
at that size (on one thread, if that was faster) and the numbers change as
for a measured win.
The learned value also keeps each device's last time and the size it was
taken at (`…,cpu=<µs>:<items>,gpu=<µs>:<items>`), and a check updates both.

#### Small runs

A run of few items is over before the CPU's other threads or a GPU could
start on it: waking the threads and waiting for them costs tens of
microseconds, and a GPU dispatch costs more. After a block's first run, a run
that is small enough runs on the calling thread, as one run over its range,
without a device being chosen. Its items and reductions are those of a run on
one CPU thread, the run-time checks of
[Independent work items](#independent-work-items) still apply, and `auto`
neither measures it nor learns from it.

Each block has its own bound. The compiler counts the operations in one item,
and a run of at most 20,000 operations, taken as a nanosecond each, is small:
5,000 items of a body of four operations. Above that, a run of up to eight
times as many items is tried on the calling thread, timed, once for each
doubling of the size. A block whose items run loops of their own has no such
count. For any block, a run that takes under 20 µs, tried or on one CPU
thread, raises the bound to its number of items. One small run in 64 is
timed, and two timed runs in a row that take 20 µs or more halve the bound.

A run takes the usual path when `XC_PAR` is `gpu`, `gpus` or `all`; when a
setting, `Par.device` or the block's `:device` names a device other than the
CPU; when `auto` has learned that another arrangement wins at its size; and
under `XC_PAR_WORKERS`, `XC_PAR_PROBE` or `XC_PAR_REPORT` (so the report
still names every run's device). On an M4 Max, a block of 64 items called
repeatedly costs about 50 ns a call this way, and 1.5 µs through the usual
path.

#### Several devices at once

A block can run on every device the machine has at once: each GPU
(an NVIDIA card through CUDA, another vendor's through Vulkan, Apple's through
Metal) and the CPU's cores together. The range is cut into tiles of a few
megabytes each way, and each tile goes to the device that would finish it
soonest, from the rate it has shown so far — three in flight on a local GPU, so
a tile's copies overlap another's kernel, the daemon's depth on a remote one,
and one at a time on the CPU's cores — until the range is done; a faster
device does more of the work. The tiles'
reductions fold in tile order whichever device ran them, so the answer does
not depend on which device took what. Two cards split a memory-bound block
as the sum of their links (on a machine with an RTX 5080 and an RTX 3090,
`saxpy` over 16 million floats: 16 ms on one card, 10 ms on both); a block
with compute to hide gains more.

The scheduler works from two things it measures for each device: the time to
move a tile's data to and from it, and the time to compute the tile. By default
a tile moves up to 8 MB each way. Run once with `XC_PAR_PROBE=1` (see
[Across machines](#across-machines-xcd)) and each device is timed at tile sizes
doubling from its smallest (×2, ×4, ×8, …); from then on the program starts
from the smallest tile that reaches nine tenths of that device's best rate, so
the copies do not drown the work. A device across the network gets a smallest
tile sized from its link's round trip and bandwidth, so the latency stays under
a twentieth of a tile's time. Whether to use a device at all is not worked out
from these numbers: `auto` times the devices alone and together and keeps the
fastest arrangement, and in a shared run each tile goes to the device that
would finish it soonest, so a faster one simply does more of the work.

`auto` treats the sets as more candidates beside the one GPU, the CPU's
threads and one CPU thread: the GPUs together, the GPUs with the CPU, and
remote GPUs where a daemon serves them. Each is measured twice (the first run
a warm-up, as above), and the fastest wins at that size. A set that splits the
block between the GPUs, or between them and the CPU, wins only when it takes
under nine tenths of the best single device's time, counting a second timed
run of that device made before the choice. It is checked again in each later
run of the program: if the best of its first three timed runs is no faster
than that device's time, that device is learned in its place.
The learned record
keeps the CPU's largest win and the smallest size each other arrangement won
from, and the hardware key
takes in every device, so a machine that gains a card is measured afresh. A
block that would make a single tile, or that no second device can hold, is
not tried on a set. Neither is the CPU with a GPU that shares its
memory (Apple silicon, an integrated GPU) when the block is bandwidth-bound:
the two draw on one memory bus, so together they move no more bytes a second
than the faster of them alone, and `XC_PAR_REPORT=1` says so. What is
measured so far is saved as it lands, under
`par.measuring.…`, so a program that runs a block only a few times per run
still finishes measuring over several runs.

A device slower than the others on a block is not a free gain: it takes its
share of the tiles, and the CPU's cores compete with the cards' copies for
the same memory. That is why the sets are measured rather than assumed, and
why on an Apple-silicon Mac or a machine with an integrated GPU `auto`
usually keeps a memory-bound block on the CPU.

To choose instead, in order of precedence (every variable and settings key is
listed in [Environment & settings](/compiler/usage/environment/)):

- `XC_PAR=cpu`, `XC_PAR=gpu`, `XC_PAR=gpus` (every GPU, tiled),
  `XC_PAR=all` (every GPU and the CPU) or `XC_PAR=auto` in the
  environment, for every block in one run. `XC_PAR_WORKERS=cuda,
  vulkan,metal,remote,cpu` names the devices of the set itself, and then
  every block runs on that set: `remote` is the daemons `XC_PAR_REMOTE`
  names (see [Across machines](#across-machines-xcd)), and
  `XC_PAR_CUDA_DEVICES=0,1` picks CUDA cards by ordinal;
  `XC_PAR_TILE_MB=<n>` sets the tile size (8 MB each way by default) and
  `XC_PAR_TILES=0` turns tiling off;
- the user's own settings, in the program's settings store: `par.<name> = cpu`,
  `gpu`, `auto`, or a number of items from which the block runs on the GPU
  (`par.heavy = 200000`), and `par = …` for every block without its own;
  `gpus` and `all` as well. The program never writes these, and a user's
  `auto` outranks both of the program's choices below;
- `Par.device("name", "gpu")` in the program, for one block by its name (`par
  name { … }`, or `file:line` for an unnamed block), or `Par.device("par", …)`
  for every block without its own choice; `"gpus"`, `"all"` and `"auto"` too;
- the block's own default, written on it: `par frame :device(gpu) { … }`
  (`cpu`, `gpu`, `gpus`, `all` or `auto`). It is where a block should run
  unless someone says otherwise: a block meant for the GPU so that the CPU's
  threads stay free for other work, say, even where the CPU would measure
  faster. `auto` does not measure a block that has one.

`XC_PAR_REPORT=1` prints where each block ran, what it took, why a block stayed
on the CPU, what `auto` decided and learned, the hardware key, and
the tiles and the devices a run on a set used.

#### Which hardware ran a block

Different hardware can give different float results from the same block: a GPU
and a CPU, two GPUs from different vendors, a GPU with and without its fast
maths, round and approximate differently in the last bits. xc does not promise
that a `float` or `double` result is the same on every device; integer results
always are. What it does promise is that you can tell which device made a
result. `Par.ranOn` names the hardware a block's last run used, as the runtimes
name it: `cpu`, then `metal:`, `cuda:`, `vulkan:` or `remote:` and the device.
It is a list, because a run can be split across devices, the GPU and the CPU's
lanes together or several GPUs; it is empty until the block has run. It is
`serial` when the runtime ran it item after item on the calling thread because
running it on the threads could change its answer: two of the block's arrays
overlap and one is written, or `--par-style=auto` could not prove its loop
independent. A CPU run on one thread, whatever the reason, is `cpu`, so a
program prints the same at every thread count.

```c
par frame { … }
Array* on = Par.ranOn("frame");      // ["cuda:NVIDIA GeForce RTX 5080"], say
```

A block is named as for `Par.device`: by its name, or `file:line` for an
unnamed block or a loop `--par-style=auto` made a block of. `XC_PAR_REPORT=1` logs
every run under the same names. A C program built with `--par-style=auto` asks with
`xc_par_ran_on("file.c:line")`, which returns the list as one string
(`"cuda:…, cpu"`, or `""` before the block has run); declare it as
`const char *xc_par_ran_on(const char *block);`.

#### GPU runs the host doesn't wait for

On Apple silicon, a block that runs on the GPU and shares every array it uses
with the program in place returns as soon as its work is handed to the GPU,
without waiting for it to finish. With CUDA on Linux (NVIDIA cards), a
block that reduces nothing into a value does the same: the arrays
it writes come back from the card on their own once it is done, or stay on the
card until they are wanted. A chain of such blocks (each reading what
the one before wrote) then runs back to back on the GPU, with no pause between
them for the program to wake and hand over the next. The program waits only
when it comes back to one of those arrays: the first read or write of one,
`Par.sync` on it, a block that runs on the CPU or reduces into a value, or the
program's end. Until then the arrays can't be touched, and the first touch
waits for the GPU. Nothing in the program's code changes, and its results are
the same.

With Vulkan, on Linux (any GPU: discrete, integrated, or the Pi 5's), on
Android and on Windows, `XC_PAR_DEFER=1` makes a block that reduces nothing into a value
return once it is submitted, too. It is off by default because it was slower
than waiting on every Vulkan device measured: its arrays go to buffers of the
GPU's own and come back from them, copies that a run that waits does not make.
The ones it writes come back when the program next waits. Blocks that do not depend on
one another run back to back; a block that reads what a pending block wrote
waits for that block first.

Whether returning early pays depends on the block: it gains only when the
program has something to do before it next waits, such as another block to
hand over or work of its own, and a block whose result is read straight away
is slower for it. So each block that runs on the GPU again and again learns
which is faster for it on that GPU, at each size (in bands of four times the
items), on every back end. Once it has run a few times, the other way is tried
for a few runs. The way after which the program comes back to the block sooner
on average is kept, with a deferred way timed over enough runs to include the
waits it puts off. A way other than the back end's default is kept only when
it is clearly faster. One block is tried at a time, with the others as they
are, and a way that is much slower is given up after two runs. A run of the
program tries one block, and another only after a few hundred more GPU runs.
A trial is finished within one run of the program or not kept, so a run too
short to finish one keeps the default. What a block learned
is kept in the program's settings store, under `par.defer.…` keys for that GPU
(see [Environment variables](/compiler/usage/environment/)), however the block
came to the GPU (`auto`, a setting or `XC_PAR=gpu`), so later runs of the
program start with it. After a thousand runs at one size, the block tries the
other way again, so a choice made while the machine was busy does not stand
for good. `XC_PAR_DEFER=1` or `0` decides for every block
instead, and nothing is tried.

A run-time error in a GPU block (an integer divided by zero) is reported when
the program next waits for the GPU, which may be after some of the program's
own output has been printed. If the program stops on an error of its own first,
the pending blocks are finished before it is reported, and a block's earlier
error is reported instead. Either way the program reports one error, the first
in program order, naming its line, and ends with status 70. `XC_PAR_DEFER=0`
makes every GPU run wait for its own end, as on other GPUs.

#### Arrays kept on the GPU between runs

On a discrete GPU, through CUDA or Vulkan, a block's output can stay on the card after a run
instead of being copied back, and go back into the next run without being
sent again. For a block run many times over arrays the host doesn't look at
in between (accumulators updated frame after frame, a simulation's state), it
saves a copy of every output after every run. `XC_PAR_RESIDENT` decides:

- `XC_PAR_RESIDENT=1` keeps every output that can be kept: a page-aligned
  array of its own of 1 MB or more, written by a run on one device;
- `XC_PAR_RESIDENT=auto` learns it per block: a block's outputs stay on the
  card until the host touches one between runs, and from then on that block
  copies back after every run, in this run of the program and the next (the
  choice is kept with what `auto` learns, and `XC_PAR_FORGET=1` clears it);
- `XC_PAR_RESIDENT=0`, nothing is kept;
- unset, a program built and linked by xcc from xc alone learns per block, as
  with `auto`. Importing an xc library that was itself built from xc alone
  keeps a program that way. A program with C or C++ in it, an object, archive
  or library named for the link (`-l`, `-Wl`, `-Xlinker`, a framework), or a C
  library it imports (or an xc library holding C), keeps nothing unless the
  variable says otherwise, because its C code may hand an array to a system
  call.

When the card runs short of memory for a run, the arrays kept there longest
ago go back to the host first, as if the program had read them, and the run
goes ahead. An array the run uses is never given back to make room for it.
`XC_PAR_REPORT=1` says what was copied back.

The host can't tell an array that is on the card from one that isn't: the
first time the program's code reads or writes it, the array is copied back
and the access goes ahead. A system call given the array is the exception.
`write()` or `send()` handed an array that is still on the card fails (with
`EFAULT`) instead of bringing it back, and so does a C function that passes it
to one. The standard library's writers (`Files`, `Socket`, `Http`) bring a
buffer back before the call themselves. A program that hands an array straight
to a C function calls `Par.sync(array)` first:

```c
par accumulate { … }          // the sums stay on the GPU
Par.sync(sums);               // back on the host now
write_c_report(sums, n);      // a C function that calls write()
```

`Par.sync` does nothing for an array that isn't on a device. Vulkan cards don't
keep outputs yet; they keep inputs that haven't changed since the last run, as
CUDA cards do, and integrated GPUs and Apple silicon share the program's
memory, so nothing is copied there at all.

### Loops that become blocks: `--par-style`

By default a `for (T i in a..b) { … }`
loop in plain code — or `a...b`, or the C-style `for (T i = a; i < b; i++)`
with `<=`, `++i`, `i += 1` or `i = i + 1` — becomes a `par` block when its
iterations are independent, so an existing program takes the GPU and every
core without being rewritten. The program need not import `Par.xc`: when a
loop becomes a block, the compiler imports the runtime itself, and a program
with nothing to wrap is built without it.

`--par-style` says how plain loops run:

| `--par-style=` | Plain loops | `par` blocks |
|---|---|---|
| `auto` (the default) | become `par` blocks where they can | each picks CPU threads, the GPU or both as it runs |
| `threads` | become `par` blocks where they can | on the CPU's threads |
| `gpu` | become `par` blocks where they can | on the GPU first |
| `cpu` | stay as written, on one thread (still vectorised) | as written |

A loop that stays a loop is still vectorised on its thread. A loop around a
counted or escape-time inner loop, such as `for (i) { ax = 0; for (j) { ax += …; }
fx[i] = ax; }`, runs its items as SIMD lanes, 4 to 16 at a time, when its values
are 32-bit and the compiler can tell its arrays apart: a loop that stores to an
array must read and write only global arrays, and must not read the one it writes.
Each lane keeps its own accumulators and works through the inner loop in source
order, so under the accuracy goal, a plain loop's default, the results are the
serial loop's bit for bit. The items left over at
the end run one at a time. This holds under `cpu` and for every loop `auto`
leaves as written. With `-Wpar-auto` the compiler names the function of each
loop it runs this way.

A block's own `:device(…)` and `XC_PAR` at run time still decide over the
style. A loop becomes a block only when the compiler can prove that no two
iterations write the same element and none reads what another writes. The block
takes the loop's goal, and without one it favours speed, as a written block does:
it may fuse a multiply into the add after it, and its GPU version uses the GPU's
fast maths. A sum of floating-point values still stays serial unless speed is
asked for explicitly (see **The goal** below). A `:goal(accuracy)` on the loop,
a `#goal accuracy` line or `-fgoal=accuracy` makes every float operation round
as the serial loop's does, so the answer is the one the serial loop gives.

In a checked build (`-fbounds-check` or `-fbounds-check=light`), a loop that
checks its subscripts stays a loop. A failed check stops the loop on its own
iteration, after every iteration before it, which a block's threads cannot
promise. A `par` block written in the source still runs as written, on the
CPU's threads, since its GPU version has no checks.

```c
for (u32 i in 0..N)
    a[i] = (u32)3 * x[i] + y[i];            // becomes par prog.xc:1 { … }
u32 total = (u32)0;
for (u32 i in 0..N)
    total = total + a[i];                   // becomes par prog.xc:4 :reduce(+ total) { … }
```

A loop that does not qualify stays a loop, and the loops inside it are then
judged on their own, so the work inside a timing or retry loop is still found:

```c
for (u32 rep in 0..8) {                      // writes `first`: stays a loop
    total = (u32)0;
    for (u32 i in 0..N)
        total = total + a[i];                // becomes a block, once a repetition
    if (rep == (u32)0) first = total;
}
```

A nest whose items each write a row of their own becomes a block too: item `i`
writes `a[K * i + j]`, `K` a constant and `j` an inner counter from 0 below `i`
(a triangle) or below a constant no greater than `K`. A triangle's rows stay
apart only while a run ends by item `K + 1`; a longer run takes its items in
order, as the loop is written. When an item is the inner loop alone and its
iterations share nothing but `j`, the block's GPU version runs one GPU thread
per element over the rows' bounding box, the elements outside the triangle
skipped, while its CPU version keeps a thread's rows together, which is faster
there:

```c
for (u32 i in 0..N)
    for (u32 j in 0..i)
        m[i * N + j] = f(i, j);              // a block; on a GPU, a thread per element
```

A loop qualifies when its body writes only its own locals, array elements,
and integer reductions — `acc = acc + e` or `acc += e` with `+`, `*`, `&`,
`|` or `^`, a count `acc++;`, or the smallest or largest value seen,
`if (e < acc) acc = e;` (any of `<`, `>`, `<=`, `>=`, `acc` on either side,
the same `e` twice and no `else`), `acc` an integer local used nowhere else
in the body — and is in the program's own files: loops in the standard library
are never wrapped. It must also have no `break` of its own, `return`, `goto` or label, no outer name
incremented or written through a member, and take no address of an outer
variable or of an element or member of one (`&c`, `&c[k]`, `&s.f`), nor pass
an outer array or pointer to a call (`f(c)`, `f(p + k)`, `f(rows[i])`): a call
may write through it. A member (`f(s.p)`, even `f(s.n)`), a call's result
(`f(g())`, unless `g` is declared above the loop to return a number, or is
one of Math's built-ins), a struct passed by value and a name of no
known type count as pointers, since the decision is made before the types are
checked. An element's value, as in `f(c[i])`, is no
pointer. A loop in a method that names an instance variable the
class declares further down stays a loop: a block captures an instance
variable from its declaration. A float
reduction is left alone (its sum would reassociate across the items) unless
the goal is speed, as is any other write to an outer variable. The decision
is made from the loop as written, once it is parsed, so it is the same in
every build.

A loop that updates an outer array through an index read from data, as
`h[k] += e`, `h[k]++` or `h[k] = h[k] + e` with `+`, `|`, `&` or `^`, or keeps
each element's minimum or maximum (`if (x < h[k]) h[k] = x;`), becomes a
block with `:reduce(op h[])` when `h` is a one-dimensional array of integers of
a size known when the program is built and the loop uses `h` in no other way
(see [Reductions](#reductions)), which says where it runs:

```c
for (u32 i in 0..N)
    hist[key[i] & 255] += 1;                // becomes par prog.xc:1 :reduce(+ hist[]) { … }
```

A running total, a loop that updates a local integer with one of the
reduction operators and stores it as `a[i] = total;`, becomes a `:scan`
block (see [Running totals](#running-totals-scan)) when the loop is written
`for (T i in a..b) { … }` with braces, has no other reduction, and uses
`total` and `a` in no other way:

```c
for (u32 i in 0..n) { total += x[i]; out[i] = total; }   // becomes par :scan(+ total) { … }
```

**The goal.** A loop's `:goal(speed)` or `:goal(accuracy)` holds for the block
it becomes. Without one, the file's `#goal speed` or `#goal accuracy` line
sets the default, and without that the build's `-fgoal=`; under an explicit
speed, from any of the three, a `+` reduction over a `float` or `double` is
wrapped too. A loop marked `:serial` is never wrapped:

```c
#goal speed
float sum = 0.0f;
for (u32 i in 0..N)                     // becomes a block named after its file and line:
                                        //   par dot.xc:3 :reduce(+ sum) :goal(speed)
    sum = sum + x[i] * y[i];
for (u32 i in 0..N) : serial            // left as it is
    order[i] = order[i - 1] + 1;
```

A `while` loop that counts, `while (v < B) { …; v++; }` with `v` an integer
local written only by that last statement and `B` made of names and
numbers, is wrapped as the `for` loop it amounts to, and `v` holds its final
value after it. A `while` loop with an annotation is left as it is:
`while (v < B) : serial { … }` asks for that, and a `while` loop's
`:goal(...)` sets the goal of its body without making it a block.

**Nests and block literals.** A loop whose body is nothing but a second
ascending loop, with bounds that do not depend on the outer index, becomes
one block over the whole `W × H` grid (the `:grid` form), so a small outer
count no longer limits the work items: `for (i in 0..480) for (j in 0..640)
… ` is 307200 items in one dispatch. Any other loop inside the body stays as
it is, run serially by each work item. A loop inside a block literal is
wrapped like any other; a loop inside a written `par` block is left alone.

What the loop's form cannot tell, the compiler's `par` checks decide afterwards —
whether the items are independent (a scan, `b[i] = b[i - 1] + …`, is not)
and whether the body can run as a block at all. A body that captures a class
instance, makes a dynamic call (a virtual or protocol call, a function
pointer, a callback) or calls a function outside the program has no block
form on any device. A written `par` block that fails is an error; an
automatic one is **demoted to a serial run** instead, so the program still
means what it did. A body only a GPU cannot run (a `double` on Apple GPUs,
say) still becomes a block, and runs on the CPU's threads. `-Wpar-auto`
reports what was wrapped and what was demoted, and why; it is off by
default, since the report is useful once and noise in every build after:

```
warning: this loop runs serially, not as a 'par' block (--par-style): no par form can run it, on the CPU or a GPU, since it captures an ARC'd value (a class instance, String, Array, Map or block); capture plain values
warning: this loop runs on the CPU only (--par-style), because it uses double, which Apple GPUs do not have
``` Blocks the checks pass run as any `par` block
does: `auto` measures and chooses the device, and `XC_PAR_REPORT=1` names
each by the file and line of its loop (`prog.xc:4`), which is also the name
[`Par.ranOn`](#which-hardware-ran-a-block) and `Par.device` take.

### Keeping a program on the CPU: `--par-devices=cpu`

Some programs must never send their data to a GPU or to another machine,
whatever the environment of the person running them says: a program that
holds keys or private mail, say, where an auditor needs to see that it can't
happen. Build such a program with `--par-devices=cpu`:

- Every `par` block, written or made from a loop by `--par-style`, is built for
  the CPU's threads. No GPU kernel is generated or carried in the binary.
- Before `main`'s first statement, the program locks the par runtime to the
  CPU. From then on no GPU is opened, no GPU driver library is loaded and no
  remote worker is contacted, whatever `XC_PAR`, `XC_PAR_REMOTE`,
  `XC_PAR_POOL`, `--xc-par=` or a block's settings ask for. Nothing undoes the
  lock. [`Par.ranOn`](#which-hardware-ran-a-block) reports `cpu` for every
  block.
- A library built with `--emit-lib --par-devices=cpu` records it in its
  interface, and any program that links it takes the lock too, even one
  built without the option.
- With the runtime compiled into the program (`--no-runtime-lib`,
  `XCC_NO_RUNTIME_LIB=1` or `-static`), that runtime is built without the GPU
  and remote back ends: the binary has none of their code, not only none
  that runs. A program that shares `libRuntime` (the default, and always for
  one that links an xc library) has the back ends present but locked out.

```sh
xcc --par-devices=cpu -o vault vault.xc
XC_PAR=gpu ./vault        # still runs every block on the CPU's threads
```

### Across machines: `xcd`

 A GPU on another machine can be a worker on the same tile
queue. The other machine runs `xcd`, the par worker daemon, and the program
names it:

```
# on the machine with the GPU
XC_PAR_SECRET=… xcd -port 7227

# where the program runs
XC_PAR_SECRET=… XC_PAR_REMOTE=<that machine>:7227 ./prog
```

`XC_PAR_REMOTE` is a comma-separated list of `host[:port]`; each becomes a
worker named `remote:<host>:<device>` in `auto`'s hardware key, so the choice
learned with a remote present is kept apart from the one without. A run that
`auto` (or `XC_PAR=gpus` / `all`) sends to the set splits its tiles across the
local devices and the remote ones by their measured throughput, as it does
between two cards in one box; a tile travels as its range plus the slices it
reads of every array whose footprint the compiler knows (as a discrete card's
tile loop stages them), an array with no footprint travels once per run, and
the written slices and the reduction partials come back, folded in tile
order, so the result is the one a local run gives.

With a remote GPU present, `auto` has a fifth candidate: the remote GPUs
alone, the machine's own devices left out. A card across the network can be
many times faster than the machine's own (an integrated GPU beside a remote
RTX 5080), and in a set with it the slow device's share holds the fast one
back; this candidate is measured and learned like the other four, so such a
block goes to the remote card alone.

The daemon runs GPU kernels only (it has none of the program's compiled code),
and it needs the kernel form its GPU takes: build the program with
`-fpar-kernels=all`, which puts every form — Metal, PTX, SPIR-V, WGSL — in
every block, so a Mac program's blocks can run on an NVIDIA card across the
room; a build made where `XC_PAR_REMOTE` is set does this by itself. Both sides must be the same xcc version, and the same byte order and pointer width: a block's arrays travel as the program's own bytes, so a daemon on a machine laid out otherwise is refused, and the report says why. `XC_PAR_SECRET` is a pool
secret the program proves to the daemon (SHA-256 over a nonce); a daemon
started without one takes any program that has none either, from any address,
and one started with a secret refuses a program without it. `XC_PAR_REPORT=1` on
either side says what is sent and run.

Every connection is TLS. The daemon makes itself a certificate the first
time it starts, under `~/.xcc/xcd` (or the directory `XCD_HOME` names), and
prints its fingerprint on its serving line. The program keeps the fingerprint
it sees first for each daemon, in its `par` settings under
`tls.pin.<host>:<port>`, and refuses a daemon that later shows another one,
saying which pin to remove when the change is expected (a reinstalled
daemon, say). The TLS library is not linked into a program: it is loaded when
a daemon is first spoken to, from the toolchain's third-party tree
(`/opt/xcc/3p/tls` on macOS and Linux; the file `XC_TLS_LIB` names takes
precedence). A machine without it reports the daemon unreachable and the
program runs on; the daemon itself does not start without it.

The daemon's greeting says what it has: its GPU's memory and what is free
of it, and the machine's RAM, which the report shows (`par: remote worker …,
14761 MB of 16275 MB VRAM free`); each finished tile comes back with the
daemon's own time on it, summed in the report at the end of a run (`… items
in … us on the daemon's GPU`), so the link's share of a tile's time is
visible beside the compute's. The frames are tagged fields, read by tag, so
a side may carry a field the other does not know.

`XC_PAR_TRACE=<file>` (or `XC_PAR_TRACE=1`, which writes `par-trace.xcpt` in
the current directory) records every run on the tile queue: each
tile as it was handed out, to which device, what the queue expected it to
take, when it came back and how long the device itself spent on it. Open
the file with `tools/par-trace.html` in the compiler's source tree, a page
that draws each run as a timeline per device.

`XC_PAR_TRACE=<host>:<port>` sends the same records, as each run ends, to
`xcmon`, the par monitor in the `xcd` archive. It finds the daemons on the
subnet itself (`-pool NAME` for a pool, `-at host[:port],…` for others),
asks each for its heartbeat every second, and draws them and the programs
tracing to it in a browser page, a stack of cubes per machine, one cube per
device, lit while it has tiles out:

```sh
xcmon                                    # page at http://localhost:7480/
XC_PAR_TRACE=monitor-host:7482 ./prog    # this program's runs appear on it
```

A daemon that stops answering stays on the page, greyed, until it is
removed there. `-port N` moves the page (its feed takes N+1), `-trace N`
the port programs send to.

`XC_PAR_PROBE=1` makes a block's first run a probe: every
worker that takes the block, local or remote, runs it alone at tile sizes
from its floor up by powers of two, the arrays the block writes are put
back between passes, and the report prints each worker's curve, its knee
(the smallest tile at nine tenths of its best rate) and where it saturates,
and for a remote the link's share of the time. What it found is kept in the
program's settings as a starting point: the next run begins from those tile
sizes and rates and keeps adjusting as it goes.

The probe then carries `auto`'s own measurement to the end on that first
run: each device and set of devices it would try, warm-up and timed runs,
one after another on copies of the block with the arrays it writes put back
and its reductions starting again each time, until `auto` has chosen and
kept its choice. The program's own run of the block follows, from that
choice, and the next run of the program places the block without measuring.
That matters most for a block that runs once per program run, which `auto`
would otherwise never finish measuring; the report says when a block is one
(a `par` in `main`, outside every loop). Run a program once with the probe
on a new machine or network, then run it normally.

A daemon keeps what it is sent: every whole array and every
tile's slice, by block, array, offset and length, with a hash of the bytes.
A later run of the block, by the same program or another, sends the hashes
first and the bytes only for what the daemon does not hold; a slice the
daemon wrote stays held too, so a pass over the last pass's result sends
nothing. The queue prefers, for a tile, a daemon that holds its slices. The
cache lives in the daemon's memory, least recently used out first, under
`xcd -cache MB` (half of the first card's memory by default); a slice gone
by the time a tile names it is simply sent again. The report shows, per
daemon, the bytes not sent, and the daemon's log what it served from the
cache.

A daemon checks its device memory before it takes work: a
block whose arrays and tiles in flight would not fit the memory its GPU
reports free is declined, and a tile that would not fit when it arrives
goes back to the program's queue for another device. The program's report
names the figures. A GPU that reports no free figure, as Vulkan devices do
not, is not checked.

A heartbeat measures the link when the program connects (its round trip, and
its bandwidth from a one-megabyte ping) and then asks the daemon every second,
while tiles are being handed out, whether it takes work now. The round trip
sets the smallest tile the program sends that daemon, so the latency is a few
percent of each tile's transfer at most. `xcd -nimby 09:00-17:00` keeps the
daemon's hours free: inside the window it takes no block from a new program
and tells a running one to send its tiles elsewhere, and the program's answer
is the same either way. The window may cross midnight (`-nimby 23:00-07:00`).

A daemon advertises itself on its subnet (multicast DNS, as `_xcd._tcp`),
and `xcd -pool NAME` names the pool it belongs to, so projects on one network
keep separate host sets. A program looks for daemons only when asked to:
with `XC_PAR_POOL` set (and no `XC_PAR_REMOTE`), at its first `par` run it
asks the subnet once and takes every daemon that answered, of that pool and
of its own xcc version. It listens for at least 300 ms, and stops once no
such daemon has answered for 200 ms; while none has answered it listens on, up to
`XC_PAR_MDNS_WAIT` milliseconds (2000 by default), so a busy machine's daemon
is not missed. With neither set it uses no remote
daemon at all, so a program does not send its data to whatever answers on
the network unless it was told to. A daemon on the program's own machine is left out, since
its devices are the program's already; named by address, it is still taken.
`XC_PAR_REMOTE=none` keeps a program on its own machine,
as does `XC_PAR=cpu`; `XC_PAR_REMOTE=mdns` browses whatever the pool (daemons
with no pool when `XC_PAR_POOL` is unset), and may be combined with addresses. A program carries the kernel
form of its own target's GPU unless it was built with `-fpar-kernels=all`
(or with `XC_PAR_REMOTE` naming a remote at build time, which means the
same), so a daemon of another kind takes a block only from a program built
that way; the daemon says so in its log. `xcd -no-mdns` keeps a daemon
off the air; it is still reachable by address. One subnet only: multicast
does not cross routers or VPNs. On macOS, a program or daemon without Local
Network access can neither ask nor answer on the network; the daemon says so
in its log, and with `XC_PAR_REPORT` the program does too. Programs and
daemons on one machine still find each other, as the question is also asked on
the loopback.

A daemon that goes away mid-run costs the run nothing but time: the tiles it
held are handed to the other workers, and a tile is the same wherever it
runs, so the answer is the one a local run gives.

A daemon's answers are checked. For a block with no floating point in it,
whose results are the same bits on any device, the first tile each daemon
returns in a run and one in 16 after it are also run on the program's own CPU,
on all its threads, and compared, written elements and reductions both. A daemon that gets one wrong
is not used again in that run, the CPU's answer stands, and the program says
so. `XC_PAR_VERIFY=all` checks every tile, `XC_PAR_VERIFY=0` none. A
floating-point block is not checked, since another GPU may round differently
and still be right; sampling also cannot catch a daemon that lies only now and
then, so keep remote work to daemons you run.

Several programs may use one daemon at once. Its GPUs serve one program's run
at a time: while one runs, another's heartbeat is told "not now" and it sends
its tiles elsewhere, and a run that waits too long for the GPUs is declined
for that run and asks again on the next.

What pays: blocks with a lot of work per byte moved (deep fractals, searches,
batched scoring) on a fast link. A streaming block moves more than it computes
and loses to the link, and `auto` measures that and keeps the local devices.

## What a body may contain

The compiler holds every block to what a GPU can run, on every target, even
one with no GPU, so a block that builds anywhere builds for a GPU without
changes. The rule covers the body and every function it calls, however deep
the calls go.

**Allowed:** integer, floating-point and `bool` arithmetic; structs; arrays
local to the work item; captured scalars and structs (read-only); captured
arrays and global arrays (read and written element by element); reading
globals; `if`, nested loops, `break` and `continue`; calls to functions that
follow the same rules; and the maths that GPUs have natively, such as
`Math.sqrt`, `sin`, `cos`, `exp`, `ln` and `pow`.

**Refused**, each with an error at the block that names what it found:

| The compiler refuses | Because |
| --- | --- |
| `new`, and any class instance, `String`, `Array`, `Map` or block, used or captured | a GPU has no heap and no reference counting |
| a virtual or protocol call, a function pointer or a callback | a GPU kernel's calls must all be known when it is built |
| recursion, even through a helper | a GPU has no general call stack |
| varargs, `printf` and any other I/O, and calls to code outside the program | a GPU cannot run them |
| writing a global scalar | every work item would race on it; use a reduction, or write an array |
| inline assembly | it is for one CPU |

## Independent work items

Work items may run in any order and at the same time, so none may read what
another writes. A body may read and rewrite its own element of a buffer
(`b[i] = b[i] + a[i]`), use a fixed offset consistently (`b[i + 1]`, written
and read back), and read freely from buffers it does not write, including
through an index table (`a[i] = g[idx[i]]`).

Reading a buffer the block also writes, at another item's element, is refused:

```c
par { for (u32 i in 1..n) { b[i] = a[i] + b[i - 1]; } }   // error: a scan, not a par
```

Each `b[i - 1]` is another item's result, which may not have been computed yet.
That loop is a scan (a running sum): write it with `:scan` (see Running totals: `:scan`), carrying the total in a variable, `t += a[i]; b[i] = t;`.

The test is the usual one for an index that is linear in the item (`k * i + c`):
two accesses can meet across items only when the difference of their offsets
is a multiple of the greatest common divisor of their strides. That
lets `a[2 * i] = a[2 * i + 1] * 3` through — the even elements are written and
the odd ones only read, so no item sees another's work — where the first rule
refused every pair with different offsets. An index computed from data is
taken as able to meet anything.

A write the test cannot place, one element from every item (`c[0] = …`) or
an index from data (`b[idx[i]] = …`), is accepted with a warning
(`par-scatter`): two items might write the same element. So is a buffer
passed to a call that may write through it, other than at the item's own
element: `step(&c[0], …)`, `step(c, …)` or `step(&c[idx[i]], …)`, where
`step` stores through that argument, directly or through a call of its own,
or is a function outside the program. `put(&e[i], …)` passes the item's own
element and gets no warning.

An offset held in a variable the block captures, `a[i + off] = a[i] * 3`,
cannot be settled when the program is built: an `off` of `n` keeps every
item to its own elements, and an `off` of `1` makes each item read the one
before it. Such a block is accepted with a check the runtime
makes before each run, using the variable's value then: where two items
could meet, the block runs serially, as its source reads, and
`XC_PAR_REPORT=1` says so. The check covers one captured integer, added
to or scaled into the index, with the same stride on both sides; anything
else is refused as before. A block whose GPU form cannot be built, so has
nowhere to carry the check, runs serially.

Two captured pointers the block sees as two arrays may be one block of
memory (`u32* b = a;`), which no test at compile time can rule out. The
runtime checks before each run: where two of a block's arrays
overlap and one is written, the block runs serially, one item after another,
as its source reads (`XC_PAR_REPORT=1` says so). Separate arrays are
unaffected.

## Errors in the shape

| The compiler refuses | Because |
| --- | --- |
| a body that is not one ascending loop (without `:grid`) | each work item is one iteration of a range |
| `return` with a value, or inside a loop of the body's own, in a `:grid` body | `return;` ends the work item, and inside a loop it would only end that loop |
| a `break` that would leave a `:grid` body | `return` ends a work item |
| a `break` that would leave the block's loop | the items run in parallel, so it would end only one thread's share of them; `continue` ends a work item |
| assigning a captured scalar | each work item has its own copy; use a reduction or an array |
| a block without `#import "Par.xc"` | the block needs its runtime |
