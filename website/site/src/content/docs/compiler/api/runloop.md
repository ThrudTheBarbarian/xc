---
title: RunLoop
description: "Hand work to one thread from any other, and run timers there: post, run, stop, runPending, after and every. How a worker's result gets back to the main thread. A complete method reference."
---

A `RunLoop` is a queue of blocks and the thread that runs them. Any thread
can [`post`](#post) to it. The blocks run in order on the thread that calls
[`run`](#run).

```c
#import "RunLoop.xc"
```

## Overview

```c
RunLoop* main = RunLoop.main();

main.post(block void(void) { … });                           // from any thread
main.after(500, block void(void) { … });                // once, in 500 ms
Timer* t = main.every(1000, block void(void) { … });    // until t.cancel()

main.run();                                                  // until main.stop()
```

This is how work done on another thread gets back to the main one.
[`Http`](/compiler/api/http/) and [`AsyncFiles`](/compiler/api/asyncfiles/)
normally call their completion blocks on their own worker threads. After
`deliverOn(RunLoop.main())` they post them here instead:

```c
Http.deliverOn(RunLoop.main());
Http.fetch(url, block void(u32 status, String* body) {
    // runs on the thread that calls RunLoop.main().run()
    });
RunLoop.main().run();
```

[`run`](#run) blocks until [`stop`](#stop). A program that already has a
loop of its own, such as a UI toolkit's frame callback, calls
[`runPending`](#runpending) from it instead. That runs whatever is queued and
returns. If that loop sleeps until it has an event, it installs a
[`setWakeHook`](#setwakehook) so that a post wakes it.

Timers are checked once per jiffy (1/60 s), so a timer can fire up to about
17 ms late. They use the host's monotonic clock
([`MonotonicClock`](/compiler/api/monotonicclock/)), so changing the wall clock does not move
them.

:::note[Availability]
**arm64** (macOS, iOS, Android), **x86_64**, **win64** and **wasm32**.
Importing it on **xt6502**, **m68k** or **arm9** is a compile-time error.
:::

## On wasm32

A page's thread cannot block, so on wasm32 nothing waits: [`post`](#post),
[`after`](#after) and [`every`](#every) hand their blocks to the host's
`setTimeout` and `setInterval`. The blocks run from the page's (or Node's)
event loop once the code running now returns, the way `Url.fetch` and
`WebSocket` deliver. The surface is the same, so code that schedules work
needs no `#if`. What differs:

- [`run`](#run) returns at once. Write the program so that nothing it needs
  runs after `run()`.
- [`runPending`](#runpending) returns at once, except in a program whose
  `main` waits on the GPU or on files (below): there it runs the blocks
  held while `main` waited, and answers how many.
- [`stop`](#stop) cancels every timer and posted block still waiting, which
  lets Node exit.
- [`setWakeHook`](#setwakehook) does nothing: the host's event loop is the
  only one.

Each block runs on its own, one after another, never two at once. In a
program whose `main` uses a [par block](/compiler/language/par/) that may
run on WebGPU, or waits on files, `main` runs suspended at times (while the
GPU or a file call works), and the event loop goes on meanwhile. A block
(a timer, a posted block, a `Url.fetch` or `WebSocket` answer) that comes
then is held, never run in the middle of what `main` is doing. It runs
when `main` reaches the end of a par block or calls `runPending`, before
`main` goes on, or when `main` returns. So a `main` that never returns gets
its blocks between its operations. The blocks run as `main` does, so a par
block in one can run on WebGPU too.

The timers use [`MonotonicClock`](/compiler/api/monotonicclock/)'s monotonic clock,
`performance.now()` here.

## RunLoop

### main

```c
static RunLoop* main(void)
```

The process's main run loop, created on first use. Make the first call from
one thread, before other threads use it.

### post

```c
void post(block work void(void))
```

Queues `work` to run on the loop's thread. Any thread may call it. Blocks run
in the order they were posted.

### run

```c
void run(void)
```

Runs posted blocks and timers on the calling thread until
[`stop`](#stop) is called.

### runPending

```c
u32 runPending(void)
```

Runs every block queued at the time of the call and returns how many ran.
It does not wait for more.

### setWakeHook

```c
void setWakeHook(block hook void(void), bool hasHook)
```

For a loop whose thread waits somewhere else, such as a UI toolkit's event
loop that calls [`runPending`](#runpending) each time round. After every
[`post`](#post), and every timer that fires, `hook` is called on the thread
that posted, outside the loop's lock. It must be safe to call from any thread
and should only wake the waiting thread. `hasHook` false removes the hook.

```c
RunLoop.main().setWakeHook(block void(void) { wakeTheEventLoop(); }, true);
```

### stop

```c
void stop(void)
```

Makes [`run`](#run) return after the block it is running. Any thread may
call it. If no `run` is in progress, the next one returns at once.

### after

```c
Timer* after(u32 ms, block work void(void))
```

Runs `work` once, `ms` milliseconds from now, on the loop's thread.

### every

```c
Timer* every(u32 ms, block work void(void))
```

Runs `work` every `ms` milliseconds, starting `ms` from now, until the timer
is cancelled. If the loop falls behind, the missed ticks are skipped, not
run back to back.

## Timer

### cancel

```c
void cancel(void)
```

Stops the timer. A tick that is already queued does not run. Any thread may
call it.

### isCancelled

```c
bool isCancelled(void)
```

Whether [`cancel`](#cancel) has been called.
