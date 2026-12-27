---
title: UXFileIO
description: "Read a whole file, or write one atomically: what a document-based app needs to open and save, on every native target."
---

`UXFileIO` reads a whole file into a [`Data`](/compiler/api/data/)
and writes one back:

```c
Data* bytes = UXFileIO.read(path);          // null if it cannot be read
bool ok = UXFileIO.write(path, bytes);        // false if it did not happen
```

It is libc's stdio underneath, which every native target has: macOS,
Linux, Windows, iOS and Android inside their sandboxes, and GEM through its
own libc. The standard library's `Files.xc` exists only on the host
architectures, so a document app built on it could not save on a device or
on GEM. `UXFileIO` can.

## Saving is atomic

`write` puts the bytes in `path` + `.uxtmp` first. It renames that over the
original only when every byte is written and the file is closed.

A full disk, a missing folder or a failed write therefore leaves the
previous document exactly as it was, instead of truncating it. The temporary
file is removed on failure.

:::note[Windows]
Windows' `rename` will not replace an existing file, so there the original
is removed first. That still happens only after the new bytes are safely on
disk.
:::

## The web

A browser has no file system, so on a page UXKit keeps one: a store of
files by path, held where the app runs. `write` puts the file in the store
and hands it to the browser as a download, so saving a document downloads
it. `read` reads from the store, which is where a file the user opens with
[`UXOpenPanel`](/compiler/api/uxkit/uxopenpanel/) is put. Nothing in the
store outlives the page.

Under node, which runs the wasm32 tests, the same calls read and write real
files.

## The phones

On iOS and Android, [`UXSavePanel`](/compiler/api/uxkit/uxsavepanel/) asks
where a document goes before anything is written, and hands back a staging
path in the app's own space. A `write` to that path is written as above, then
copied on to the chosen document.

The copy goes a piece at a time, so a file of several gigabytes is never
held in memory. A write that fails halfway, because the disk is full or the
provider has gone, fails the save. After the copy, the chosen document is
read back and compared with the app's file, byte for byte. So `write`
returns true only once the chosen document has been read back whole.

An app that removes its own copy after saving can also ask again, later,
with [`verifySaved`](#verifysaved).

## Topics

### read

```c
static Data* read(u8* path)
```

The whole file, or null if it does not exist or cannot be read. An empty
file reads as an empty `Data`, not as null.

### write

```c
static bool write(u8* path, Data* d)
```

Writes `d` to `path`, replacing it only if every byte made it to disk.

### verifySaved

```c
static bool verifySaved(u8* path)
```

Whether the document a save went to holds exactly the bytes at `path`. On a
phone, for a path a save panel gave back, the chosen document is read back
again and compared, a piece at a time. Elsewhere the path is the document,
so this is whether the file is there.

### exists

```c
static bool exists(u8* path)
```

Whether there is a file at `path` that can be opened for reading.

## See also

- [`UXSavePanel`](/compiler/api/uxkit/uxsavepanel/) and
  [`UXOpenPanel`](/compiler/api/uxkit/uxopenpanel/), for asking the user
  which file
