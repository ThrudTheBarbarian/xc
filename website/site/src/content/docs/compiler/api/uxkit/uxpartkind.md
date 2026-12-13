---
title: UXPartKind
description: "A kind of live part: its MIME type, its name, its version and how to make its view from its source; UXParts registers the kinds."
---

`UXPartKind` is what an application implements for each kind of live part it
knows, such as a spreadsheet or a molecule viewer. A kind says its MIME type and
name, makes a view of a part from the part's source, and optionally says how to
save, picture, describe and size it. Registered with `UXParts.add`, it is used
by every [`UXDoc`](/compiler/api/uxkit/uxdoc/) and
[`UXDocView`](/compiler/api/uxkit/uxdocview/) in the application.

```c
#import "UXParts.xc"
```

## Overview

```c
class CellsKind : Object<UXPartKind>
    {
    u8* partType(void)
        {
        return (u8*)"application/vnd.e3.cells";
        }
    u8* partName(void)
        {
        return (u8*)"Spreadsheet";
        }
    UXView* makePartView(Data* source, bool editable)
        {
        return CellsView.withSource(source, editable);
        }
    Data* partSource(UXView* v)
        {
        return ((CellsView*)v).save();            // what the user edited
        }
    u8* partVersion(void)
        {
        return (u8*)"1.2";
        }
    }

UXParts.add((UXPartKind*)new CellsKind());        // once, at start
```

The strings a kind returns (`partType`, `partName`, `partVersion`, `partIcon`,
`partSummary`) must outlive
the call: a literal, or a `String` the kind keeps in a field. The `cString()` of
a `String` made inside the method is freed when the method returns.

### Versions

A part's version is `major.minor`, carried as a parameter of its type
(`application/vnd.e3.cells; version=1.2`). A kind says the version it writes
(`partVersion`, `1.0` without it) and which versions it reads (`partReads`,
without it the same major as the one it writes). So a kind that writes 1.2 reads
1.0 to 1.9: a newer minor version only adds things, which the kind ignores and
keeps. A part whose version its kind does not read is never given a view; it
shows its picture, and its source is sent on as it came.

## Topics

[partType](#parttype) · [partName](#partname) · [makePartView](#makepartview) · [partSource](#partsource) · [partPreview](#partpreview) · [newPartSource](#newpartsource) · [partText](#parttext) · [partHeight](#partheight) · [partVersion](#partversion) · [partReads](#partreads) · [partIcon](#particon) · [partIconImage](#particonimage) · [partSummary](#partsummary) · [add](#add) · [kindFor](#kindfor) · [count](#count) · [kindAt](#kindat) · [entries](#entries) · [baseType](#basetype) · [param](#param) · [major](#major) · [minor](#minor) · [versionOf](#versionof) · [kindReads](#kindreads)

### partType

```c
u8* partType(void);
```

The kind's MIME type, such as `"application/vnd.e3.cells"`, without parameters.

### partName

```c
u8* partName(void);
```

The kind's name, such as `"Spreadsheet"`: a part's `alt` text in the HTML, and
the word for it in an Insert menu.

### makePartView

```c
UXView* makePartView(Data* source, bool editable);
```

A view of a part made from its source: a viewer, or an editor when `editable` is
true. A view that takes the keyboard returns true from
`acceptsFirstResponder`, and from
[`takesTabKey`](/compiler/api/uxkit/uxresponder/#takestabkey) when Tab is its
own.

### partSource

```c
optional Data* partSource(UXView* v);
```

The source as the view holds it now, after the user's edits. Without it, the
source the view was made with is sent.

### partPreview

```c
optional UXImage* partPreview(UXView* v, i32 w, i32 h);
```

The part's picture at `w` by `h`, which other mail apps show. Without it, the
picture is the view as its window shows it.

### newPartSource

```c
optional Data* newPartSource(void);
```

The source of a new part, inserted by the user. Without it, a new part's source
is empty.

### partText

```c
optional String* partText(Data* source);
```

The part as words, for the message's `text/plain` alternative and for copying.
Without it, the source when it is text, else the part's name in brackets.

### partHeight

```c
optional i32 partHeight(Data* source, i32 width);
```

How tall a part is at a given width. Without it, two thirds of the width. A
live view can also ask for a height of its own with
[`UXDocView.partWantsHeight`](/compiler/api/uxkit/uxdocview/#partwantsheight).

### partVersion

```c
optional u8* partVersion(void);
```

The version this kind writes, `"major.minor"`. Without it, `"1.0"`.

### partReads

```c
optional bool partReads(u8* v);
```

Whether this kind reads a part of version `v`. Without it, it reads every
version with the same major as `partVersion`.

### partIcon

```c
optional u8* partIcon(void);
```

The kind's icon as a [`UXIcon`](/compiler/api/uxkit/uxicon/) name (`"chart"`),
for a toolbar button or a menu item that inserts it. Without it, or
`partIconImage`, the toolbar or menu shows the kind's name.

### partIconImage

```c
optional UXImage* partIconImage(void);
```

The kind's icon as a picture of its own, when no `UXIcon` name fits. An app
that shows icons prefers it to `partIcon` when the kind gives both.

### partSummary

```c
optional u8* partSummary(void);
```

One line saying what inserting the part does (`"Insert a plot"`), for a menu
item's tooltip or a "More…" menu. Without it, none.

### add

```c
static void add(UXPartKind* k)
```

`UXParts.add` registers a kind for the application. Call it once for each
kind, at start, before reading a document.

### kindFor

```c
static UXPartKind* kindFor(u8* type)
```

`UXParts.kindFor` returns the kind registered for a MIME type (its parameters
ignored), or null.

### count

```c
static u32 count(void)
```

`UXParts.count`: the number of kinds registered, for an Insert menu.

### kindAt

```c
static UXPartKind* kindAt(u32 i)
```

`UXParts.kindAt`: the `i`th kind registered.

### entries

```c
static Array<UXPartEntry>* entries(void)
```

`UXParts.entries`: every registered kind, in the order added, as a toolbar or a
"More…" menu offers them. Each `UXPartEntry` has the `kind`, its `type` and
`name`, its `icon` name (empty when it gives none), its `image` (null when
none) and its `summary` (empty when none). `UXParts.iconOf`, `iconImageOf` and
`summaryOf` give the same for one kind.

```c
Array<UXPartEntry>* kinds = UXParts.entries();
for (u32 i = (u32)0; i < kinds.count(); i = i + (u32)1)
    {
    UXPartEntry* e = (UXPartEntry*)kinds.get(i);
    more.addItem(e.name.cString(), &self.insertKind); // the i-th item inserts the i-th kind
    }
```

### baseType

```c
static String* baseType(u8* t)
```

`UXParts.baseType`: a type without its parameters, in lower case:
`"application/vnd.e3.sheet; version=1.2"` gives `"application/vnd.e3.sheet"`.

### param

```c
static String* param(u8* t, u8* name)
```

`UXParts.param`: a parameter's value in a type, unquoted, or null.

### major

```c
static i32 major(u8* v)
```

`UXParts.major`: the major number of a version, 1 for `"1.2"`.

### minor

```c
static i32 minor(u8* v)
```

`UXParts.minor`: the minor number of a version, 2 for `"1.2"`; 0 when it has
none.

### versionOf

```c
static String* versionOf(UXPartKind* k)
```

`UXParts.versionOf`: the version a kind writes, `"1.0"` when it does not say.

### kindReads

```c
static bool kindReads(UXPartKind* k, u8* v)
```

`UXParts.kindReads`: whether a kind reads version `v`, by its `partReads`, else
by the same major as the version it writes.
