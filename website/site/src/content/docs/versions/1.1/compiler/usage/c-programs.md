---
title: C programs
description: Building a C program with xcc, what it needs installed, which parts xcc compiles itself, and how its loops become par blocks.
slug: versions/1.1/compiler/usage/c-programs
banner:
  content: 'This is the documentation for xc 1.1. <a href="/compiler/">The current documentation</a> describes the newest version.'
pagefind: false
---

`xcc` builds a C program the way it builds an xc one:

```bash
xcc -o mandel mandel.c
```

The program's loops become `par` blocks wherever their iterations are
independent, so the same unchanged C runs on every core and on the GPU. The
source needs no pragmas or annotations. `--par-style=cpu` builds it as written,
on one thread. See [par blocks](/versions/1.1/compiler/language/par/) for how a block chooses
its devices.

A program built from several sources in one command (`xcc -o app main.xc
lib.c`) shares one runtime between them, the target's shared `libRuntime`.
Where there is none (on win64, and with `--no-runtime-lib` or `-static`), the
runtime comes with the xc file, or with the first C file when there is no xc
file, and the other C files are compiled whole by clang: their loops stay
loops rather than becoming `par` blocks.

A loop that updates a global array through an index read from data, such as a
histogram, becomes a block too:

```c
for (unsigned i = 0; i < n; i++)
    hist[key[i]] += 1;
```

The update must be `+=`, `|=`, `&=` or `^=` on an integer element, or a
minimum or maximum (`if (x < h[k]) h[k] = x;`, with `<`, `<=`, `>` or `>=`
either way round), the array a global of fixed size, and the loop must touch
it in no other way. Each thread
updates a private copy of the array, and the copies are combined into it when the
block ends, so the result is the serial loop's. Such a block runs on the CPU's
threads; it has no GPU version yet.

## What it needs

C is an add-on: `xcc` uses the C compiler and headers already on the machine and
ships none of its own. `clang` must be on the `PATH`:

| Platform | What to install |
|---|---|
| macOS | the Xcode Command Line Tools (`xcode-select --install`) |
| Linux | the distribution's `clang` package |
| Windows | LLVM for Windows (`clang` on the `PATH`) and Microsoft's C headers and libraries (the Visual Studio Build Tools or the Windows SDK), which that `clang` uses |

Without `clang`, building a `.c` file stops with
`a C file needs clang, which compiles it`. xc programs never need it.

A C program is built for the machine `xcc` runs on by default. `-A x86_64`,
`-A win64` and `-A arm64-linux` cross-compile it, given that target's C headers:
musl's for x86-64 Linux (`XTC_MUSL_ROOT`), mingw's for win64, and glibc's for arm64
Linux (`XTC_ARM64_LINUX_ROOT`, a copy of an arm64 Linux machine's `usr/include`).
Without them `xcc` says which headers it needs.

On a Mac, `-A ios` and `-A ios-sim` build C for iPhone and the iOS simulator.
The headers are the iOS SDK's (Xcode's, or the one `SDKROOT` names), the same
SDK the link reads, so the system libraries link by name:

```sh
xcc -A ios-sim -o app app.c -lsqlite3
```

`-A wasm32` builds C for the browser and Node into the one module the target
writes, with xc's memory, stack and function table. It needs a clang with the
WebAssembly back end (LLVM's; Apple's has none; `XTC_WASM_CLANG` names one) and
wasi-libc (`XTC_WASI_SYSROOT`; `brew install wasi-libc`, or a distribution's
`wasi-libc` package). The parts of wasi-libc the program uses are linked into
the module, and `malloc` and `free` use xc's heap, so C and xc share one
allocator. Standard output and standard error go where xc's output goes (the
terminal under Node, the console in a page); `main` gets the arguments and the
environment xc's `Process` sees, and its return, or `exit`, ends the program
after the `atexit` handlers run. C's files (`fopen`, `open`, `rename`,
`remove`, `mkdir`) are the files xc's `FileHandle` and `Directory` see: under
Node, the working directory; in a page, the origin's private file system
(OPFS), which needs the worker run loop, as `FileHandle` does (a browser
without JSPI reaches it through a file-system worker; the page's own thread
has no files). SQLite keeps a database file there with its default
settings. There are no sockets.

`wasm32` has no object files, so `-c` is refused there: give xcc all the
program's sources in one command, an xc file (at most one) and any number of C
files. Each C file other than the program's own is compiled whole by clang,
with the line's `-I`, `-D`, `-U`, `-O` and C `-std=`:

```sh
xcc -A wasm32 -O2 -DSQLITE_ENABLE_FTS5 -o app app.xc sqlite3.c
```

A `wasm32` library (`--emit-lib`) may hold C code too, built the same way
(`xcc --emit-lib -A wasm32 -o libLib Lib.xc lib.c`). The program and all its
libraries share one C library: a library copies only the C functions with no
state of their own (`strlen`, `memcpy`), and calls the program's for the rest
(stdio, `errno`, `malloc` and `free`), so their output comes out in one stream,
in order, and memory one allocates another may free.

Other targets do not build C.

## What xcc compiles

`clang` turns the C into LLVM IR, before any of LLVM's own optimisation, and
`xcc` reads each function of it into its own IR. From there the function takes the
same path as an xc one: `xcc`'s optimiser, its vectoriser (with SIMD copies picked
at load on x86-64), the outliner that makes `par` blocks, and its back end and
linker.

A function `xcc` cannot read yet is compiled by `clang` instead, and so are the
program's global variables; the two halves are linked into one executable.
`clang` builds its half as it would build the program: at `-O3` when `xcc` is
given `-O3`, and for the build's x86-64 level when one is named (`-mavx2`,
`-msimd=avx512`, `-march=x86-64-v3` or `-v4`). Under the default `-msimd=auto`
its half is baseline x86-64 code.
A global array of a numeric type, 64 KB or more, gets pages of its own in
clang's half, so a `par` block on a unified-memory GPU uses it in place (see
[global arrays](/versions/1.1/compiler/language/par/#arrays-the-gpu-shares-simd-pointers)). A
variadic function's definition is one of these, as is anything using an
intrinsic, an atomic or a construct the reader does not know. Set
`XC_C_TRACE=1` to list each function left to `clang` and why:

```bash
XC_C_TRACE=1 xcc -o prog prog.c
xcc: C path: left to clang: @log_line
xcc: C path:   because of a parameter of a type not read (in log_line: ...)
```

## Structs shared with C

An xc struct whose fields are C types has the layout C gives it, so C code can
take and return it. A field whose type is an xc class is the class's instance
inline, its header included (see
[structs](/versions/1.1/compiler/language/types/#structs)), and C has no declaration for it.
In a struct shared with C, declare such a field as a pointer, `Counter* c;`.

## Heap arrays

A loop over two pointers runs as a block only when the runtime can tell the
arrays apart. On x86-64 Linux (glibc, the default dynamic link) and on macOS,
the program's own `malloc`, `calloc`, `realloc`, `aligned_alloc` and
`posix_memalign` calls of 64 KB and more get a block from `xcc`'s runtime, which
records where it starts and how long it is. Smaller requests go to the C
library, and a block of the C library's stays one when `realloc` grows it. A
loop runs as a block when its arrays are such blocks, each passed from its
start; a pointer into the middle of a block, a smaller block, or memory a
library allocated is unknown, and the loop runs serially, with the same answer.

The blocks work with every C library: a library may realloc or free one, and the
program may free memory a library allocated. On Linux the executable exports
`free`, `realloc` and `malloc_usable_size` for this; on macOS the blocks come
from a malloc zone of their own, so `malloc_size` answers for them. A program
that defines its own `malloc` keeps it. C++ `new` and `new[]` work the same way:
the program's `operator new` and `operator delete` calls are the runtime's for
64 KB and more (the aligned forms stay the C++ library's). A `-static` Linux
program and the other targets use the C library for every block.

## Options

`-I <dir>`, `-D<name>[=<value>]` and `-std=<standard>` (such as `-std=c99`,
`-std=c11` or `-std=c17`; without it, `clang`'s own default) are passed to
`clang`, which also reports a standard it does not know; the optimisation level
(`-O0` to `-O3`, `-O3` by default) and every code-generation option are `xcc`'s, as
for an xc program. `--par-style=auto` and the `par` environment variables (`XC_PAR`,
`XC_PAR_THREADS` and the rest) behave as they do for xc.

## Floating point

`xcc` fuses a multiply into the add or subtract that uses it within an
expression (one rounding instead of two), as C allows and as `clang` does by
default (`-ffp-contract=on`), on every target. A result can therefore differ
from the separately rounded one in its last bits. On x86-64 the fused
instruction needs FMA. Under `-mavx2` or `-msimd=avx512` the whole program is
built for a CPU that has it. Under the default `-msimd=auto` the program runs
everywhere, and at one level: every function with a multiply-add (whichever
half of the build compiles it) has a baseline copy and one for AVX2 and FMA,
and the program picks a level for all of them when it loads. On a CPU with FMA
every multiply-add fuses, as in `clang`'s `-mfma` build; on one without, none
does, as in `clang`'s default build.

`-fsimd-clones=vector` copies only the functions `xcc` vectorises, as for an xc
program, which makes a smaller program: a multiply-add in any other function
then rounds each operation on its own, on every CPU.

On arm64 and x86-64 a matrix multiply (three nested loops that sum
`a[i][k] * b[k][j]` into each element of the result) is one call to `xcc`'s
matrix kernel, which fuses each multiply-add as `clang` does (on x86-64, at
the AVX2 and AVX-512 levels; at the base level nothing fuses, as in `clang`'s
default build). Its results are bit-identical to
`clang`'s when no input is a NaN. When one is, the result is a NaN as well; on
arm64 its payload bits can differ from `clang`'s (ISO C leaves NaN payloads
unspecified), and on x86-64 the loop runs, so they are `clang`'s.

`-ffp-contract=fast` also fuses across statements, as GCC does by default, and
`-ffp-contract=off` fuses nothing. Under `-fgoal=accuracy` nothing is fused on
any target, whatever `-ffp-contract` says: each operation is rounded on its
own, as ISO C describes.

## 16-bit floats

`_Float16` and `__bf16` are xc's [`f16` and `bf16`](/versions/1.1/compiler/language/types/#small-floats-f16-bf16-and-f8),
and `xcc` compiles the functions that use them. Each operation is worked in
`float` and rounded to the type once, the result ISO C gives for `_Float16` under
`FLT_EVAL_METHOD` 0. Where `clang` itself evaluates a `_Float16` expression in
`float` and rounds once at the end (on x86-64, where it keeps that excess
precision), its IR says so and `xcc` follows it, so the program prints what the
`clang`-built one does. A multiply-add `clang` marks for fusing rounds once, as a
fused instruction does. A function taking or returning either type passes it as
C does, so it calls and is called by the functions `clang` compiles. A loop over
`_Float16` arrays becomes a `par` block that runs on the CPU's threads. A vector
of either type leaves its function to `clang`.

## 8-bit floats

C has no 8-bit float type. In C an xc [`f8`](/versions/1.1/compiler/language/types/#small-floats-f16-bf16-and-f8)
of any pack is its bit pattern, a `uint8_t`: an `extern` xc function declared
as taking or returning an `f8` is, to C, one taking or returning a `uint8_t`,
on every target. `Fp8.xc`'s conversions are `extern`, so C code linked into an
xc program can call them, by name or through a pointer:

```c
uint8_t fp8E4M3(double x);       /* round to E4M3, saturating */
uint8_t fp8E4M3Nan(double x);    /* round to E4M3, NaN beyond 448 */
uint8_t fp8E5M2Sat(double x);    /* round to E5M2, saturating */
float fp8E4M3Value(uint8_t v);   /* an E4M3 pattern's value */
```

## 4-bit floats

C has no 4-bit float type either. An xc [`f4`](/versions/1.1/compiler/language/types/#f4-and-f4-arrays)
is, to C, a `uint8_t` holding its pattern in the low nibble, and an f4 array
is its bytes: two elements to each byte, element 0 in the low nibble. An xc
`f4[]` passes to a C `uint8_t*` parameter as it is, and an `extern` xc
function declared with an `f4[]` parameter takes a `uint8_t*` from C. C reads
and writes element `i` in byte `i >> 1`, at bit `(i & 1) * 4`. `Fp4.xc`'s
conversions are `extern`:

```c
uint8_t fp4E2M1(double x);       /* round to f4, saturating at 6 */
float fp4E2M1Value(uint8_t v);   /* an f4 pattern's value */
```

## C++

C++ takes the same path: see [C++ programs](/versions/1.1/compiler/usage/cpp-programs/).
