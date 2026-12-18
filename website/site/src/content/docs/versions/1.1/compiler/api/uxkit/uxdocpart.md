---
title: UXDocPart
description: "One live part of a UXDoc: its content id, type and version, its source and picture, its box and its live view."
slug: versions/1.1/compiler/api/uxkit/uxdocpart
banner:
  content: 'This is the documentation for xc 1.1. <a href="/compiler/">The current documentation</a> describes the newest version.'
pagefind: false
---

`UXDocPart` is one part of a [`UXDoc`](/versions/1.1/compiler/api/uxkit/uxdoc/): what the
message carries for it and the live view made of it.
`doc.blockAt(i).part` is the part of a part block, and
[`UXDocView`](/versions/1.1/compiler/api/uxkit/uxdocview/)'s delegate is handed one in
`docPartDidChange`.

```c
#import "UXParts.xc"
```

| Field | Holds |
|---|---|
| `cid` | Its content id, without `cid:`, such as `"p1.3f2a@e3"` |
| `type` | Its MIME type, without parameters |
| `version` | Its version, `"major.minor"`: what it was sent as, or its kind's for a new part |
| `name` | Its `alt` text: its kind's name, or what the message said |
| `source` | Its source, as it came or as it was made |
| `preview` | Its picture, PNG |
| `width`, `height` | Its box |
| `view` | Its live view, made by its kind; null until then, or when no kind reads it |

## Topics

[kind](#kind) · [readable](#readable) · [currentSource](#currentsource) · [writtenVersion](#writtenversion) · [fullType](#fulltype) · [previewCid](#previewcid) · [ports](#ports)

### kind

```c
UXPartKind* kind(void)
```

The [kind](/versions/1.1/compiler/api/uxkit/uxpartkind/) registered for its type, or null.

### readable

```c
bool readable(void)
```

Whether a kind here reads it, so that a live view may be made of it.

### currentSource

```c
Data* currentSource(void)
```

Its source as it is now: its kind's `partSource` from the live view (what the
user edited), else the source it came with.

### writtenVersion

```c
String* writtenVersion(void)
```

The version it is written as: its own, raised to its kind's when its kind has
it in hand (it read it, the same major, a higher minor).

### fullType

```c
String* fullType(void)
```

Its type as written, with its version: `"application/vnd.e3.cells; version=1.2"`.

### previewCid

```c
String* previewCid(void)
```

Its picture's content id: the one the message gave, else its own with
`.preview` before the `@`.

### ports

```c
Array<UXPartPort>* ports(void)
```

The ports the part's current source declares
([`UXPartPort`](/versions/1.1/compiler/api/uxkit/uxpartport/)), as its kind's `partPorts`
gives them, else from the source's standard `export` and `import` lines.
