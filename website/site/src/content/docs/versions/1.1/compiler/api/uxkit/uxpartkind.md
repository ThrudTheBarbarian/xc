---
title: UXPartKind
description: "A kind of live part: its MIME type, its name, its version and how to make its view from its source; UXParts registers the kinds."
slug: versions/1.1/compiler/api/uxkit/uxpartkind
banner:
  content: 'This is the documentation for xc 1.1. <a href="/compiler/">The current documentation</a> describes the newest version.'
pagefind: false
---

`UXPartKind` is what an application implements for each kind of live part it
knows, such as a spreadsheet or a molecule viewer. A kind says its MIME type and
name, makes a view of a part from the part's source, and optionally says how to
save, picture, describe and size it. Registered with `UXParts.add`, it is used
by every [`UXDoc`](/versions/1.1/compiler/api/uxkit/uxdoc/) and
[`UXDocView`](/versions/1.1/compiler/api/uxkit/uxdocview/) in the application.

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

### Ports

A part can declare ports, so that parts feed each other: an *export* is a value
the part offers, and an *import* is a value it takes. Each is a
[`UXPartPort`](/versions/1.1/compiler/api/uxkit/uxpartport/) with an id, a type (a union such
as `series|vector` is allowed), a mode for an import (`required`, `optional` or
`variadic`) and a label. UXKit only carries ports and values. What a type means,
the values themselves (any `Object` the application chooses) and how values flow
from one part to another are the application's business.

The standard way to declare ports is a line each in the part's source:

```
export totals table A1:C6 "Monthly spending"
import series_1 series|vector required "Revenue"
import next series|vector variadic "Add series"
```

`UXParts.standardPorts` reads those lines, and `UXParts.withStandardPorts`
writes new ones in. A kind whose language declares its ports some other way
answers `partPorts` and `partSourceWithPorts` itself.

### Containers

A container is a part that arranges other parts: a tab view showing one at a
time, or later parts side by side or in a grid. A kind is a container when it
answers both [`partChildren`](#partchildren), the content ids of the parts it
holds in its order, and [`partPlaceChildren`](#partplacechildren), which places
their views.

The document itself stays linear. The parts a container holds stay in the
[`UXDoc`](/versions/1.1/compiler/api/uxkit/uxdoc/) as blocks of their own, after the
container, so the HTML, the MIME parts, their pictures and any reader without
the container's kind still have them one after another. A
[`UXDocView`](/versions/1.1/compiler/api/uxkit/uxdocview/) takes them out of its flow and
moves their views into the container's view, which places them and hides the
ones it does not show.

- A part is held by the first container in the document that names it.
- A container is never held: one named as a child stays in the flow and holds
  its own (nesting is refused).
- Only parts are children. A text block or a plain image has no content id to
  name, and a content id that names nothing, or a part named twice, is passed
  over.

## Topics

[partType](#parttype) · [partName](#partname) · [makePartView](#makepartview) · [partSource](#partsource) · [partPreview](#partpreview) · [newPartSource](#newpartsource) · [partText](#parttext) · [partHeight](#partheight) · [partVersion](#partversion) · [partReads](#partreads) · [partIcon](#particon) · [partIconImage](#particonimage) · [partSummary](#partsummary) · [partGrammar](#partgrammar) · [partGrammarURL](#partgrammarurl) · [partPorts](#partports) · [partOutput](#partoutput) · [partInput](#partinput) · [partSourceWithPorts](#partsourcewithports) · [partChildren](#partchildren) · [partPlaceChildren](#partplacechildren) · [partRevealChild](#partrevealchild) · [partFind](#partfind) · [partFindShow](#partfindshow) · [partFindClear](#partfindclear) · [partSourceWithChildren](#partsourcewithchildren) · [add](#add) · [kindFor](#kindfor) · [count](#count) · [kindAt](#kindat) · [entries](#entries) · [baseType](#basetype) · [param](#param) · [major](#major) · [minor](#minor) · [versionOf](#versionof) · [kindReads](#kindreads) · [grammarOf](#grammarof) · [portsOf](#portsof) · [outputOf](#outputof) · [inputTo](#inputto) · [sourceWithPorts](#sourcewithports) · [standardPorts](#standardports) · [withStandardPorts](#withstandardports)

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
[`takesTabKey`](/versions/1.1/compiler/api/uxkit/uxresponder/#takestabkey) when Tab is its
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
[`UXDocView.partWantsHeight`](/versions/1.1/compiler/api/uxkit/uxdocview/#partwantsheight).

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

The kind's icon as a [`UXIcon`](/versions/1.1/compiler/api/uxkit/uxicon/) name (`"chart"`),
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

### partGrammar

```c
optional u8* partGrammar(void);
```

The part's language and its version, such as `"e3plot 1.0"`. Without it, none.

### partGrammarURL

```c
optional u8* partGrammarURL(void);
```

Where the language's grammar is published: a URL. Without it, none.

### partPorts

```c
optional Array<UXPartPort>* partPorts(Data* source);
```

The ports a source declares. Without it, the source's standard `export` and
`import` lines ([`standardPorts`](#standardports)).

### partOutput

```c
optional Object* partOutput(UXView* v, u8* port);
```

The current value of the output port `port`, taken from the part's view: any
object the application uses for its values, which UXKit does not look into.
Null when there is no value yet.

### partInput

```c
optional void partInput(UXView* v, u8* port, Object* value);
```

A wired value arriving at the input port `port` of the part's view; null when
the wire has been removed.

### partSourceWithPorts

```c
optional Data* partSourceWithPorts(Data* source, Array<UXPartPort>* added);
```

The source with the `added` ports declared in it, as when a user drags a wire
from a range of cells and the sheet gains `export out_2 table A1:C6`. Without
it, the ports' standard lines are written in
([`withStandardPorts`](#withstandardports)).

### partChildren

```c
optional Array<String>* partChildren(Data* source);
```

The content ids of the parts a container holds, in its order (a tab view's
tabs), from its source. `cid:` and angle brackets are allowed. Null, or no
method: not a container. See [Containers](#containers).

### partPlaceChildren

```c
optional i32 partPlaceChildren(UXView* container, Array<UXView>* children, i32 width);
```

The container's view is given its children's views, in `partChildren`'s order.
Each is already in the container's view, as big as it asks to be at `width`
(its frame 0,0 in the container's coordinates). The kind places them and hides
the ones it does not show, and returns the container's height at `width`
(0: as [`partHeight`](#partheight) says). Called on every layout of the
document.

### partRevealChild

```c
optional void partRevealChild(UXView* container, i32 index);
```

The child at `index` (in `partChildren`'s order) is to be shown, because the
keyboard or the selection is going to it: a tab view switches to that tab.

### partFind

```c
optional i32 partFind(UXView* v, u8* text, bool matchCase);
```

Finding text inside the part, for a find over the document
([`UXDocView`](/versions/1.1/compiler/api/uxkit/uxdocview/) as a
[`UXFindable`](/versions/1.1/compiler/api/uxkit/uxfindable/)): every match of `text` in the
part's view `v` highlighted, and how many there are. A part whose kind lacks it
is passed over.

### partFindShow

```c
optional void partFindShow(UXView* v, i32 index);
```

Makes match `index` (from 0) current: shown, and scrolled to inside the part.

### partFindClear

```c
optional void partFindClear(UXView* v);
```

Takes the part's find highlights away.

### partSourceWithChildren

```c
optional Data* partSourceWithChildren(Data* source, Array<String>* cids);
```

The source holding the children `cids` instead, when a part is moved into or
out of the container
([`UXDocView.movePartIntoContainer`](/versions/1.1/compiler/api/uxkit/uxdocview/#movepartintocontainer)).
Without it, the container's children can't be edited.

A container's picture for other mail apps comes from
[`partPreview`](#partpreview) as for any part; without it, the container's
view is drawn as it is, with its shown child in it. A tab view that sends its
first tab answers `partPreview` by showing that tab while it draws.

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

### grammarOf

```c
static String* grammarOf(UXPartKind* k)
static String* grammarURLOf(UXPartKind* k)
```

`UXParts.grammarOf` and `grammarURLOf`: the kind's `partGrammar` and
`partGrammarURL`, or null.

### portsOf

```c
static Array<UXPartPort>* portsOf(UXPartKind* k, Data* source)
```

`UXParts.portsOf`: the ports a source of this kind declares, from the kind's
`partPorts`, else from the source's standard lines.
[`UXDocPart.ports`](/versions/1.1/compiler/api/uxkit/uxdocpart/#ports) does this for a part
in a document.

### outputOf

```c
static Object* outputOf(UXPartKind* k, UXView* v, u8* port)
```

`UXParts.outputOf`: an output port's value from the kind's `partOutput`, or
null.

### inputTo

```c
static bool inputTo(UXPartKind* k, UXView* v, u8* port, Object* value)
```

`UXParts.inputTo`: gives a value to an input port through the kind's
`partInput`. Returns false when the kind takes no inputs.

### sourceWithPorts

```c
static Data* sourceWithPorts(UXPartKind* k, Data* source, Array<UXPartPort>* added)
```

`UXParts.sourceWithPorts`: the source with ports added, by the kind's
`partSourceWithPorts`, else by their standard lines.

### standardPorts

```c
static Array<UXPartPort>* standardPorts(Data* source)
```

`UXParts.standardPorts`: the ports declared by the standard lines in a source,
in order. Each line is one of these, with leading blanks allowed:

```
export <id> <type> <binding> ["label"]
import <id> <type> <mode> ["label"]
```

A label is quoted, with `\"` and `\\` escaped inside it. Lines missing a
field are not ports, and neither are other lines.

### withStandardPorts

```c
static Data* withStandardPorts(Data* source, Array<UXPartPort>* added)
```

`UXParts.withStandardPorts`: the source with a standard line for each added
port, put after the last port line (else at the end), each on a line of its own.
A port whose id the source already declares is left out, and every other byte of
the source is kept as it was.
