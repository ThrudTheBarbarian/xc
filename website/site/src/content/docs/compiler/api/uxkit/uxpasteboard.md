---
title: UXPasteboard
description: "A typed pasteboard: one payload per type, so a copy offers several forms and a paste takes the richest it understands."
---

`UXPasteboard` holds **one payload per type**, so a copy can offer the same
content several ways and a paste can take the richest form it understands. It
has the shape of `NSPasteboard` and is the basis of both copy/paste and drag and
drop.

```c
#use <UXKit>            // or #import "UXPasteboard.xc"
```

## Overview

```c
UXPasteboard* pb = UXPasteboard.general();     // the clipboard

pb.clearContents();
pb.setString((u8*)"<b>Report</b>", (u8*)"public.html");
pb.writeText((u8*)"Report");                    // public.utf8-plain-text
```

Both forms are now on the board. What comes back depends on what the *reader*
can handle, not on the order they were written:

```c
pb.preferredType((u8*)"public.html", (u8*)"public.utf8-plain-text")
// -> "public.html"                  an HTML-capable paste

pb.preferredType((u8*)"public.rtf", (u8*)"public.utf8-plain-text")
// -> "public.utf8-plain-text"       a plain-text-only paste
```

A copy that wrote only its richest form would paste as nothing into a
plain-text field. One that wrote only plain text would lose the formatting
everywhere.

Type names are UTIs: `"public.utf8-plain-text"`, `"public.html"`, `"public.png"`,
`"public.file-url"`, or your application's own. Nothing validates them; the
contract is an agreed string. `UX_PB_TEXT`, `UX_PB_HTML` and `UX_PB_PNG` name the
first three.

## Topics

[fileURLOf](#fileurlof--pathoffileurl) · [pathOfFileURL](#fileurlof--pathoffileurl) · [general](#general) · [setGeneral](#setgeneral) · [setString](#setstring) · [writeText](#writetext) · [setData](#setdata) · [stringForType](#stringfortype) · [text](#text) · [dataForType](#datafortype) · [types](#types) · [hasType](#hastype) · [preferredType](#preferredtype) · [typeCount](#typecount--typeat) · [typeAt](#typecount--typeat) · [clearContents](#clearcontents) · [entryForType](#entryfortype)

### fileURLOf / pathOfFileURL

```c
static u8* fileURLOf(u8* path)
static u8* pathOfFileURL(u8* url)
```

A file's path as a `file://` URL, the form a dropped file takes on a pasteboard
(`UX_DRAG_TYPE_FILE_URL`), and back. Bytes a URL path cannot hold as they are
(space, `%`, `#`, `?`, and anything outside printable ASCII) are written `%XX`.
A Windows path keeps its drive (`C:\Docs\a.txt` is `file:///C:/Docs/a.txt`).
`pathOfFileURL` returns null for anything that is not a file URL. Both return a
new string, which the caller frees with `UXStr.drop`.

### general

```c
static UXPasteboard* general(void)
```

The shared clipboard, made on first use.

It is the system clipboard. Its plain text is the system's on every backend
that has a clipboard. Its HTML and pictures are too, where the backend reaches
them:

| Backend | Reads | Writes |
|---|---|---|
| macOS | text, `public.html`, `public.png` (a TIFF is converted) | text, HTML and PNG in one copy |
| iOS | text, `public.html`, any image as PNG | text, HTML and PNG in one copy |
| Windows | text, CF_HTML, a `PNG` format or a CF_DIB/CF_DIBV5 as PNG | text, CF_HTML, `PNG` and a CF_DIB in one copy |
| GTK | text, `text/html` (UTF-16 converted), any image GDK reads as PNG | text, HTML and the picture in one copy |
| Android | text, a clip's HTML text, a picture (the clip's image URI, read while the clip is current) as PNG | text with HTML; no pictures |
| Web | nothing: a browser reads the clipboard only asynchronously | text, HTML and PNG as one `ClipboardItem` |

Where a backend reads nothing of a kind, the general pasteboard answers with
what the application wrote to it. A copy reaches the system clipboard as all
the types written since `clearContents`, so another application pastes the
richest it takes. A copy in a drawn [`UXTextView`](/compiler/api/uxkit/uxtextview/)
writes its text and its styles as HTML, and a paste there takes HTML with its
styles when the clipboard has it.

**A drag does not use this.** A drag session carries its own fresh pasteboard,
so dragging something never destroys what the user copied earlier. See
[`UXDragSession`](/compiler/api/uxkit/uxdragsession/).

### setGeneral

```c
static void setGeneral(UXPasteboard* pb)
```

Puts `pb` in the clipboard's place: [`general`](#general) returns it from now
on, so UXKit's own copy and paste use it. That covers drawn text views,
documents and the app's own pasteboard calls. A board made with
`new UXPasteboard()` is private: what is copied into it never reaches the
system clipboard, and a paste reads only it. Use it for tests, tours and
sandboxed runs, so they leave the user's clipboard alone. Its change count is
its own.

The native text controls use it too: a field's and a text view's own Cut, Copy
and Paste, from their keys, their context menu or the Edit menu, go through the
private board on AppKit, Win32, GTK, the web, iOS and Android. What a native
control copies, `pb.text()` reads, and what the app writes to `pb` a native paste
puts in. A password field still copies nothing, and a read-only control is not
changed.

`setGeneral(nil)` puts the system clipboard back; the next `general()` makes
it afresh. The board keeps the last text a native control copied into it, and
the native controls use the system clipboard again.

```c
UXPasteboard.setGeneral(new UXPasteboard());   // copies stay in the app
// ...
UXPasteboard.setGeneral(nil);                  // the clipboard again
```

### setString

```c
void setString(u8* s, u8* type)
```

Write one payload under one type. Writing a type that is already present
replaces it.

### writeText

```c
void writeText(u8* s)
```

Shorthand for `setString(s, "public.utf8-plain-text")`. Almost everything can
read this form, so write it alongside any richer one.

### setData

```c
void setData(Data* d, u8* type)
```

Write a payload as bytes: a picture under `public.png`, say. Text and HTML given
this way are kept as strings, so `stringForType` reads them. On the general
pasteboard it reaches the system clipboard with the other types written since
`clearContents`.

### stringForType

```c
u8* stringForType(u8* type)       // 0 when absent
```

An absent type returns null instead of an error, so the only guard needed is a
check of the result.

### text

```c
u8* text(void)
```

Shorthand for the plain-text payload.

### dataForType

```c
Data* dataForType(u8* type)       // nil when absent
```

A payload as bytes. On the general pasteboard `public.html` (UTF-8) and
`public.png` come from the system clipboard, another application's copy too,
whatever form the platform keeps them in.

### types

```c
Array<String>* types(void)
```

The types on offer, richest first where the system clipboard's are concerned:
for the general pasteboard its `public.html`, `public.png` and plain text, then
types of the application's own written since; for another pasteboard, what was
written to it.

### hasType

```c
bool hasType(u8* type)
```

Whether a type is on offer. A drag destination asks this cheap question on every
pointer move; see
[`UXDragDestination`](/compiler/api/uxkit/uxdragdestination/).

### preferredType

```c
u8* preferredType(u8* a, u8* b)   // 0 when neither is present
```

The richer of two types, preferring `a`. This covers richest-first paste in the
common two-way case; for more than two, ask `hasType` in your own order of
preference.

### typeCount / typeAt

```c
i32 typeCount(void)
u8* typeAt(i32 i)
```

Enumerate the types written to this pasteboard, for a paste-special menu or for
debugging what a copy wrote. `types` lists the system clipboard's as well.

### clearContents

```c
void clearContents(void)
```

:::caution[Clearing is a write]
`clearContents` drops every type **and bumps the change count**, as
`NSPasteboard` does. The sequence for a copy is clear-then-write, and an observer
watching `changeCount` sees the clear as activity in its own right.
:::

### entryForType

```c
UXPasteboardEntry* entryForType(u8* type)
```

The raw entry, when you want the type and data together.

## changeCount

```c
i32 changeCount
```

Ticks on every write. Use it to notice that **someone else** wrote to the
clipboard since you last looked. A paste menu item that greys itself, or a panel
that refreshes a preview, reads this instead of polling contents.

## Example

```
types offered: 2
  public.html
  public.utf8-plain-text
an HTML-capable paste takes:   public.html            -> <b>Report</b>
a plain-text-only paste takes: public.utf8-plain-text -> Report
has public.file-url: no  value: (null)
after clear: types=0  change count 3 -> 4
drag pasteboard is separate: clipboard types=0  drag types=1
```

The program is `website/site/examples/uxkit/pasteboard.xc`. The `doc-examples`
gate compiles it, and the output above is what it prints.

## A private board

A board put in the clipboard's place with `setGeneral` carries every type
written to it. The native text controls' cut, copy and paste reach only its
plain text.

## See also

- [`UXDragSession`](/compiler/api/uxkit/uxdragsession/): carries one of these
  through a drag
- [`UXDragDestination`](/compiler/api/uxkit/uxdragdestination/): asks
  `hasType` to decide whether it can accept a drop
- [`UXPasteboardEntry`](/compiler/api/uxkit/uxpasteboardentry/): one type and
  its payload
