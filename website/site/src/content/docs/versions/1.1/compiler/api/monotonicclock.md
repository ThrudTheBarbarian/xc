---
title: MonotonicClock
description: "The host's monotonic clock in nanoseconds, for measuring intervals: MonotonicClock.monotonicNanos(). A complete method reference."
slug: versions/1.1/compiler/api/monotonicclock
banner:
  content: 'This is the documentation for xc 1.1. <a href="/compiler/">The current documentation</a> describes the newest version.'
pagefind: false
---

`MonotonicClock` reads the host's monotonic clock: the one to measure intervals with.

```c
#import "MonotonicClock.xc"

i64 t0 = MonotonicClock.monotonicNanos();
// … work …
i64 took = MonotonicClock.monotonicNanos() - t0;     // nanoseconds
```

Its origin is the host's choice (usually its boot), so only the difference
between two readings means anything. Changing the wall clock does not move
it. [`RunLoop`](/versions/1.1/compiler/api/runloop/)'s timers run on it.

| Target | Source |
|---|---|
| Linux, Android, macOS, iOS | `clock_gettime(CLOCK_MONOTONIC)` |
| Windows | `QueryPerformanceCounter` |
| wasm32 | `performance.now()`, through the loader |

:::note[Availability]
**arm64** (macOS, iOS, Linux, Android), **x86_64**, **win64** and **wasm32**.
Importing it on **xt6502**, **m68k** or **arm9** is a compile-time error.
:::

## MonotonicClock

### monotonicNanos

```c
static i64 monotonicNanos(void)
```

Nanoseconds on the host's monotonic clock.
