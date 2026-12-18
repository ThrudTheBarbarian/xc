---
title: FdWatch
description: "Wake a run loop when a socket is ready: watch, cancel, isCancelled and fd. Level-triggered, re-armed after each call, and safe against a descriptor closed under the watch."
slug: versions/1.1/compiler/api/fdwatch
banner:
  content: 'This is the documentation for xc 1.1. <a href="/compiler/">The current documentation</a> describes the newest version.'
pagefind: false
---

An `FdWatch` posts a block to a [`RunLoop`](/versions/1.1/compiler/api/runloop/) each
time a socket is ready to read or write. A program with a user interface
can then keep its network on the main thread and wake only when there is
I/O, without polling on a timer.

```c
#import "FdWatch.xc"
```

## Overview

```c
FdWatch* w = FdWatch.watch(RunLoop.main(), sock.fd(), FD_READABLE,
                           block void(u32 ready) {
    if ((ready & FD_ERROR) != 0) { … the connection failed or closed … }
    Data* d = sock.readAvailable(4096);
    …
});
…
w.cancel();          // before sock.close()
```

One thread per process waits on every watch. When a socket is ready, its
block is posted to the watch's run loop. The watch then waits until that
block has run before it looks at the socket again. Readiness is
level-triggered: a block that leaves data unread is called again, but only
after it has returned, so a slow handler does not pile up calls.

Cancel a watch before closing its socket. The descriptor's number can be
reused straight away by the next socket the program opens. A socket closed
while it is still watched is reported once, with `FD_ERROR`, and the watch
then cancels itself.

On Windows the wait is `select`, which reports a non-blocking connect that
failed as an error. A watch for `FD_WRITABLE` on a connecting socket gets
`FD_ERROR` when the connect fails.

FdWatch is available on macOS, iOS, Linux, Android and Windows. It is not
available on wasm32, where the page's event loop does this job.

## FdWatch

### watch

```c
static FdWatch* watch(RunLoop* loop, i64 fd, u32 events, block work void(u32 ready))
```

Watches `fd` (a [`Socket`](/versions/1.1/compiler/api/socket/)'s `fd()`) for `events`:
`FD_READABLE`, `FD_WRITABLE`, or both. `work` runs on `loop`'s thread with
`ready` saying what is ready: `FD_READABLE`, `FD_WRITABLE`, and `FD_ERROR`
for an error or hang-up. Errors are always reported, whatever `events` asks
for.

### cancel

```c
void cancel(void)
```

No more calls. A call already posted but not yet run does not run. Call it
before closing the descriptor.

### isCancelled

```c
bool isCancelled(void)
```

True after `cancel`, and after a watch ends because its descriptor was
closed under it.

### fd

```c
i64 fd(void)
```

The descriptor being watched.
