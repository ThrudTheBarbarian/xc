---
title: UXPartPort
description: "A port a part declares: an output it offers or an input it takes, its type, mode and label."
slug: versions/1.1/compiler/api/uxkit/uxpartport
banner:
  content: 'This is the documentation for xc 1.1. <a href="/compiler/">The current documentation</a> describes the newest version.'
pagefind: false
---

`UXPartPort` is one port of a part: an output the part offers (an export) or an
input it takes (an import). Ports let parts in a document feed each other. A
kind gives its ports through
[`UXPartKind.partPorts`](/versions/1.1/compiler/api/uxkit/uxpartkind/#partports), or through
standard `export` and `import` lines in its source.

```c
#import "UXParts.xc"
```

## Overview

```c
Array<UXPartPort>* ps = part.ports();                 // a UXDocPart's, from its kind or its source
for (u32 i = (u32)0; i < ps.count(); i = i + (u32)1)
    {
    UXPartPort* p = ps.get(i);
    if (!p.isExport && p.takes((u8*)"series"))
        {
        ... a series may be wired to p.ident ...
        }
    }

Array<UXPartPort>* add = new Array();
add.add(UXPartPort.output((u8*)"out_2", (u8*)"table", (u8*)"A1:C6", (u8*)""));
Data* src = UXParts.sourceWithPorts(kind, part.currentSource(), add);
```

## Topics

[ident](#fields) · [isExport](#fields) · [type](#fields) · [mode](#fields) · [binding](#fields) · [label](#fields) · [output](#output) · [input](#input) · [types](#types) · [takes](#takes) · [isVariadic](#isvariadic) · [line](#line)

### Fields

```c
String* ident;   // unique within the part: [a-zA-Z_][a-zA-Z0-9_-]*
bool isExport;   // true: an output (export); false: an input (import)
String* type;    // "table", or a union "vector|series"
String* mode;    // an import's "required", "optional" or "variadic"; "" for an export
String* binding; // an export's part-specific source ("A1:C6", a variable); "" for an import
String* label;   // shown to people; "" for none
```

### output

```c
static UXPartPort* output(u8* ident, u8* type, u8* binding, u8* label)
```

A new export. A null `binding` or `label` is empty.

### input

```c
static UXPartPort* input(u8* ident, u8* type, u8* mode, u8* label)
```

A new import. A null `mode` is `"required"`, and a null `label` is empty.

### types

```c
Array<String>* types(void)
```

The types of a union, in order: `"vector|series"` gives `vector` and `series`.

### takes

```c
bool takes(u8* t)
```

Whether the port's type, or one of the types in its union, is exactly `t`. Any
coercion between types is up to the application.

### isVariadic

```c
bool isVariadic(void)
```

Whether the port is an import in `variadic` mode: one that stands for any number
of ports, made one at a time (`series_1`, `series_2`, …) as wires reach it.

### line

```c
String* line(void)
```

The port as its standard line, without the newline:
`export totals table A1:C6 "Monthly spending"`.
