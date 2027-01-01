---
title: Math
description: "Random numbers, absolute value, square root, logarithms, exp/pow, rounding, fmod, trigonometry, hyperbolic functions, NaN and infinity tests, and float and double constants."
---

`Math` provides random-number generation, integer and floating-point arithmetic
helpers, transcendental functions, and a set of mathematical constants. Every
method is **`static`**: call `Math.sqrt(...)`, `Math.PI()` and so on without
creating an instance.

```c
#import <Math.xc>
```

## Overview

Each backend architecture has its own `Math` (`support/arm64/lib/Math.xc`,
`support/xt6502/lib/Math.xc`, …). The **public API is the same everywhere**, with
the same overloads and constants, so overload resolution behaves the same on
every target. Only the bodies differ. The native backends use libc's PRNG;
xt6502 uses an xorshift generator that matches the host sequence bit-for-bit.
Where the transcendental functions come from is in
[Where the results come from](#where-the-results-come-from).

Zero-argument methods use xcc's overloading by **return type**: `Math.rand()`
and constants such as `Math.PI()` resolve from the type of the variable they
are assigned to, and the compiler emits the version that produces that type.
An argument takes the type of its parameter, so `check(Math.E())` with
`void check(f64 v)` gets the `f64` constant.

Both `f32` (IEEE-754 binary32) and `f64` (IEEE-754 binary64) values have the
same bit layout on every target, so a value computed on one target and read on
another is identical.

:::note[Availability]
On **xt6502** the `f64` overloads are gated behind the `ENABLE_DOUBLE` macro
(default `1`). Reachability analysis trims unused methods, so importing
`Math.xc` does not enlarge `f32`-only programs. To override the gate, pass
`-DENABLE_DOUBLE=1` or `-DENABLE_DOUBLE=0`. On the native
backends the `f64` family is always present. The `f64` constants and the
`f64`-taking overloads of [`rand`](#rand), [`abs`](#abs), [`sqrt`](#sqrt),
[`sin`/`cos`/`tan`/`atan`](#sin), [`ln`](#ln), [`exp`](#exp) and [`pow`](#pow)
are the ones the gate covers, and on xt6502 so are both precisions of the
functions from [`cbrt`](#cbrt) to [`tanh`](#tanh) below, which are built on the
`f64` ones there. [`isNaN`](#isnan) and [`isFinite`](#isfinite) on `f32` are
always present.
:::

## Topics

**Random numbers** · [setSeed](#setseed) · [step](#step) · [rand](#rand)

**Arithmetic** · [abs](#abs) · [sqrt](#sqrt) · [cbrt](#cbrt) · [hypot](#hypot) · [ln](#ln) · [log2](#log2) · [log10](#log10) · [exp](#exp) · [pow](#pow) · [fmod](#fmod)

**Rounding** · [floor](#floor) · [ceil](#ceil) · [round](#round) · [trunc](#trunc)

**Trigonometry** · [sin](#sin) · [cos](#cos) · [tan](#tan) · [atan](#atan) · [asin](#asin) · [acos](#acos) · [atan2](#atan2)

**Hyperbolic** · [sinh](#sinh) · [cosh](#cosh) · [tanh](#tanh)

**Testing values** · [isNaN](#isnan) · [isFinite](#isfinite) · [Edge values](#edge-values) · [Where the results come from](#where-the-results-come-from)

**Constants** · [E · LOG2E · LOG10E · LN2 · LN10 · PI · PI_2 · PI_4 · INV_PI · TWO_PI · TWO_SQRTPI · SQRT2 · SQRT1_2](#constants)

**Lifecycle** · [init](#init)

---

## Random numbers

The generator is a small PRNG: a Marsaglia xorshift on xt6502, and the host libc
generator on the native backends. It seeds deterministically on
first use; seed it explicitly with [`setSeed`](#setseed).

### setSeed
```c
static void setSeed(u16 seed)
```
Re-seeds the generator.

### step
```c
static void step(void)
```
Advances the generator one tick, refreshing the internal `seedLo`/`seedHi` state
that the integer [`rand`](#rand) overloads read. The `rand` overloads call it,
so you rarely need to.

### rand
```c
static u8     rand(void)              // 0..255
static u16    rand(void)              // 0..65535
static u32    rand(void)              // 0..2^32-1
static u8     rand(u8 max)            // 0..max  (max exclusive of +1 wrap)
static u8     rand(u8 lo, u8 hi)      // lo..hi inclusive
static u16    rand(u16 max)           // 0..max
static u16    rand(u16 lo, u16 hi)    // lo..hi inclusive
static f32 rand(void)                // [0.5, 1.0)  (native: see note)
static f64 rand(void)                // [0.5, 1.0)
```
A random value. The unbounded integer overloads span the whole width; the
bounded forms take a maximum or an inclusive `lo`/`hi` range. The `f32` and
`f64` overloads return a value in `[0.5, 1.0)`, the range of the xt6502
implementation (exponent −1, random mantissa). The native ports inline the
expression `0.5 + (random()/2^31)*0.5` so the IR inliner can fold it.

```c
u8  d6   = Math.rand(1, 6);   // dice roll, 1..6
u16 cell = Math.rand(40);        // 0..39
f32 f  = Math.rand();                 // 0.5 <= f < 1.0
```

[↑ Topics](#topics)

## Arithmetic

### abs
```c
static i8     abs(i8 v)
static i16    abs(i16 v)
static i32    abs(i32 v)
static f32 abs(f32 v)
static f64 abs(f64 v)                // xt6502: ENABLE_DOUBLE
```
Absolute value, overloaded across the signed integer widths and both float types.

### sqrt
```c
static f32 sqrt(f32 v)
static f64 sqrt(f64 v)
```
Square root. A negative argument gives NaN; `±0`, `+∞` and NaN come back as
they are. On xt6502 the `f64` result is within 1 ulp of the true root, not
always the nearest double (correct rounding would cost a 6502 program about
3 KB more); elsewhere it is correctly rounded.

```c
f32 hyp = Math.sqrt(dx * dx + dy * dy);
```

### ln
```c
static f32 ln(f32 v)
static f64 ln(f64 v)                 // xt6502: ENABLE_DOUBLE
```
Natural logarithm (base `e`). For other bases divide by `Math.LN2()`,
`Math.LN10()`, etc.

### exp
```c
static f32 exp(f32 x)
static f64 exp(f64 x)                // xt6502: ENABLE_DOUBLE
```
`e^x`, the inverse of [`ln`](#ln).

### pow
```c
static f32 pow(f32 base, f32 power)
static f32 pow(f32 base, i16 power)
static f64 pow(f64 base, f64 power)            // xt6502: ENABLE_DOUBLE
static f64 pow(f64 base, i16 power)             // xt6502: ENABLE_DOUBLE
static f64 pow(f64 base, i32 power)              // xt6502: ENABLE_DOUBLE
static f64 pow(f64 base, u32 power)              // xt6502: ENABLE_DOUBLE
```
`base` raised to `power`, overloaded by exponent type. For an integer exponent,
the integer-typed overload is much cheaper than the float-by-float version.

```c
f32 sq = Math.pow(r, 2);                 // squared, integer fast path
f32 rt = Math.pow((f32)2.0, (f32)0.5);        // square root via pow
```

### cbrt
```c
static f32 cbrt(f32 x)
static f64 cbrt(f64 x)
```
Cube root. Unlike `pow(x, 1.0 / 3.0)` it is defined for a negative `x`:
`Math.cbrt(-8.0)` is `-2`.

### hypot
```c
static f32 hypot(f32 x, f32 y)
static f64 hypot(f64 x, f64 y)
```
`sqrt(x*x + y*y)`, computed without overflow or underflow on the way, so
`Math.hypot(1e300, 1e300)` is `1.414e300` rather than infinity.

### log2
```c
static f32 log2(f32 x)
static f64 log2(f64 x)
```
Base-2 logarithm.

### log10
```c
static f32 log10(f32 x)
static f64 log10(f64 x)
```
Base-10 logarithm.

```c
f64 decades = Math.log10(hi / lo);     // for a logarithmic plot axis
```

### fmod
```c
static f32 fmod(f32 x, f32 y)
static f64 fmod(f64 x, f64 y)
```
The remainder of `x / y` rounded toward zero, `x - n*y` for the integer `n`
nearest zero: it has the sign of `x`, its magnitude is below `|y|`, and it is
exact. `Math.fmod(-5.5, 2.0)` is `-1.5`.

[↑ Topics](#topics)

## Rounding

Each returns a whole number in the argument's own type, so values beyond the
range of any integer type round correctly. A number already whole, such as one
of magnitude 2^52 or more, comes back unchanged. All four are exact.

### floor
```c
static f32 floor(f32 x)
static f64 floor(f64 x)
```
The largest whole number not above `x`: `Math.floor(-2.5)` is `-3`.

### ceil
```c
static f32 ceil(f32 x)
static f64 ceil(f64 x)
```
The smallest whole number not below `x`: `Math.ceil(-2.5)` is `-2`.

### round
```c
static f32 round(f32 x)
static f64 round(f64 x)
```
The nearest whole number, with halfway cases rounded **away from zero**:
`Math.round(2.5)` is `3` and `Math.round(-2.5)` is `-3`.

### trunc
```c
static f32 trunc(f32 x)
static f64 trunc(f64 x)
```
The whole-number part, rounding toward zero: `Math.trunc(-2.7)` is `-2`.

[↑ Topics](#topics)

## Trigonometry

Angles are in **radians**. All four functions exist in both `f32` and `f64`
precision (the `f64` forms gated by `ENABLE_DOUBLE` on xt6502).

### sin
```c
static f32 sin(f32 angle)
static f64 sin(f64 angle)            // xt6502: ENABLE_DOUBLE
```
Sine of `angle`.

### cos
```c
static f32 cos(f32 angle)
static f64 cos(f64 angle)            // xt6502: ENABLE_DOUBLE
```
Cosine of `angle`.

### tan
```c
static f32 tan(f32 angle)
static f64 tan(f64 angle)            // xt6502: ENABLE_DOUBLE
```
Tangent of `angle`.

### atan
```c
static f32 atan(f32 x)
static f64 atan(f64 x)               // xt6502: ENABLE_DOUBLE
```
Arctangent of `x`.

```c
f32 a = Math.PI() / 4;
f32 s = Math.sin(a);                 // ~ 0.7071
f32 c = Math.cos(a);
```

### asin
```c
static f32 asin(f32 x)
static f64 asin(f64 x)
```
Arcsine of `x`, in `[-π/2, π/2]`.

### acos
```c
static f32 acos(f32 x)
static f64 acos(f64 x)
```
Arccosine of `x`, in `[0, π]`.

### atan2
```c
static f32 atan2(f32 y, f32 x)
static f64 atan2(f64 y, f64 x)
```
The angle of the point `(x, y)` from the positive x axis, in `[-π, π]`. Note
the order: **`y` first**. Unlike `atan(y / x)` it gives the right quadrant
and is defined when `x` is zero.

```c
f64 bearing = Math.atan2(dy, dx);
```

[↑ Topics](#topics)

## Hyperbolic functions

### sinh
```c
static f32 sinh(f32 x)
static f64 sinh(f64 x)
```
Hyperbolic sine, `(e^x - e^-x) / 2`.

### cosh
```c
static f32 cosh(f32 x)
static f64 cosh(f64 x)
```
Hyperbolic cosine, `(e^x + e^-x) / 2`.

### tanh
```c
static f32 tanh(f32 x)
static f64 tanh(f64 x)
```
Hyperbolic tangent, in `[-1, 1]`.

[↑ Topics](#topics)

## Testing values

### isNaN
```c
static bool isNaN(f32 x)
static bool isNaN(f64 x)
```
True when `x` is a NaN ("not a number"), the value a function gives for an
argument outside its domain.

### isFinite
```c
static bool isFinite(f32 x)
static bool isFinite(f64 x)
```
True unless `x` is a NaN or an infinity. A program that plots a formula can
test each value with `isFinite` and leave a gap where it is false, rather than
draw a made-up point.

```c
f64 v = Math.log10(x);
if (Math.isFinite(v))
    plot(x, v);
```

### Edge values

At the edges of their domains the functions give the values IEEE 754 and C's
Annex F define, the same on every target:

| Call | Result |
|---|---|
| `asin(x)`, `acos(x)` with `\|x\| > 1` | NaN |
| `ln(0)`, `log2(0)`, `log10(0)` (either sign of zero) | -∞ |
| `ln(x)`, `log2(x)`, `log10(x)` with `x < 0` | NaN |
| `ln(∞)`, `log2(∞)`, `log10(∞)` | +∞ |
| `atan2(±0, -0)` | ±π |
| `atan2(±0, +0)` | ±0 |
| `atan2(±∞, ±∞)` | ±π/4 or ±3π/4 |
| `hypot(±∞, y)`, even with `y` a NaN | +∞ |
| `fmod(x, 0)`, `fmod(±∞, y)` | NaN |
| `fmod(±0, y)` | ±0 |
| `fmod(x, ±∞)` with `x` finite | `x` |
| `round(±0.5)`, `round(±2.5)` | ±1, ±3 (away from zero) |
| `floor`, `ceil`, `round`, `trunc` of ±0 or ±∞ | the argument |
| `trunc(-0.3)`, `ceil(-0.4)` | -0 |
| `cbrt(-8)` | -2 |
| `sinh(±∞)`, `tanh(±∞)` | ±∞, ±1 |
| `cosh(±∞)` | +∞ |
| any function of a NaN, apart from `hypot` above | NaN |

A zero result keeps its sign wherever C's does, so `asin(-0)`, `sinh(-0)` and
`tanh(-0)` are `-0`.

### Where the results come from

`Math.exp`, `Math.ln`, `Math.pow` (every overload, the integer-exponent ones
included), `Math.tanh`, `Math.sin`, `Math.cos`, `Math.atan` and `Math.atan2`
are **deterministic**: one routine written in xc (`MathDet.xc`), in both
`float` and `double`, gives the same bits on every target that runs it, and
the same bits under `:goal(accuracy)` and `:goal(speed)` on a CPU, since a
call has no goal of its own.

- **CPU targets**: arm64 (macOS, iOS, Linux, Android), x86-64 (Linux, linked
  against glibc or freestanding), win64, wasm32 and arm9 give the same
  result. The algorithms are those of FreeBSD's maths library (from Sun's
  fdlibm), ported to xc, with polynomials of their own for `tanh` below 1.
  They use no fused multiply-add: only IEEE add, subtract, multiply, divide,
  compare, conversions between float and integer, and integer bit
  operations, plus read-only integer tables of under 1 KB for `sin` and
  `cos`. Those two reduce the angle exactly: a few Cody-Waite steps for
  moderate angles, and an integer Payne-Hanek reduction (96 bits for `float`,
  the double routine's table of 2/π words) for large ones, so the result is
  within 1 ulp for any angle, however large. `atan` and `atan2` carry the
  rounding error of the polynomial and of the quotient `y / x` into the final
  sum, which is rounded once. The `float` routines use only `float` and
  32-bit integers, and none of their operations has a subnormal operand or
  result: subnormal inputs are normalised and subnormal results rounded from
  the bits, so a device that flushes subnormals in its arithmetic still gives
  the same bits. `pow(x, 0.5)` is not computed as `sqrt(x)`, so the two can
  differ in the last bit.
- **GPUs**: in a `par` block with `:goal(accuracy)` `exp`, `ln`, `pow`,
  `tanh`, `sin`, `cos`, `atan` and `atan2` are printed as helpers in the
  GPU's own language instead of the device's transcendental instruction, so
  `float` gives the CPU's bits on Metal, CUDA, Vulkan and WebGPU. `double`
  does on CUDA; Metal, WebGPU and a
  Vulkan device without `double` run the block on the CPU, which runs the
  same routine. Where a GPU cannot print a routine at all, the block falls
  back to the CPU for the same reason. Under `:goal(speed)` the GPU keeps its
  fast approximations, as before.
- **Bounds**: measured against a high-precision reference (`float` against
  `double`, `double` against `__float128`) — exhaustively over all 2^32
  `float` inputs for `exp`, `ln`, `tanh`, `sin`, `cos` and `atan`, and over
  samples of 20 to 100 million inputs plus sweeps around the boundaries
  (results near 0 and 1, overflow and underflow, inputs near 1, subnormal
  edges, multiples of π/2 and the atan/atan2 cutoffs) for `pow`, `atan2` and
  the eight `double` functions — the worst error is:

  | Function | `f32` worst | `f64` worst |
  |---|---|---|
  | `exp` | 0.911 ulp | 0.898 ulp |
  | `ln` | 0.888 ulp | 0.890 ulp |
  | `tanh` | 0.947 ulp | 0.941 ulp |
  | `pow` | 0.868 ulp | 0.849 ulp |
  | `sin` | 0.826 ulp | 0.789 ulp |
  | `cos` | 0.846 ulp | 0.779 ulp |
  | `atan` | 0.853 ulp | 0.853 ulp |
  | `atan2` | 0.750 ulp | 0.700 ulp |

  (Each worst case is rounded up to 0.001 ulp.)

  The target bounds are 1 ulp for all of these except `pow`, which is 2 ulp,
  in both precisions. A NaN input gives the canonical quiet NaN
  (`0x7fc00000` for `float`, `0x7ff8000000000000` for `double`) on every
  device, rather than the device's own payload. The edge values are those in
  the table above, and `exp`/`pow` overflow to ±∞ and underflow to ±0 or a
  subnormal with the sign Annex F gives. With `FPCR.FZ` set on arm64 (floats
  below the normal range flushed to zero in arithmetic), the `float` routines
  return the same bits.
- **Atari ST** and **xt6502**: these eight functions keep the target's
  size-first versions and are outside the guarantee.
- **The other functions**:
  - **arm64** (macOS, Linux, Android) and **arm9**: the platform's C maths
    library, correctly rounded or within 1 ulp of it for these functions.
  - **x86-64** (Linux, `-static` or not) and **win64**: xcc's own maths
    library, linked into the program. The worst errors measured against the
    true value are under 1 ulp for `tan`, `asin`, `acos`, `log2`, `log10`,
    `hypot` and `cbrt`; 1.55 for `sinh` and `cosh`. `tan` reduces the angle
    with as many bits of π as it needs, so it stays within 1 ulp for any
    angle, however large.
  - **wasm32**: the JavaScript engine's `Math`.
  - **Atari ST** and **xt6502**: built in xc on that target's own `sqrt` and
    `atan`, so as accurate as those are.
  - **xt6502 `sin`, `cos` and `tan` of an `f64`**: within **1e-7 relative**
    of the true value (`tan` 2e-7) for angles below about 1.6e6, by design: a
    short series is enough for that, and every routine a 6502 program links
    costs it memory. The bound holds next to a multiple of π/2 too, where a
    result near zero keeps its sign and `tan` stays finite. Beyond 1.6e6 the
    error grows with the angle, and past about 3.4e9 the result is NaN.
  - **xt6502 `atan`, `asin`, `acos` and `atan2` of an `f64`**: within **1e-7
    relative** over their whole domain, by the same design.

`floor`, `ceil`, `round`, `trunc` and `fmod` are exact everywhere. The `f32`
forms round the `f64` result once where the platform has no `f32` function of
its own.

[↑ Topics](#topics)

## Constants

Each constant is a zero-argument accessor with an `f32` and an `f64` overload;
the compiler picks based on the assignment target (the `f64` forms are gated
by `ENABLE_DOUBLE` on xt6502).

```c
static f32 PI(void)
static f64 PI(void)                  // xt6502: ENABLE_DOUBLE  (pattern for all constants)
```

| Method | Value |
|--------|-------|
| `Math.E()` | Euler's number |
| `Math.LOG2E()` | log₂(e) |
| `Math.LOG10E()` | log₁₀(e) |
| `Math.LN2()` | ln(2) |
| `Math.LN10()` | ln(10) |
| `Math.PI()` | π |
| `Math.PI_2()` | π / 2 |
| `Math.PI_4()` | π / 4 |
| `Math.INV_PI()` | 1 / π |
| `Math.TWO_PI()` | 2π |
| `Math.TWO_SQRTPI()` | 2 / √π |
| `Math.SQRT2()` | √2 |
| `Math.SQRT1_2()` | √(1/2) |

```c
f32 pi_f = Math.PI();                // f32 overload
f64 pi_d = Math.PI();                // f64 overload
```

[↑ Topics](#topics)

## Lifecycle

### init
```c
void init(void)
```
The zero-argument initializer. On the native backends it does nothing (the host
PRNG self-seeds on first use); on xt6502 it prepares the generator state. Static
callers never need it.

[↑ Topics](#topics)

## A note on the float format

`f32` is **IEEE-754 binary32** (4 bytes) and `f64` is **IEEE-754 binary64**
(8 bytes) on every target, including the 6502. A literal carries IEEE bytes from
the lexer through to the back end, so a value written in source, stored to a file
on one target and read back on another is bit-identical.

The 6502 ROM math pack uses a different format: **BCD**-encoded floats with a
6-decimal-digit mantissa. xcc floats are binary, which is much cheaper to
multiply and divide on a CPU with no decimal arithmetic, at the cost of a
binary↔ASCII conversion to print.

On the register machines the arithmetic is native hardware floating point. On
xt6502 the hand-written routines in `support/xt6502/asm/float/` and
`support/xt6502/asm/double/` implement add, subtract, multiply, divide and the
math functions. The code generator emits `JSR` to them and links only the ones a
program reaches.
