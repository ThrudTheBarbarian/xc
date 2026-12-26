---
title: Types
description: The fixed-width scalars, structs, enums, pointers, arrays, type inference and casting.
---

## Primitive types

| Type | Size | Meaning |
|------|------|---------|
| `u8`, `i8` | 1 byte | 8-bit unsigned / signed integer |
| `u16`, `i16` | 2 bytes | 16-bit unsigned / signed integer |
| `u32`, `i32` | 4 bytes | 32-bit unsigned / signed integer |
| `u64`, `i64` | 8 bytes | 64-bit unsigned / signed integer |
| `f32` | 4 bytes | IEEE-754 binary32; `float` is an alias |
| `f64` | 8 bytes | IEEE-754 binary64; `double` is an alias |
| `f16` | 2 bytes | IEEE-754 binary16 (pack `e5m10`) |
| `bf16` | 2 bytes | bfloat16, `f16:pack(e8m7)` |
| `f8` | 1 byte | OCP FP8 E4M3 (pack `e4m3`, `finite`) |
| `bool` | 1 byte | alias of `u8`; values are `true` and `false` |
| `void` | — | absence of value (function returns, parameter list `(void)`) |
| `string` | pointer | alias of `u8*` (pointer to null-terminated bytes) |
| `pointer` | target-defined | typeless pointer |

Every width is the same on every target: a `u32` is four bytes on the 6502 and on
arm64. Only pointers vary: 3 bytes on the banked xt6502 (`{lo, hi, bank}`), 8
bytes on the 64-bit hosts, 4 on arm9/m68k. Code that needs the number should use
`sizeof(T*)` instead of a fixed constant.

Casting an integer to a pointer keeps the full width of the target's pointer. A
wider integer gives its low bytes, and a narrower one is sign-extended if it is
signed and zero-extended if not. So a pointer stored in an `i64` or `u64`, or in
a `u32` where pointers are 4 bytes or less, converts back to the same pointer. On
xt6502 the integer's third byte is the bank. An integer narrower than three bytes
fills the 16-bit address and gives bank 0, so its sign never reaches the bank.

Floating point is IEEE-754 on every target, including the 6502, where a software
runtime or hardware on the FPGA does the arithmetic.

### `f32` and `f64`

`f32` and `f64` name the floating point types, as `i32` and `u64` name the
integer ones. `float` is another name for `f32`, and `double` another name for
`f64`: each pair is one type, so values pass between the two spellings with no
conversion, `sizeof(f32)` and `sizeof(float)` are both 4, and an `Array<f32>` is
an `Array<float>`. Two functions whose parameters differ only in the spelling
have the same signature, and declaring both is a redefinition. Diagnostics,
interfaces and the debugger show these types as `float` and `double`.

`f32` and `f64` are built-in type names, not keywords, so a variable, parameter
or field may still be called `f32` or `f64`.

A float literal without a suffix takes the precision of its context, rounded
once from its digits: `f64 d = 0.1;`, `d * 0.1` and `(f64)0.1` all use the
`f64` nearest 0.1, and `f64 s = 0.1 + 0.2;` adds in `f64`. In an `f32` context
it is an `f32`. With no type of its own, as in `auto x = 0.1;` or a variadic
argument, it is an `f64`, as in C. The `f` and `d` suffixes fix the type
everywhere. [Float literals](/compiler/language/lexical/#float-literals) lists
the contexts.

A NaN is a NaN wherever it is computed, but its payload bits and its sign
are not kept from one device to another. When a `par` block, or a loop that
[`--par-style`](/compiler/language/par/#loops-that-become-blocks---par-style)
makes a block of, runs on a GPU, an operation on a NaN returns that GPU's own
NaN, even under `:goal(accuracy)`. Every other value is the same. Code that
looks at a NaN's bits should mark its loops `: serial`, so they stay on the
CPU.

### Small floats: `f16`, `bf16` and `f8`

`f16` is the IEEE-754 binary16 type: one sign bit, 5 exponent bits and 10
mantissa bits, with a largest finite value of 65504. `bf16` is bfloat16: 8
exponent bits and 7 mantissa bits, the range of `f32` with less precision
(largest finite value about 3.39e38). Both are 2 bytes, aligned as `u16` is on
the target.

`f8` is the OCP FP8 E4M3 type: one sign bit, 4 exponent bits and 3 mantissa
bits. It has no infinity, and only the all-ones patterns (`0x7F` and `0xFF`)
are NaN, which gives it one more binade: its largest finite value is 448.
`f8:pack(e5m2)` is OCP FP8 E5M2, with IEEE's infinities and NaNs and a largest
finite value of 57344. `f8:pack(ue8m0)` is the unsigned scale of the OCP
microscaling formats: 8 exponent bits and no sign or mantissa, holding the
powers of two from 2^-127 to 2^127; `0xFF` is NaN, and it has no zero and no
infinity. Every `f8` pack is 1 byte, aligned to 1.

All of them work on every target, in locals, globals, arrays, struct fields,
ivars, parameters, returns, `Array<T>`, `new T[n]` and library interfaces, and
all keep subnormals as IEEE-754 defines them. `f16`, `bf16` and `f8` are
built-in type names, so no import is needed.

#### Packs

A float type's bit layout is its pack, written `:pack(eXmY)` after the type: one
sign bit, X exponent bits and Y mantissa bits, with 1 + X + Y the type's width.
The pack is part of the type, so it can appear anywhere a type can: in
declarations, fields, parameters, returns, casts, `Array<…>`, typedefs,
`sizeof` and `new`.

| Spelling | Type |
|----------|------|
| `f16:pack(e5m10)` | `f16` (its default pack) |
| `f16:pack(e8m7)` | `bf16` |
| `f16:pack(e6m9)`, `f16:pack(e7m8)` | other 16-bit packs |
| `f8:pack(e4m3)` | `f8` (its default pack) |
| `f8:pack(e5m2)` | OCP FP8 E5M2 |
| `f8:pack(e2m5)` … `f8:pack(e6m1)` | other 8-bit packs |
| `f8:pack(ue8m0)` | the unsigned scale |
| `f4:pack(e2m1)` | `f4` (its only pack) |
| `f32:pack(e8m23)` | `f32` (its only pack) |
| `f64:pack(e11m52)` | `f64` (its only pack) |

A pack also fixes its special values, its kind, which a custom pack may name
after the split, as in `f8:pack(e3m4, finite)`:

| Kind | Meaning | Default for |
|------|---------|-------------|
| `ieee` | the all-ones exponent is infinity (mantissa 0) or NaN | every pack but E4M3 |
| `finite` | no infinity; only the all-ones pattern is NaN | `f8` (E4M3) |
| `none` | no infinity and no NaN | `f4` (e2m1) |

A `finite` or `none` pack has at most 7 exponent bits. `ue8m0` takes no kind.
Every pack is a distinct type, and every pack with its kind: `f8:pack(e5m2)`
and `f8:pack(e5m2, finite)` are two types. Diagnostics write a pack as it is
spelled here. Any other pack is an error that names what to write.

#### Conversions and type rules

A value converts implicitly only when every value of its type, its infinities
and NaNs included, converts exactly:

| From | Converts implicitly to |
|------|------------------------|
| `f4` | `f8`, `f8:pack(e5m2)`, `f16`, `bf16`, `f32`, `f64` |
| `f8` (E4M3) | `f16`, `bf16`, `f32`, `f64` |
| `f8:pack(e5m2)` | `f16`, `bf16`, `f32`, `f64` |
| `f8:pack(ue8m0)` | `bf16`, `f32`, `f64` |
| `f16`, `bf16` | `f32`, `f64` |
| any other pack | each pack, `f32` and `f64` with the mantissa bits, the range and the special values to hold it |

Everything else needs a cast: `f32` or `f64` to any pack, `f16` to `bf16` and
back, `f8` to `f8:pack(e5m2)` and back, an integer to a pack, and a pack to an
integer. A literal takes the type its context needs and is rounded to it, so
`f8 w = 0.1;`, `w + 1` and `w * 0.5` need no cast. A literal beyond the type's
range is an error, in every pack: `f8 w = 500.0;` is refused, and a literal of
`f8:pack(ue8m0)` must be above zero.

Mixed arithmetic widens to the type that holds both operands: `f8 + f16` is
`f16`, `f16 + f32` is `f32`, and `f16 + u8` is `f16`. Two packs neither of which
holds the other have no common type: `f16 + bf16` and `f8 + f8:pack(e5m2)` are
errors; convert both, as in `(f32)a + (f32)b`. `f8:pack(ue8m0)` is a scale and
mixes with no other type: `s * x` with an `f32` `x` needs `(f32)s * x`. It
cannot be negated.

Conversions round to nearest, ties to even, and keep subnormals. A value too
large for the type becomes an infinity of its sign where the pack has one
(`ieee`). Where it has none (`finite`, `none`, `ue8m0`) the value saturates to
the largest finite value of its sign, and so does an infinity. A NaN stays a
NaN, with its sign, except in a `none` pack, which has no NaN and gives +0. For
`ue8m0`, zero and values below 2^-127 give 2^-127, and a negative value gives
NaN. A conversion to an integer takes the integral part, truncated toward zero;
a value beyond the integer type's range saturates to its end, and a NaN gives
0. A conversion to `bool` is `false` for both zeros and `true` for anything
else, NaN included (every `ue8m0` value is `true`).

`printf` and other variadic functions receive a small float as a `double`, as
they do a `float`, so `%f` prints it.

#### Explicit conversions

`Fp8.xc` has the conversions to the standard 8-bit packs with the overflow rule
a cast does not give, as the OCP FP8 specification's saturating and
non-saturating conversions do, and the default ones by name:

| Function | Result | Beyond the largest finite value, and an infinity |
|----------|--------|---------------------------------------------------|
| `fp8E4M3(f64 x)` | `f8` | the largest finite value (the cast's rule) |
| `fp8E4M3Nan(f64 x)` | `f8` | NaN |
| `fp8E5M2(f64 x)` | `f8:pack(e5m2)` | infinity (the cast's rule) |
| `fp8E5M2Sat(f64 x)` | `f8:pack(e5m2)` | the largest finite value |
| `fp8UE8M0(f64 x)` | `f8:pack(ue8m0)` | 2^127 (the cast's rule) |
| `fp8UE8M0Nan(f64 x)` | `f8:pack(ue8m0)` | NaN |

`fp8E4M3Value`, `fp8E5M2Value` and `fp8UE8M0Value` give a value as an `f32`,
exactly. All of them round to nearest, ties to even, and are `extern`, so C can
call them (see below).

```c
#import "Fp8.xc"

f8 a = (f8)big;               // 448 when big is beyond it
f8 b = fp8E4M3Nan(big);       // NaN when big is beyond 448
```

#### Arithmetic

`+`, `-`, `*`, `/`, unary minus, the comparisons, compound assignment, `++` and
`--` work on every pack. Each operation converts its operands to `f32`, works
in `f32`, and rounds the result to the operands' type, saturating or becoming
an infinity as a conversion does. Because `f32` has more than twice the
precision of any pack plus two bits, the result is the correctly rounded
result of the operation, and a chain of operations rounds after every step, as
ISO C's `_Float16` does. Negation flips the sign bit. The square root is
`(f16)Math.sqrt((f32)h)`, which rounds once and is exact in the same way.

```c
f16 a = 1.0;
f16 b = 0.0004887;
f16 s = a + b;                   // 1.0009765625, the f16 nearest the sum
f32 t = (f32)a + (f32)b;         // 1.0004887
f8 w = 448.0;
f8 x = w * 2;                    // 448: E4M3 saturates
```

Where a target has instructions for a type, the compiler uses them, and the
results are the same bits the software routines give, NaN payloads included:

| Target | Native | Software |
|---|---|---|
| arm64 macOS and iOS | `f16` conversions to and from `f32` and `f64`, from integers, `+ - * /`, the square root and comparisons (half-precision instructions); `bf16` conversions to and from `f32` (integer instructions); every `f8` pack and `f4` to `f32` (a load from a table of the pack's 256 or 16 values) and from `f32` (integer instructions and one `f32` addition; `f8:pack(ue8m0)` excepted) | `bf16` from `f64` and integers, the other 16-bit packs, `f8` and `f4` from `f64` and integers, `f8:pack(ue8m0)` from `f32`, conversions to integers |
| arm64 Linux and Android | `f16` conversions to and from `f32` and `f64` and from integers; on CPUs with FP16 (ARMv8.2, such as the Raspberry Pi 5) `f16` arithmetic and comparisons as on macOS; `bf16`, `f8` and `f4` as above | `f16` arithmetic on ARMv8.0 CPUs (such as the Raspberry Pi 4) is done in `f32` with the native conversions; the rest as above |
| x86-64, win64 | `f16` conversions to and from `f32` and from integers on CPUs with AVX2 (F16C); `bf16`, `f8` and `f4` as above | `f16` on CPUs without AVX2; `f16` from `f64`; arithmetic in `f32`; the rest as above |
| wasm32 | `f8` and `f4` as above | everything else |
| arm9, m68k, xt6502 | none | everything |

At `-O2` a loop over `f16` or `bf16` arrays (loads, conversions, `+ - * /`,
square roots and stores, with `f32` arrays mixed in) is vectorised where the
conversions are native, with the same bits as the scalar loop:

| Target | Vectorised |
|---|---|
| arm64, FP16 (Apple silicon, Raspberry Pi 5) | eight `f16` lanes in the half-precision instructions when the whole loop is in `f16`, else four lanes converted with `fcvtl` and `fcvtn` |
| arm64, ARMv8.0 (Raspberry Pi 4) | four lanes, converted with `fcvtl` and `fcvtn` and computed in `f32`, rounded to the type after each operation |
| x86-64 and win64 with AVX2 | eight lanes, converted with F16C's `vcvtph2ps` and `vcvtps2ph` and computed in `f32`, rounded after each operation |
| x86-64 without AVX2, and the AVX-512 version of a function | not vectorised |

`bf16` widens by a shift and narrows by rounding the bits to nearest even in
integer lanes, on every row above. A sum over `f16` or `bf16` elements stays
scalar, so it adds in the order the loop is written. A loop over `f8` or `f4`
elements is not vectorised: each element converts through its table or the
integer sequence.

Where the instructions depend on the CPU, a program has one version of each
function that uses them and one without, and picks per function when it loads
([`-msimd=auto`](/compiler/usage/cli/), the default at `-O2`); `-march=` and
`-msimd=` build one level instead. Every Apple silicon Mac has FP16.

A `par` block that computes in `f16`, `bf16`, `f8` or another 16- or 8-bit
pack runs on the GPU too, with the CPU's
results: Metal converts `f16` in its own `half` type, and every other type and
interface converts in the kernel ([Small floats on the
GPU](/compiler/language/par/#small-floats-on-the-gpu)). A block that reads or
writes `f4` array elements runs on the GPU as well, each GPU thread writing
whole bytes ([f4 arrays](/compiler/language/par/#f4-arrays)).

#### Calling C

C has no 8-bit float type. An `f8` of any pack, and a 16-bit pack other than
`f16` and `bf16`, crosses to and from C as its bit pattern: C sees a
`uint8_t` (or `uint16_t`), and an `extern` function taking or returning one
passes it as that integer on every target. C converts with `Fp8.xc`'s
functions, which take and return those patterns (`uint8_t fp8E4M3Nan(double)`,
`float fp8E4M3Value(uint8_t)`).

`f16` and `bf16` are C's `_Float16` and `__bf16`. Between xc functions either
travels as its 16-bit pattern, in an integer register or stack slot. A function
that C calls or defines takes and returns them as C does:

- a C library function, imported with `#import <Lib>` (whose debug
  information declares a `_Float16` parameter as `f16` and a `__bf16` one as
  `bf16`);
- a function declared without a body and ending in `...`;
- a function declared `extern`, with a body or without. Declare a C function
  you write the prototype for `extern`, and give an xc function that C calls,
  by name or through a pointer, `extern` too.

| Target | Where C passes `_Float16` and `__bf16` |
|--------|----------------------------------------|
| `arm64` | the low 16 bits of `v0`–`v7` (`h0`–`h7`); on the stack, 2 bytes packed on macOS and iOS, an 8-byte slot on Linux and Android |
| `x86_64` | the low 16 bits of `xmm0`–`xmm7`; on the stack, an 8-byte slot |
| `win64` | the low 16 bits of `xmm0`–`xmm3`, by position; on the stack, an 8-byte slot |
| `arm9` | the low 16 bits of a core register or 4-byte stack slot (the soft-float convention) |

`wasm32`, `m68k` and `xt6502` have no C with these types, so a C library
function or bodyless variadic that takes or returns one is an error there; give
it a `float`. An `extern` function keeps xc's convention on those targets.

### `f4` and f4 arrays

`f4` is the OCP MX FP4 element type, e2m1: one sign bit, 2 exponent bits and
1 mantissa bit, with no infinity and no NaN. Its 16 values are ±0, ±0.5, ±1,
±1.5, ±2, ±3, ±4 and ±6. It is a built-in type name, its one pack is `e2m1`
(`f4:pack(e2m1)` is `f4`), and it follows the rules of the other small floats
above: conversions round to nearest, ties to even, a value beyond 6 and an
infinity saturate to ±6, a NaN gives +0, a literal beyond the range is an
error (`f4 w = 7.0;` is refused, since 7 rounds past 6), and arithmetic works
in `f32` and rounds once. It converts implicitly to `f8`, `f8:pack(e5m2)`,
`f16`, `bf16`, `f32` and `f64`, which hold every `f4` value.

An `f4` scalar (a local, global, field, parameter or return) is one byte,
aligned to 1, with the value in the low nibble and the high nibble zero.

An f4 array packs two elements to a byte, element 0 in the low nibble, as the
OCP MX specification and PyTorch's `float4_e2m1fn_x2` pack them. `f4 a[n]` takes
⌈n / 2⌉ bytes, and `sizeof` says so; `.length` and the bounds checks count
elements. This holds for globals, locals, arrays in structs and classes, and
`new f4[n]`.

```c
f4 w[5];                      // 3 bytes; sizeof(w) is 3, w.length is 5
w[0] = 1.5;                   // the low nibble of byte 0
w[1] = -6.0;                  // the high nibble of byte 0
w[4] = w[0] + w[1];           // -4.5 rounds to -4; the low nibble of byte 2
w[2] += 0.5;
for (f4 v in w) Stdio.printf("%f\n", v);
```

Reading `a[i]` loads byte `i >> 1` and takes nibble `i & 1`. Writing `a[i] = v`
rounds `v` to `f4`, loads the byte, replaces the nibble and stores the byte: a
read-modify-write. Compound assignment and `++`/`--` on an element do the same.

An element has no byte address, so there is no pointer to `f4`:

- `&a[i]` is an error, and so is passing an element to an out-parameter. `&a[0]`
  is the array itself.
- `f4*` is an error. An f4 array is passed and held as `f4[]`, which refers to
  the array's first byte: a function parameter (a fixed array passes to it), a
  variable, a field, a return, and the result of `new f4[n]`. An `f4[]` is
  indexed and compared, and it does not step or dereference: `p + 1`, `p++` and
  `*p` are errors.
- An `f4` scalar is a whole byte, so `&x` is allowed: it is an `f4[]` of one
  element.

```c
f32 total(f4[] a, u32 n)
{
    f32 s = 0.0;
    for (u32 i = 0; i < n; i++)
        s = s + a[i];
    return s;
}

f4[] h = new f4[9];           // 5 bytes
h[8] = 3.0;
f32 t = total(h, 9) + total(w, 5);
```

On `arm64`, `x86_64` and `win64` a heap array's header records its count of
elements, so `.length` and `for (v in h)` work on an `f4[]` from `new f4[n]`.
On the other targets the header counts bytes, and the length of an `f4[]` is
known only where `new f4[n]` gives it a constant; elsewhere it is an error, and
the count has to be kept beside the array.

An f4 array takes no initialiser list; a global one starts at zero, and its
elements are assigned one by one. `Array<f4>` holds each value boxed, as for the
other small floats.

#### Threads

Because a write rewrites the whole byte, two threads writing the two elements
of one byte at the same time can lose one of the writes, as two threads
writing neighbouring C bitfields can. A `par` block never does this: on the
CPU and on a GPU it splits its range so that no two threads write one byte (see
[par](/compiler/language/par/#f4-arrays)). Hand-written `Thread` code that
writes neighbouring elements from several threads should store with
`f4StoreAtomic` from `Fp4.xc`, which swaps the element's nibble into its
32-bit word in one atomic step:

```c
#import "Fp4.xc"

f4StoreAtomic(a, i, v);       // as a[i] = v, safe against another thread
                              // writing a[i ^ 1]
```

It is not available on `xt6502` and `m68k`, which have no threads.

#### f4 and C

C has no 4-bit float type. An `f4` scalar crosses to and from C as the
`uint8_t` holding its pattern in the low nibble, as an `f8` does. An f4 array
crosses as its bytes: C sees a `uint8_t*`, two elements to each byte, element 0
in the low nibble, and an `f4[]` passes to a `uint8_t*` parameter of a C
function with no cast. An `extern` xc function with an `f4[]` parameter takes
that pointer. `Fp4.xc` has the conversions by name, callable from C:
`uint8_t fp4E2M1(double x)` rounds as a cast does, and
`float fp4E2M1Value(uint8_t v)` gives the value.

### `i64` / `u64` on every target

64-bit arithmetic works on all seven targets. `arm64`, `x86_64` and `win64` do it
in registers, and `wasm32` through the VM's native `i64` opcodes. The narrow
targets do it out of line: m68k through line-A HLE selectors, arm9 through inline
`adds`/`adc` plus libgcc, and xt6502 through hand-written routines in
`support/xt6502/asm/{i64,u64}/`.

The answers are identical everywhere, including 64-bit literals. Add, multiply,
divide, shift, unsigned wraparound and comparison of a 2^40 value all agree
byte-for-byte between a 6502 and an arm64.

`sizeof(i64)` is 8 on every target, because width is a layout contract: a struct
containing an `i64` lays out identically everywhere.

### Conversions

- Assigning a wider integer to a narrower one **truncates**, with no sign
  extension.
- Assigning `f32`/`f64` to an integer takes the **integral part**, truncated
  toward zero: `(i32)3.7` is `3`, `(i32)-3.7` is `-3`. Magnitudes that overflow
  the destination saturate to `0`.
- **Same-width arithmetic stays at that width.** There is no C-style promotion to
  `int`, so `u8 + u8` wraps at 8 bits. Only mixed-width operands widen
  (`u8 + u16` → `u16`). To get a wider result, widen the operands:

```c
u8 a = 200, b = 100;
u8  narrow = a + b;                  // 44  — 300 & 0xFF
u16 wide   = a + b;                  // 44  — STILL a u8 add
u16 real   = (u16)a + (u16)b;        // 300 — widen the OPERANDS
```

The destination does not change how the operator computes, so an expression means
the same thing wherever its result goes. C differs: it promotes both operands to
`int` and would give 300 for the second line.

## Structs

Structs gather related data into a value type with copy semantics, passed and
returned by value. Field alignment is target-defined. The 6502 packs fields
byte by byte (padding would waste bytes on a byte-oriented CPU), and the register
machines insert padding so each field lands on its natural boundary. Declaration
order is always preserved.

```c
typedef struct {
    u16 x;
    u8  y;
} CursorPos;

CursorPos topRight = {319, 0};
CursorPos middle   = {159, 100};
```

Initialisers use `{ … }`, as C does. Members are listed in declaration order;
omitted trailing members are zero-filled, and supplying more elements than the
struct holds is a compile-time error.

A struct local with no initialiser is zero-filled as well, as a stack class
instance is: every member of `CursorPos p;` starts at zero, and nothing is left
as whatever the stack held.

A field whose type is a class holds an instance of that class inline, as an
ivar does: `V v;` is the instance itself, header included, and `V* v;` is a
reference to one. An instance in a struct behaves as a stack instance does. It
is set up with the struct (its fields zero, its vtable set, its parameterless
`init()` run). A copy of the struct copies the instance and retains the objects
it refers to. When the struct goes out of scope, the instance is torn down and
its `dealloc()` runs. The same holds for a struct inside another struct and for
an array of structs.

```c
class Counter { Box* box; u32 n; }

struct Slot { u8 id; Counter c; }   // c is a whole Counter, inside the Slot

Slot a;
a.c.box = new Box();
Slot b = a;                         // b.c is a copy; the Box has two owners
```

A struct can be returned by value:

```c
CursorPos centre(void) {
    CursorPos c = {160, 96};
    return c;
}
```

You may not return a pointer to a stack-resident struct, because the storage goes
away when the scope ends:

```c
CursorPos* bad(void) {
    CursorPos c = {1, 2};
    return &c;        // illegal — c dies at scope exit
}
```

Passing `&struct` as an argument is fine: the callee only holds the pointer for
the duration of the call.

## Enumerations

```c
enum suits = {hearts, clubs, diamonds, spades};
enum directions = {N = 4, S, E, W};      // 4, 5, 6, 7
```

Enumerations start at 0 unless given an explicit value; subsequent entries
increment by 1. The compiler picks the smallest unsigned type that holds every
value.

## Arrays

```c
u8  cakes[3];
u8  spaces[]  = {' ', '\t', '\n'};       // size inferred from the initialiser
u16 scores[8] = {100, 87};               // remaining 6 slots zero-filled
```

Array size is part of the type; with an initialiser present the size in `[ ]` may
be omitted.

Arrays are one-dimensional. A second `[ ]` on the same declarator is a parse
error — `i32 g[2][3];` is rejected at the second bracket, in a global position
and in a local one alike — so a rectangular table is flattened by hand and
indexed `row * width + col`. (Heap arrays from `new T[N]` are one-dimensional
for the same reason.)

A local or field array is at most 4 GB, and so is a struct and, except for the
large globals below, a global array; a larger one is a compile error that says
so. Allocate it with `new T[n]` instead: on arm64, x86-64 and win64 a heap
array takes any size.

A global array with no initialiser that is 1 GiB or more is a *large* global
on the 64-bit targets that have room for one. It takes no space in the
executable, only the pages the program touches are backed by memory, and it
may be larger than 4 GB:

- On x86-64 Linux (`-A x86_64`, statically or dynamically linked, and in
  shared libraries), arm64 Linux (`-A arm64-linux`) and Android, it is laid
  out after all other data and reached through the GOT.
- On arm64 macOS and iOS, where an image must stay below the shared library
  region, it is reserved at start-up: before any other initialiser of the
  program or library that uses it runs, its pages are mapped, zeroed and
  page-aligned. If they cannot be, start-up stops with
  `xc: cannot reserve N bytes for the global 'name'` and exit status 70. C code
  cannot declare such a global `extern` there.
- On iOS the reservation is limited by the address space the system gives
  the app, which varies by device: on an iPhone with about 7.5 GB of memory
  (iOS 26.6), 4 GiB worked and 8 GiB was refused at start-up with that message. A heap array (`new T[n]`) meets the
  same limit, but its size can be chosen at run time, to suit the device.

A local array, a field, or a global with an initialiser keeps the 4 GB limit.

The rest of a program's global data has a limit of its own, set by how far
its code reaches it directly; past it the link is refused:

| target | the rest of the global data |
|---|---|
| x86-64 Linux, win64 | under 1.75 GB (RIP-relative addressing reaches 2 GB) |
| arm64 Linux, Android | under 3.75 GB (`adrp` reaches 4 GB) |
| arm64 macOS, iOS | about 1.9 GB (the image must end below the shared library region, at 6 GB) |
| wasm32 | under 3.75 GB, 960 MB in a program that starts threads |
| m68k | 16 MB on a 68000, 1.75 GB on a 68020 or later |
| arm9 | 3.75 GB for the whole image |

win64 has no large globals: a PE image cannot hold one, so allocate the largest
arrays with `new T[n]` there, as anywhere a limit is in the way.

### Assigning an array

Assigning one array to another of the same type copies the elements, as a struct assignment
copies the fields:

```c
i32 x[3] = {1, 2, 3};
i32 y[3];
y = x;                      // y is 1 2 3
x[0] = 9;                   // y[0] is still 1
```

Each element is assigned as `y[i] = x[i]` would be. A class pointer is retained, and the one
it replaces is released. A `weak:` element is registered with its new referent, and a struct
element's class pointers are retained. An array whose elements own nothing (numbers, plain
structs) is copied in one move. When the elements do own something, both sides must name a place
(a variable, a field or an element); otherwise, assign the array to a local first. Arrays of
different lengths can't be assigned to each other.

### `T[]`: a reference to an array

Empty brackets with no initialiser to size them make a reference to an array:
a pointer to its first element. The brackets can go before the name or after it:

```c
i16[] samples = new i16[4096];   // the same as i16* samples
i16   frame[] = new i16[256];    // also a pointer
void  mix(i16[] out, u32 n);     // a parameter, as i16 out[] is
```

This is the form for an array that lives elsewhere: a heap array, a field or
global that is given one, a parameter or a return value. `a[i]` indexes that
array, and `&a[i]` is the address of its element `i`, which passes to C as a
`T*`. With a `{ … }`, byte-list, string or range initialiser, the brackets
size an array instead, as above.

### Range initialiser

Fixed-size arrays with an integer element type also accept a range:

```c
u8  buf[10] = 0..10;      // 0, 1, 2, 3, 4, 5, 6, 7, 8, 9
u8  b2[5]   = 1...5;      // 1, 2, 3, 4, 5   (inclusive)
u16 b3[4]   = 100..104;   // 100, 101, 102, 103
i8  b4[3]   = -2..1;      // -2, -1, 0
```

Both bounds must constant-fold, and the resulting count must match the declared
element count; mismatches and non-literal bounds are rejected at compile time.
Float, struct and class arrays still need the `{ … }` form.

### `.length`

Fixed-size arrays and heap-allocated pointers both expose a `.length`
pseudo-property:

```c
u16 local[8];
u16 n1 = local.length;        // compile-time constant: 8

u16* heap = new u16[64];
u64 n2 = heap.length;         // 64
```

On a heap pointer, `.length` reads the element count from the allocation header.
Its type follows the target: `u64` on `arm64`, `x86_64` and `win64`, so an array of
more than 2³² elements reports its whole length; `u32` on `arm9` and `wasm32`; `u16`
on `m68k`, whose header holds a 16-bit count. A fixed-size array's `.length` has the
same type. The same width counts `for (v in arr)` and slice loops over a heap array.

Assigning `.length` to a narrower integer is allowed, as any narrowing is. Passing it
to an overloaded function needs an overload that takes the full width, or a cast:
with only `u16` and `u32` overloads, a `u64` argument matches neither without
narrowing, and the call is ambiguous.

`.length` on a pointer the compiler did not record a count for (one that crossed a
function boundary, or came from anywhere but `new T[N]`) is a compile error, since
there is no map entry to answer from. It never yields a wrong number.

## Pointers

Pointer syntax uses `*`, as C does. `&` takes an address, and `*` dereferences:

```c
u16  value = 1234;
u16* p = &value;
u16  v = *p;                  // load
*p = 4321;               // store
```

:::caution[The sigil binds to the TYPE]
Unlike C, `*` is part of the type rather than the declarator, so this declares
**two pointers**:

```c
u16* x, y;                    // BOTH are u16*
```

In C the same line gives you a pointer and an integer. This is intended, and it is
the difference most likely to surprise a C programmer reading xcc.
:::

`->` is sugar for "dereference and reach a member": `p->x` is `(*p).x`. Unlike C,
`.` on a pointer-to-struct or pointer-to-class also works, because the compiler
auto-dereferences. Class receivers conventionally use `.`, because a class
instance is nearly always reached through a pointer, and `sprite.draw()` reads
better than `sprite->draw()`.

Adding an integer to a pointer steps by elements, as in C. Subtracting two
pointers gives the number of elements between them, as a signed integer the
width of a pointer on the target:

```c
u32  arr[10];
u32* p = &arr[7];
u32* q = &arr[2];
auto d = p - q;               // 5
u32* r = q + 3;               // &arr[5]
```

A pointer argument must point at a scalar of the width the parameter declares.
Passing an `i32*` where an `i64*` is declared would let the callee write eight
bytes into four, so it is an error:

```c
void wide(i64* out) { out[0] = 1; }

i32 narrow = 0;
wide(&narrow);                // error: argument 1 of 'wide' is a i32* where a i64* is declared
wide((i64*)&narrow);          // accepted: the cast says it is meant
```

The check compares widths only. `u32*` for `i32*` differs in sign and is accepted,
as are `void*`, pointers to pointers, and pointers to structs and classes.

A hardware register is a pointer to a fixed address, reached by casting:

```c
volatile u8* COLBK = (u8*)$D01A;
*COLBK = *COLBK + 1;      // both accesses happen even at -O3 (volatile)
```

### Forward declarations

A type name must be declared before a pointer to it is written. `Gadget* g`
with no `Gadget` anywhere in reach is an error, `Unknown type 'Gadget'`, as a
by-value use of the name is. To name a class whose declaration is somewhere
else, declare it forward:

```c
class Coder;                  // Coder is a class, declared elsewhere

void save(Coder* c);          // a pointer to it: fine
```

A pointer is all a forward declaration gives. Calling a method, reading a
field, `new`, `sizeof` and a variable of the class itself need the class's
declaration, and without it each is an error that names the file when the
include path has one of that name:

```
error: 'Coder' is declared but not defined here; #import "Coder.xc"
```

The declaration may come later in the same file, or from a file or library
the program imports, and a library that only forward-declares a class works
with the class its client declares. A forward declaration of a name that is
a struct, an enumeration or a protocol is an error. `struct S;` declares a
struct the same way, C's incomplete type, for a handle only ever used
through a pointer.

### The null pointer: `nil`

`nil` is the null pointer, of whatever pointer type the place it is used in
has: a class pointer, a pointer to a scalar, a `string` or the raw `pointer`.
It is written wherever a pointer is wanted and compared with `==` and `!=`.

```c
Node* head = nil;
if (head == nil) head = Node.make();
u32* p = nil;
string s = nil;
Node* firstOr(Node* a, Node* b) { return a != nil ? a : b; }
```

`nil` is a pointer and nothing else: `u32 n = nil`, `nil + 1`, `nil < p` and
`n == nil` with an integer `n` are errors. The literal `0` still converts to a
pointer as it always has, so existing code is unaffected; `nil` says what is
meant, and the compiler holds it to that. A class pointer assigned `nil`
releases what it held, as assigning `0` does.

Among overloads, `nil` chooses a pointer parameter and never an integer one:
with `f(Node* n)` and `f(u32 x)` declared, `f(nil)` calls the first. It fits
every pointer parameter alike, so a call that could go to two pointer
overloads is ambiguous, and a cast picks one: `g((Node*)nil)`. And `nil` is a
pointer of no particular type, so `auto p = nil` is an error; name the type.

### Integers, structs and class pointers

An integer is not an object. Given to a class pointer (`Box* b = n;`, an
argument, a return), it is an error naming both types: write `nil` for no
object, or `(Box*)n` if the number really holds an object's address. The
literal `0` still converts, as `nil`. An integer given where an `Object` or a
collection's element is expected is the exception: it becomes a `Number`, so
`a.add(i)` and `a.remove(i)` work as written.

A class pointer is not a class value. `Range r = p;` with `p` a `Range*` is an
error; `Range r = *p;` copies the object `p` points to. In the same way a
struct value does not convert to a class (a value, a pointer or a protocol),
nor a class value or pointer to a struct.

## Casting

Casting uses C's `(type)` syntax:

```c
u16 n = (u16)x;
```

Two extensions handle class-pointer traffic:

- `(Dog*) animal`: runtime-checked downcast. On a mismatch the program traps.
- `(Dog* ?) animal`: **failable** downcast. On a mismatch it yields `(Dog*)0`;
  on success, the retyped pointer. Pair it with an `if (d != 0)` guard.

Upcasts, same-class casts and non-class-pointer casts are unaffected. See
[Inheritance & protocols](/compiler/language/inheritance/) for details.

## Type inference: `auto`

`auto` infers a variable's type from its initialiser:

```c
auto x = 3;          // u8
auto x = -3;         // i8
auto x = 257;        // u16
auto x = -259;       // i16
auto x = 65589;      // u32
auto x = -555_555;   // i32
auto x = 4.5;        // f32
auto x = "hi";       // string (u8*)
auto x = true;       // bool
```

Integer literals pick the smallest type that holds them; positive values become
unsigned, negative values signed.

Inference follows expressions and function returns too, widening where a
mixed-width expression requires it:

```c
u8 a = 4, b = 5;
auto c = a + b;       // c is u8

u8 a = 4; u16 d = 500;
auto e = a + d;       // e is u16  (widened)

// given:  u8 fn(void) { … }
auto v = fn();        // v is u8
```

Prefer explicit types. Use `auto` where the expression makes the type obvious.

## Type aliases: `typedef`

Any type can be aliased:

```c
typedef u16   Tick;
typedef u8*   bytes;
typedef RGB[] palette;
```

Aliases are transparent: `Tick` and `u16` are interchangeable everywhere.

A typedef of a function signature also spells a bound-method type:
`typedef void Handler(i32 v);` gives you `Handler^`. See
[Bound methods & callbacks](/compiler/language/bound-methods/).

## Protocols

A `protocol` is a named interface: method signatures with no bodies. In the type
system, a protocol name in a type position (usually as a pointer, e.g.
`Drawable*`) accepts any conforming class instance. Conformance and
optional methods are covered on
[Inheritance & protocols](/compiler/language/inheritance/).

## Worked example

```c
// types.xc — the scalar types, integer width rules, and pointers.
#import "Foundation.xc"
#import "Stdio.xc"

i32 main(void)
{
    u8  small = 200;
    u16 mid   = 60000;
    i32 wide  = -100000;
    u64 huge  = (u64)1 << (u64)40;

    // printf follows C: a narrower integer is passed as an int, and with a
    // literal format the compiler sizes each conversion to its argument, so
    // plain %d prints every one of these whole.
    Stdio.printf("u8=%d u16=%d (as i32 %d) i32=%d\n", small, mid, (i32)mid, wide);
    Stdio.printf("2^40 = %ld:%ld (hi:lo)\n", (u32)(huge >> 32), (u32)huge);

    // Same-width arithmetic stays at that width.
    u8 a = 200, b = 100;
    u8  wrapped = a + b;                 // 300 & 0xFF = 44
    // Widening the DESTINATION does not help — `u16 w = a + b;` is still a u8
    // add, and still 44. To get the true sum, widen the OPERANDS.
    u16 widened = (u16)a + (u16)b;       // 300
    Stdio.printf("u8 200+100 -> %d   widened -> %d\n", (u16)wrapped, widened);

    // Literal prefixes: $ hex, % binary, _ ignored anywhere in a literal.
    u16 hex = $BEEF;
    u8  bin = %1010_0101;
    u32 big = 1_000_000;
    Stdio.printf("hex=%ld bin=%d big=%ld\n", (i32)hex, (u16)bin, big);

    // Pointers use *, & takes an address.
    u16 value = 1234;
    u16* p = &value;
    Stdio.printf("*p = %d\n", *p);
    *p = 4321;
    Stdio.printf("value now %d\n", value);

    // The sigil binds to the TYPE, so this declares TWO pointers.
    u16* x, y;
    x = &value; y = &value;
    Stdio.printf("both pointers: %d %d\n", *x, *y);

    bool ok = true;
    f32 f = 1.5;
    f64 d = 3.1d;
    Stdio.printf("bool=%d float=%f double=%lf\n", ok ? (u16)1 : (u16)0, f, d);
    return 0;
}
```

```
u8=200 u16=60000 (as i32 60000) i32=-100000
2^40 = 256:0 (hi:lo)
u8 200+100 -> 44   widened -> 300
hex=48879 bin=165 big=1000000
*p = 1234
value now 4321
both pointers: 4321 4321
bool=1 float=1.500000 double=3.100000
```
