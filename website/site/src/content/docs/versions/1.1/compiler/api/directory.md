---
title: Directory
description: "A directory's entries, and the path operations a store needs: an atomic move, a durable directory, and removal. A complete method reference."
slug: versions/1.1/compiler/api/directory
banner:
  content: 'This is the documentation for xc 1.1. <a href="/compiler/">The current documentation</a> describes the newest version.'
pagefind: false
---

`Directory` lists a directory and moves, removes and syncs the files in it.

```c
#import "Directory.xc"
```

## Overview

```c
Array* es = Directory.list(String.withCString("Resources"));
DirEntry* e = (DirEntry*)es.get(0);     // e.name, e.kind

// a file replaced so that a crash leaves the old one or the new one
f.writeAt((u64)0, bytes, n);            // f: a FileHandle on "db.tmp"
f.sync();
Directory.move(String.withCString("db.tmp"), String.withCString("db"));
Directory.sync(String.withCString("."));
```

A directory is made with [`Files.createDirectory`](/versions/1.1/compiler/api/files/), and
a file is read and written at offsets through
[`FileHandle`](/versions/1.1/compiler/api/filehandle/).

:::note[Availability]
**arm64** (macOS, iOS, Linux, Android), **x86_64**, **win64** and **wasm32**.
On wasm32 the directories are the browser's Origin Private File System, and
under Node the working directory's; there a file held open cannot be moved, a
move over a file already there removes it first where the browser's own move
will not replace it (so that replacement is not atomic), and `sync` does
nothing. Elsewhere `list` answers `0`.
:::

## Methods

### list

```c
static Array* list(String* path)
```

The entries of the directory at `path`, each a `DirEntry` with its `name` and
`kind`: `DIR_FILE`, `DIR_DIRECTORY`, `DIR_LINK` (a symbolic link or reparse
point, never followed) or `DIR_OTHER` (a device, a socket, or a file system
that does not say). `.` and `..` are left out. `0` when the directory cannot be
read.

### move

```c
static bool move(String* from, String* to)
```

Moves `from` to `to` on the same volume. A file at `to` is replaced; a
directory there must be empty or absent. The replacement is atomic: whoever
opens `to` gets the old file or the new one, never neither. `Directory.sync`
on the parent then makes the move itself durable.

### sync

```c
static bool sync(String* path)
```

Makes the entries of the directory at `path` durable: a file created, moved
or removed in it survives a crash once this returns. On Windows a move already
is durable, so this only checks that there is a directory.

### remove

```c
static bool remove(String* path)
```

Removes `path`: a file, a link (not what it names), or a directory and
everything under it. True when nothing is left there.
