---
title: UXPartBundle
description: "Kinds of part from signed bundles: load a bundle that provides UXPartPlugin and register it like any other kind."
slug: versions/1.1/compiler/api/uxkit/uxpartbundle
banner:
  content: 'This is the documentation for xc 1.1. <a href="/compiler/">The current documentation</a> describes the newest version.'
pagefind: false
---

`UXPartBundle` loads a kind of part from a signed bundle, which may come from a
third party. A bundle that provides the `UXPartPlugin` protocol is loaded with
[`Plugin`](/versions/1.1/compiler/api/plugin/), checked, and returned as a
[`UXPartKind`](/versions/1.1/compiler/api/uxkit/uxpartkind/) that the application registers
with `UXParts.add`.

```c
#import "UXPartBundle.xc"
```

## Overview

```c
bool ask(String* name, String* publisher, String* domain, String* keyId)
    {
    return ... the user trusts this publisher ...;
    }

UXPartKind* k = UXPartBundle.load(String.withCString("/path/to/dots"), &ask);
if (k == (UXPartKind*)0)
    Stdio.printf("%s\n", UXPartBundle.lastError().cString());
else
    UXParts.add(k);
```

`Plugin` checks the bundle's signature, whether its publisher is trusted (asking
`ask` the first time), its build for this platform and the hashes of its files.
`UXPartBundle` then checks, from the bundle's signed manifest and before calling
anything in it, that the bundle provides `UXPartPlugin` at a major version this
UXKit reads. A bundle built for a newer major is refused with a message saying
so. Each bundle's kind calls the bundle through a handle of its own, so the
kinds of several bundles can be loaded and used together.

On the web, where loading is asynchronous, use
[`loadAsync`](#loadasync). It works on every target, and natively it calls back
at once.

### Writing a bundle

A bundle imports only `UXPartPlugin.xc`, which imports nothing, so a bundle
needs no UXKit of its own. Calls cross the plugin boundary as plain values and
buffers: the bundle is given its source as bytes, writes its words into the
host's buffers, and draws its picture into an RGBA buffer that the host shows in
the part's view. Every pointer is followed by its count.

```c
#import "UXPartPlugin.xc"
class DotsKind : Object <UXPartPlugin>
    {
    static u32 info(u32 what, u8* out, u32 cap) { ... UX_PLUGIN_TYPE, UX_PLUGIN_NAME, ... }
    static u32 render(u32 view, i32 w, i32 h, u8* rgba, u32 n) { ... }
    ...
    }
```

```sh
xcc --bundle dots --bundle-key dots.key -o dots.dylib dots.xc
```

Each method that fills a buffer returns the length it needed. When that is
more than `cap`, the host calls again with a buffer big enough; 0 means there is
nothing. A part's view is a number that the host hands out (`view`). The bundle
keeps whatever state it needs for each view under that number, and forgets it on
`close`. Output values arrive in the application as `Data`. An input value
given as `Data` or `String` goes across as its bytes.

| Method | What it does |
|---|---|
| `info(what, out, cap)` | `UX_PLUGIN_TYPE` and `UX_PLUGIN_NAME` (both required), `_VERSION`, `_GRAMMAR`, `_GRAMMAR_URL`, `_ICON`, `_SUMMARY` |
| `newSource(out, cap)` | A new part's source |
| `height(src, n, width)` | The height at a width; 0 means two thirds of the width |
| `open(view, src, n)` / `close(view)` | A view now shows `src`, or is gone |
| `render(view, w, h, rgba, n)` | Draws the view; 0 means nothing was drawn |
| `text(src, n, out, cap)` | The part as words; 0 means its source, if that is text |
| `ports(src, n, out, cap)` | Its ports as standard lines; 0 means the host reads `src`'s own lines |
| `output(view, port, pn, out, cap)` | An output port's value |
| `input(view, port, pn, value, n)` | A value wired to an input port |

## Topics

[load](#load) · [loadAsync](#loadasync) · [loadAsyncThen](#loadasyncthen) · [lastError](#lasterror) · [versionMajor](#versionmajor)

### load

```c
static UXPartKind* load(String* path, PluginConsent_t* consent)
```

`UXPartBundle.load`: the bundle at `path` (a directory, or a URL) as a kind of
part, or null when it is refused.

### loadAsync

```c
static void loadAsync(String* where, PluginConsent_t* consent, UXPartBundleDone_t* done)
```

`UXPartBundle.loadAsync`: the same, calling `done(kind, null)` once the bundle
is loaded or `done(null, why)` if it is refused. Natively `done` is called at
once; on the web, after the bundle is fetched and checked. Any number of loads
can be in flight, and each `done` gets its own load's result.

### loadAsyncThen

```c
static void loadAsyncThen(String* where, PluginConsent_t* consent, block done void(UXPartKind*, String*))
```

`UXPartBundle.loadAsyncThen`: the same, with a block for `done`, so the caller
can keep what it needs with each load:

```c
UXPartBundle.loadAsyncThen(url, &ask, block void(UXPartKind* k, String* why) {
    if (k != (UXPartKind*)0) UXParts.add(k);
    });
```

### lastError

```c
static String* lastError(void)
```

`UXPartBundle.lastError`: why the last load was refused.

### versionMajor

```c
static u32 versionMajor(void)
static u32 versionMinor(void)
```

`UXPartBundle.versionMajor` and `versionMinor`: the version of `UXPartPlugin`
that this UXKit reads. It reads bundles built for the same major, whatever their
minor.
