---
title: Memory
description: "Wiping and constant-time comparison of secret bytes on every target; on xt6502 also bulk fill, clear, copy and overlap-safe move."
---

`Memory` is a static class of byte primitives. On every target it has two
methods for secret data: [wipe](#wipe), a zeroing the optimiser never removes,
and [equal](#equal), a comparison whose time does not depend on the bytes. On
xt6502 it also has four bulk primitives: fill, clear, copy, and an overlap-safe
move. These are **`static`** and take **raw `u16` addresses** rather than typed
pointers. Take the address of the first element and cast:

```c
#import <Memory.xc>

u8 screen[960];
Memory.memclr((u16)&screen[0], 960);
```

## Overview

`wipe` and `equal` are in `Memory` on every target. The bulk primitives are in
xt6502's own `Memory` (`support/xt6502/lib/`), whose method bodies are inline
6502 assembly; their bulk paths patch the high byte of their own `LDA`/`STA`
instructions once per page (self-modifying code), which is where the speed
comes from.

:::note[Availability]
`memset`, `memclr`, `memcpy` and `memmove` exist only on **xt6502**. Called on
any other target they are a missing-method error. `wipe` and `equal` exist
everywhere.
:::

## Topics

**Secret data** · [wipe](#wipe) · [equal](#equal)

**Bulk operations (xt6502)** · [memset](#memset) · [memclr](#memclr) · [memcpy](#memcpy) · [memmove](#memmove)

---

## Secret data

### wipe
```c
static void wipe(pointer p, u64 n)
```
Sets `n` bytes starting at `p` to zero, eight bytes at a time on arm64,
x86-64 and wasm32 and a byte at a time on the other targets. The optimiser
keeps every one of these stores, even when nothing reads the bytes again, as
it would not for an ordinary loop that zeroes a buffer about to be freed.
Use it for a key, a token or a password in a buffer before the buffer is
released or reused:

```c
u8 key[32];
loadKey(&key[0]);
useKey(&key[0]);
Memory.wipe(&key[0], 32);
```

### equal
```c
static bool equal(pointer a, pointer b, u64 n)
```
Whether the `n` bytes at `a` and at `b` are the same. It reads every byte of
both and never branches on what it reads, so the time it takes depends on `n`
alone and says nothing about where the first difference is. Use it to check a
MAC, a token or a password hash, where an early-exit comparison would let a
caller find the right value a byte at a time by timing the answers.

---

## Bulk operations (xt6502)

All four return immediately when `len == 0`.

### memset
```c
static void memset(u16 addr, u8 val, u16 len)
```
Sets `len` bytes starting at `addr` to `val`. It handles an arbitrary
`[addr, len)` in three phases: leading bytes up to the next page boundary go
through a simple per-byte loop, the page-aligned middle runs an unrolled 16-`STA`
inner loop, and the trailing bytes use the simple loop again. The bulk middle
costs about **5.7 cycles/byte**, compared with roughly **11 cycles/byte** for a
naive `(ptr),Y` loop.

### memclr
```c
static void memclr(u16 addr, u16 len)
```
Shorthand for `memset(addr, $00, len)`: fills `len` bytes with zero.

### memcpy
```c
static void memcpy(u16 dst, u16 src, u16 len)
```
Copies `len` bytes from `src` to `dst`. **Source and destination must not
overlap.** If overlap is possible or unknown, use [`memmove`](#memmove). A
4-cycle check at the top of the call picks one of two paths:

| Case | Inner loop | Cost |
|---|---|---|
| `src` **and** `dst` both page-aligned | unrolled 16×(`LDA`+`STA`) absolute,Y, high bytes patched once per page | ~10 cycles/byte |
| anything else, and every trailing partial page | simple indirect-`Y` loop | ~16 cycles/byte |

The fast path needs *both* addresses on a page boundary; otherwise the 16
absolute-addressed stores would cross a page mid-loop. The check pays for itself
as soon as a copy spans one full aligned page, so there is no need to choose
between the paths yourself.

### memmove
```c
static void memmove(u16 dst, u16 src, u16 len)
```
Overlap-safe copy. When `dst <= src` (or the regions do not overlap) it calls
[`memcpy`](#memcpy). When `dst > src` and the regions might overlap, it copies
**backward** from the highest byte so the source is not overwritten mid-copy.
The backward path is the simple indirect-`Y` loop with no unrolling, because
overlapping copies are typically small in-buffer shifts where page alignment
would not help.

[↑ Topics](#topics)

## Self-modifying code

The unrolled paths patch the high byte of their own `LDA` / `STA` instructions
once per page, so the method body must live in **writable RAM**. xcc methods
always do, whatever their placement (`:main`, `:banked`, `:shadow`), so you have
nothing to arrange.

## Reachability

If a program never calls `memset` / `memclr` / `memcpy` / `memmove`, the
bodies are stripped at link time. Importing the file with `#import` alone costs
nothing.
