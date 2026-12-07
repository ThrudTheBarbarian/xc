---
title: Clock
description: "The host's monotonic clock in nanoseconds, for measuring intervals: Clock.monotonicNanos(). A complete method reference."
---

`Clock` reads the host's monotonic clock: the one to measure intervals with.

```c
#import "Clock.xc"

i64 t0 = Clock.monotonicNanos();
// … work …
i64 took = Clock.monotonicNanos() - t0;     // nanoseconds
```

Its origin is the host's choice (usually its boot), so only the difference
between two readings means anything. Changing the wall clock does not move
it. [`RunLoop`](/compiler/api/runloop/)'s timers run on it.

| Target | Source |
|---|---|
| Linux, Android, macOS, iOS | `clock_gettime(CLOCK_MONOTONIC)` |
| Windows | `QueryPerformanceCounter` |
| wasm32 | `performance.now()`, through the loader |

:::note[Availability]
**arm64** (macOS, iOS, Linux, Android), **x86_64**, **win64** and **wasm32**.
Importing it on **xt6502**, **m68k** or **arm9** is a compile-time error.
:::

## Clock

### monotonicNanos

```c
static i64 monotonicNanos(void)
```

Nanoseconds on the host's monotonic clock.
