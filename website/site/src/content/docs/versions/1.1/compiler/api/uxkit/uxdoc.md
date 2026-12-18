---
title: UXDoc
description: "A document of rich text with live parts, read from and written to HTML that every mail app can show."
slug: versions/1.1/compiler/api/uxkit/uxdoc
banner:
  content: 'This is the documentation for xc 1.1. <a href="/compiler/">The current documentation</a> describes the newest version.'
pagefind: false
---

`UXDoc` is a document of rich text with live parts in it: a spreadsheet, a
diagram, a rotating molecule. The text is HTML where HTML can say it, and a part
is a region the application fills with a view of its own, as a page's `<video>`
is a region a player fills. [`UXDocView`](/versions/1.1/compiler/api/uxkit/uxdocview/) shows
and edits one.

```c
#import "UXParts.xc"
```

## The HTML

In the HTML, a part is an image with two more attributes:

```html
<img src="cid:p1.preview@e3" width="480" height="240" alt="Spreadsheet"
     data-e3-part="cid:p1@e3" data-e3-type="application/vnd.e3.cells; version=1.2">
```

Any other mail app shows the picture the part had when the message was sent. An
application with a [kind](/versions/1.1/compiler/api/uxkit/uxpartkind/) registered for the
type puts the live view in the same box, made from the part's source: the MIME
part that `data-e3-part` names. An image is used because it is the one form of
embedding every mail app keeps.

Every part type carries a version, `major.minor`, as a parameter of its type, in
`data-e3-type` and in the Content-Type of its source part. A minor version only
adds things: a reader ignores what it does not know and keeps it when it edits.
A major version is a new format. A part its kind cannot read is shown as its
picture, and its source goes out as it came. Written back, a part keeps its
version, raised to its kind's when its kind has it in hand (the same major, a
higher minor).

## Overview

```c
UXParts.add((UXPartKind*)new CellsKind());           // once, at start

UXDoc* d = UXDoc.fromHTML(html, store);               // a message's text/html, its parts from store
// d.blockAt(i): text, parts (d.blockAt(i).part.view is the live view) and images

d.preparePreviews();                                  // before sending: each part's picture
String* out = d.toHTML();
Array<UXDocMimePart>* ps = d.mimeParts();
String* plain = d.plainText();
```

`store` answers `cid:` requests as an HTML view's delegate does
([`UXHTMLViewDelegate`](/versions/1.1/compiler/api/uxkit/uxhtmlview/#delegate)): it returns
each part's source and picture from the message.

A document is a list of blocks. Each block is text (`UX_DOC_TEXT`, its `text` an
`AttributedString`), a part (`UX_DOC_PART`, its `part` a
[`UXDocPart`](/versions/1.1/compiler/api/uxkit/uxdocpart/)) or an image (`UX_DOC_IMAGE`, its
`part` holding the image's bytes and media type).

### Data parts

A document can also carry data parts, which belong to the document as a whole
rather than to a block: a graph that wires its parts together, for example. A
data part is a MIME part with a content id, a type (with any parameters) and
bytes. UXKit keeps the bytes exactly as they are, never looks into them, and
names the part nowhere in the HTML. `mimeParts` lists data parts after the
others.

```c
UXDoc.addDataPartId((u8*)"graph@e3");      // once, at start: fromHTML asks the store for it
d.setDataPart((u8*)"graph@e3", (u8*)"application/vnd.e3.graph; version=1.0", bytes);
UXDocMimePart* g = d.dataPart((u8*)"graph@e3");   // null when the message had none
```

## Topics

[fromHTML](#fromhtml) · [toHTML](#tohtml) · [mimeParts](#mimeparts) · [plainText](#plaintext) · [preparePreviews](#preparepreviews) · [makeViews](#makeviews) · [insertPart](#insertpart) · [insertPartWithSource](#insertpartwithsource) · [isContainer](#iscontainer) · [childIds](#childids) · [childBlocks](#childblocks) · [containerOf](#containerof) · [blockOfCid](#blockofcid) · [setChildren](#setchildren) · [addText](#addtext) · [count](#count) · [blockAt](#blockat) · [setDataPart](#setdatapart) · [dataPart](#datapart) · [addDataPartId](#adddatapartid) · [UXDocMimePart](#uxdocmimepart)

### fromHTML

```c
static UXDoc* fromHTML(u8* html, UXHTMLViewDelegate* provider)
```

A message's HTML as a document: the text between the images as text blocks,
each part image a part, each other `cid:` image an image. The provider is asked
for each part's source and picture and each image's bytes. Remote images are
dropped, because nothing is fetched. A null `html` is an empty document.

### toHTML

```c
String* toHTML(void)
```

The document as HTML: each text block as
[`UXHTMLText`](/versions/1.1/compiler/api/uxkit/uxhtmltext/) writes it, each part and image
as its `<img>`. A part's image is given its picture's own aspect, narrowed to
the part's box when it is wider, so other mail apps do not stretch it.

### mimeParts

```c
Array<UXDocMimePart>* mimeParts(void)
```

The MIME parts the HTML names: each part's source, with its type and version,
each part's picture (`image/png`) and each image; then the document's data
parts. They go in the message beside the HTML, each under its content id, and
each with `Content-Disposition: inline` and no file name, so that other mail
apps don't list them as attachments.

### plainText

```c
String* plainText(void)
```

The document as words, for the message's `text/plain` alternative: the text,
and each part as its words (its kind's `partText`, else its source when that is
text, else its name in brackets).

### preparePreviews

```c
void preparePreviews(void)
```

Makes each part's picture from its live view: its kind's `partPreview`, else
the view drawn offscreen at its own size by
[`renderAt`](/versions/1.1/compiler/api/uxkit/uxview/#renderat), whole even when the part is
scrolled out of sight or covered, else the view as its window shows it. A part without a live view keeps the picture it
came with. Call it before `toHTML` and `mimeParts` when sending.

### makeViews

```c
void makeViews(bool editable)
```

Makes each part's live view through its kind, an editor when `editable` is
true, where a kind knows the type and reads the version. A received part's box
grows to the height its kind asks for at the box's width when that is taller.
[`UXDocView.setDoc`](/versions/1.1/compiler/api/uxkit/uxdocview/#setdoc) calls it.

### insertPart

```c
UXDocPart* insertPart(u8* type, u32 at, i32 w)
```

A new part of a registered kind at block index `at` (`count()` puts it at the
end), `w` wide, its source the kind's new one and its height what the kind
asks for at that width. It gets a fresh content id. Null when no kind has the
type. In an editor, use
[`UXDocView.insertPartAtCaret`](/versions/1.1/compiler/api/uxkit/uxdocview/#insertpartatcaret).

### insertPartWithSource

```c
UXDocPart* insertPartWithSource(u8* type, Data* source, u32 at, i32 w)
```

The same as [`insertPart`](#insertpart), with `source` (copied) in place of the
kind's new one: a part saved earlier, or one pasted or dragged from another
document. Its height is what the kind asks for with that source. It still gets
a fresh content id, so a caller that keeps references to parts (wires between
them, say) reads the new `cid` from the result and rewrites them. A null
`source` gives the kind's new one. In an editor, use
[`UXDocView.insertPartAtCaretWithSource`](/versions/1.1/compiler/api/uxkit/uxdocview/#insertpartatcaretwithsource).

### isContainer

```c
bool isContainer(u32 i)
```

Whether the part at block `i` is a container: its kind here reads it, answers
[`partChildren` and `partPlaceChildren`](/versions/1.1/compiler/api/uxkit/uxpartkind/#containers),
and its source names a list (perhaps empty).

### childIds

```c
Array<String>* childIds(u32 i)
```

The content ids the container at block `i` names, bare (no `cid:`, no angle
brackets), each once, in its order. Null when block `i` is no container.

### childBlocks

```c
Array<Number>* childBlocks(u32 c)
```

The blocks the container at block `c` holds, in its order: each a part it names
that exists, is no container, and no earlier container holds. Null when block
`c` is no container.

### containerOf

```c
i32 containerOf(u32 i)
```

The block of the container holding the part at block `i`, or -1 when the block
is in the flow: a text block, an image, a container, or a part no container
names.

### blockOfCid

```c
i32 blockOfCid(u8* cid)
```

The block of the part with content id `cid` (`cid:` and angle brackets
allowed), or -1.

### setChildren

```c
bool setChildren(u32 c, Array<String>* cids)
```

Gives the container at block `c` these children: its kind rewrites its source
([`partSourceWithChildren`](/versions/1.1/compiler/api/uxkit/uxpartkind/#partsourcewithchildren)).
The view made from the old source is dropped. False when block `c` is no
container or its kind can't rewrite its children. In an editor, use
[`UXDocView.movePartIntoContainer`](/versions/1.1/compiler/api/uxkit/uxdocview/#movepartintocontainer),
which also moves the block and records the change for undo.

### addText

```c
void addText(AttributedString* as)
```

Adds a text block at the end.

### count

```c
u32 count(void)
```

The number of blocks.

### blockAt

```c
UXDocBlock* blockAt(u32 i)
```

Block `i`: its `kind` (`UX_DOC_TEXT`, `UX_DOC_PART` or `UX_DOC_IMAGE`), its
`text` for a text block, its `part` for a part or image.

### setDataPart

```c
void setDataPart(u8* cid, u8* type, Data* bytes)
```

Sets the data part with content id `cid`, or replaces it; null `bytes` removes
it. `cid` may be written as `graph@e3`, `<graph@e3>` or `cid:graph@e3`. `type`
is the full Content-Type, parameters included.

### dataPart

```c
UXDocMimePart* dataPart(u8* cid)
```

The data part with content id `cid`, or null.

### addDataPartId

```c
static void addDataPartId(u8* cid)
```

`UXDoc.addDataPartId` names a data part that the application knows about. No
image in the HTML names a data part, so `fromHTML` asks the store for each named
id and keeps those it finds, with the type and bytes the store gives. Call it
once at start, for each id.

### UXDocMimePart

```c
static UXDocMimePart* make(String* cid, String* type, Data* bytes)
```

One MIME part of a message: its content id (without `cid:`), its media type and
its bytes, as `cid`, `type` and `bytes`. `dataPart` is true for a document's
data part. `inlineDisposition` is always true, and `filename` is always null:
write the part with `Content-Disposition: inline` and no `name` or `filename`.
