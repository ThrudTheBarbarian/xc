---
title: FileHandle
description: "An open file read and written at offsets, with a durable sync: the file layer a log or a key-value store is built on. A complete method reference."
slug: versions/1.1/compiler/api/filehandle
banner:
  content: 'This is the documentation for xc 1.1. <a href="/compiler/">The current documentation</a> describes the newest version.'
pagefind: false
---

`FileHandle` is an open file, read and written at offsets.

```c
#import "FileHandle.xc"
```

## Overview

```c
FileHandle* f = FileHandle.open(path, FILE_READ | FILE_WRITE | FILE_CREATE);
if (f == 0) { /* FileHandle.openError() says why */ }
f.writeAt((u64)0, bytes, n);
f.sync();                               // on the disk when this returns
i64 got = f.readAt((u64)4096, buf, (u32)512);
f.close();
```

There is no shared cursor: every read and write names its offset, so several
readers can use one handle. Each handle owns its descriptor, so as many can be
open as the operating system allows. `sync()` returns once the data and the
file's size are on the disk itself, not in the drive's cache. The operations
on paths that a store needs, an atomic rename, a durable directory and
removal, are on [`Directory`](/versions/1.1/compiler/api/directory/); a directory is made
with [`Files.createDirectory`](/versions/1.1/compiler/api/files/).

[`Files`](/versions/1.1/compiler/api/files/) reads and writes whole files in one call.

:::note[Availability]
**arm64** (macOS, iOS, Linux, Android), **x86_64**, **win64** and **wasm32**.
On wasm32 the files are the browser's Origin Private File System, opened from
a worker (the page's own thread, which cannot block, gets `FILE_ERR_ACCESS`),
and under Node the working directory's. In a browser one writer holds a file at a time,
across tabs too (another gets `FILE_ERR_BUSY`), two handles on one path in one
program share it, and `sync()` is OPFS's flush. The Atari ST, xt6502 and arm9
have no `FileHandle`.
:::

## Modes and errors

`open` takes `FILE_READ`, `FILE_WRITE` or both, with:

| Flag | Meaning |
|---|---|
| `FILE_CREATE` | make the file if it is missing |
| `FILE_EXCLUSIVE` | with `FILE_CREATE`, only a file that is missing |
| `FILE_TRUNCATE` | empty the file |

`error()` gives why the last call failed, the same on every target:
`FILE_ERR_NONE`, `FILE_ERR_NOT_FOUND`, `FILE_ERR_EXISTS`, `FILE_ERR_BUSY`,
`FILE_ERR_NO_SPACE`, `FILE_ERR_ACCESS`, `FILE_ERR_INVALID` or
`FILE_ERR_OTHER`.

## Methods

### open

```c
static FileHandle* open(String* path, u32 mode)
```

The file at `path`, opened as `mode` says. `0` when it cannot be opened;
`FileHandle.openError()` then says why.

### openError

```c
static u32 openError(void)
```

The `FILE_ERR_` code of the last `open` that returned `0`.

### isOpen

```c
bool isOpen(void)
```

Whether the handle is still open.

### readAt

```c
i64 readAt(u64 offset, u8* buf, u32 n)
```

Up to `n` bytes from `offset` into `buf`: the count read, 0 at the end of the
file, -1 on an error.

### writeAt

```c
i64 writeAt(u64 offset, u8* buf, u32 n)
```

All `n` bytes of `buf` at `offset`, the file growing to take them: `n`, or -1
on an error. A short write is carried on until all of it is written.

### readDataAt

```c
Data* readDataAt(u64 offset, u32 n)
```

Up to `n` bytes from `offset` as a `Data`: shorter at the end of the file,
empty past it, `0` on an error.

### writeDataAt

```c
bool writeDataAt(u64 offset, Data* data)
```

All of `data` at `offset`; true when every byte was written.

### length

```c
i64 length(void)
```

The file's length in bytes, -1 on an error.

### truncate

```c
bool truncate(u64 length)
```

The file cut to `length` bytes, or extended with zeros to it.

### sync

```c
bool sync(void)
```

Returns once what was written, and the file's size, are on the disk.

### error

```c
u32 error(void)
```

Why the last call failed, as a `FILE_ERR_` code.

### lastError

```c
i32 lastError(void)
```

The operating system's own error number for the last call that failed
(`errno`, or `GetLastError` on Windows; on wasm32 the `FILE_ERR_` code
itself), 0 when none has.

### close

```c
void close(void)
```

Closes the file; closing it again does nothing. A handle is also closed when
it is freed.
