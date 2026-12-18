---
title: UXDocView
description: "A document of rich text with live parts, shown or edited: native text blocks, each part its kind's view, one undo history and a selection across blocks."
slug: versions/1.1/compiler/api/uxkit/uxdocview
banner:
  content: 'This is the documentation for xc 1.1. <a href="/compiler/">The current documentation</a> describes the newest version.'
pagefind: false
---

`UXDocView` shows a [`UXDoc`](/versions/1.1/compiler/api/uxkit/uxdoc/), a document of rich
text with live parts in it, and edits it. Each text block is a native text view
as tall as its text. Each part is the view its
[kind](/versions/1.1/compiler/api/uxkit/uxpartkind/) makes, in its box. Each image is drawn
to fit. The blocks stand one under another at the view's width, and the view is
as tall as they are, so it goes in a scroll view and the document scrolls as a
whole.

```c
#import "UXDocView.xc"
```

The same view is the reader and the editor: `setDoc(doc, false)` shows a
message, `setDoc(doc, true)` composes one. A part whose type no kind knows shows
the picture it was sent with. A part made with a newer major version than its
kind reads shows its picture with a line under it (see
[`docUnreadablePartNote`](#delegate)).

It runs on macOS, iOS, Android, Linux (GTK), Windows and the web, with each
platform's own text view for the text blocks.

## Overview

```c
UXParts.add((UXPartKind*)new CellsKind());          // once, at start

UXDocView* dv = new UXDocView();
dv.delegate = (UXDocViewDelegate*)self;             // docDidChange: save the draft
scroller.setDocumentView(dv);
dv.setDoc(UXDoc.fromHTML(html, store), true);       // compose

// Insert > Spreadsheet
dv.insertPartAtCaret((u8*)"application/vnd.e3.cells");

// Send
UXDoc* d = dv.doc();                                // the text as the views hold it
d.preparePreviews();                                // each part's picture, from its view
String* body = d.toHTML();
Array<UXDocMimePart>* parts = d.mimeParts();
```

### Editing

Being edited, the document always has a text block first and last, so there is
somewhere to type before and after every part. A part goes in at the caret
([`insertPartAtCaret`](#insertpartatcaret)): the text block splits there and the
part stands between the halves. Removing a part
([`removeBlock`](#removeblock)) joins the text either side. A part moves up or
down a block at a time ([`moveBlock`](#moveblock)).

### The caret and the keys

The caret moves across the blocks. An arrow, Backspace or Delete at a text
block's edge goes on to the block beside it: into the text there, or selecting
the part there, which shows a ring round it. With a part selected:

| Key | Does |
|---|---|
| Backspace, Delete | Remove the part; the text either side joins, with the caret at the join |
| Arrows | Go on to the block beside it |
| Return, Tab | Enter the part, when its view takes the keyboard |
| Escape | Go to the text after it |

A part's view takes the keyboard when it accepts first responder:

| Key | Does |
|---|---|
| Control-Tab in a text block | The next part's view takes the keyboard |
| Shift-Control-Tab in a text block | The previous part's view takes the keyboard |
| Tab in the part | The part's own, when its view's [`takesTabKey`](/versions/1.1/compiler/api/uxkit/uxresponder/#takestabkey) is true |
| Control-Tab or Escape in the part | Out to the text after it |
| Shift-Control-Tab in the part | Out to the text before it |

A part that is selected or takes the keyboard is read out once: its view's
accessibility label, else the part's name, and its value. In a browser,
Control-Tab usually switches tabs and never reaches the page; an arrow at the
text's edge selects the part, and Tab or Return enters it.

### A selection across blocks

Shift with an arrow at a text block's edge carries the selection on into the
block beside it, and [`selectAll`](#selectall) selects the whole document. Each
text block shows its share selected, and each part in the selection has its
ring. While the selection spans blocks:

| Key | Does |
|---|---|
| Shift with an arrow | Moves its moving end: a character at a time in text, a whole part at a time |
| An arrow, Escape | Collapses it |
| Backspace, Delete | Take it out; the text before and after it joins (one undo step) |
| Typing | Replaces it |
| Command-C, Command-X | Copy (cut) its text, each part as its words |
| Command-V | Replaces it with the clipboard's text |

Away from Apple's platforms, the shortcuts use Control in place of Command.

### Undo

Being edited, the document keeps one undo history. Its text blocks record their
typing in it a run at a time, and its own changes (a part inserted, moved or
removed, with the text that splits or joins round it) record the document as it
was. Command-Z in any of its text blocks or on a selected part, and
[`undo`](#undo), take back the latest change, whichever it was. A removed part
comes back as it was: the same part, its source, its picture and its live view.

### Containers

A [container part](/versions/1.1/compiler/api/uxkit/uxpartkind/#containers) arranges other
parts: a tab view, for example. The parts it holds stay blocks of the document,
after it, but they take no room in the flow: the document view moves their
views into the container's view, which places them. The keyboard goes through:
the arrows, Control-Tab and a click reach a part inside a container, a part on
a tab not shown has its tab shown first (`partRevealChild`), and
[`docSelectionDidChange`](#delegate) gives the part's block, not the
container's. The ring round a selected part in a container is drawn round the
container. Parts move into and out of a container with
[`movePartIntoContainer`](#movepartintocontainer) and
[`movePartOutOfContainer`](#movepartoutofcontainer), one undo step each.

**Finding text.** `UXDocView` answers [`UXFindable`](/versions/1.1/compiler/api/uxkit/uxfindable/)
across its blocks in order: each text block, and each part whose kind answers
`partFind`. The current match is selected in its block, a container holding it
is asked to reveal it, and the scroll view the document is in is scrolled to
it. `findMatchBlock()` is the block the current match is in (-1: none).

### Drops

The document is a drop target. While a drag is over it (a row dragged out of
one of the app's tables, or files from the Finder or Explorer), it asks its
delegate's [`docCanAcceptDrop`](#delegate) with the types the drag offers. While
the app would take it, a caret line shows where it would land, drawn above the
native text views. On the drop, [`docPerformDrop`](#delegate) gets every type's
data and the text block and byte offset the drop landed at. The app inserts
what it wants there: [`moveCaretTo`](#movecaretto), then
[`insertPartAtCaretWithSource`](#insertpartatcaretwithsource) or the text view's
own calls. Over a part, a drop lands at the end of the text before it (the
part's top half) or the start of the text after it (its bottom half). Each
dropped file is a drop of its own, carrying its `file://` URL as
`UX_DRAG_TYPE_FILE_URL`. A document's text blocks leave dropped files to it
rather than taking them as their own attachments.

```c
class Composer : Object<UXDocViewDelegate>
    {
    i32 docCanAcceptDrop(UXDocView* v, Array<String>* types)
        {
        for (u32 i = (u32)0; i < types.count(); i = i + (u32)1)
            {
            if (UXStr.same(types.get(i).cString(), (u8*)"net.example.scrap"))
                {
                return (i32)UX_DRAG_COPY;
                }
            }
        return (i32)UX_DRAG_NONE;
        }
    bool docPerformDrop(UXDocView* v, UXPasteboard* pb, i32 block, i32 caret)
        {
        v.moveCaretTo(block, caret);
        return v.insertPartAtCaretWithSource((u8*)"application/vnd.example.sheet",
                                             Scrapbook.sourceOf(pb.stringForType((u8*)"net.example.scrap"))) != (UXDocPart*)0;
        }
    }
```

## Topics

[setDoc](#setdoc) · [doc](#doc) · [viewOfBlock](#viewofblock) · [contentHeight](#contentheight) · [relayout](#relayout) · [insertPartAtCaret](#insertpartatcaret) · [insertPartAtCaretWithSource](#insertpartatcaretwithsource) · [removeBlock](#removeblock) · [moveBlock](#moveblock) · [movePartIntoContainer](#movepartintocontainer) · [movePartOutOfContainer](#movepartoutofcontainer) · [caretBlock](#caretblock) · [selectPart](#selectpart) · [selectAll](#selectall) · [isSpanning](#isspanning) · [undo](#undo) · [redo](#redo) · [canUndo](#canundo) · [canRedo](#canredo) · [insertionPointAt](#insertionpointat) · [moveCaretTo](#movecaretto) · [partWantsHeight](#partwantsheight) · [partDidChange](#partdidchange) · [setSpellChecking](#setspellchecking--setgrammarchecking) · [setGrammarChecking](#setspellchecking--setgrammarchecking) · [checkSpellingNow](#checkspellingnow) · [delegate](#delegate)

### setDoc

```c
void setDoc(UXDoc* doc, bool editable)
```

Shows `doc`: the reader (`editable` false) or compose (true). Each part's live
view is made now by its kind, an editor when `editable` is true. The layout
follows at the view's width. Setting a document clears the undo history. It
can be called before the doc view is in a window: the block views are made then,
and attached with it.

### doc

```c
UXDoc* doc(void)
```

The document, its text blocks as their views hold them now. Call it before
[`toHTML`](/versions/1.1/compiler/api/uxkit/uxdoc/#tohtml) to write what the user typed.

### viewOfBlock

```c
UXView* viewOfBlock(u32 i)
```

The view of block `i`: a `UXTextView` for a text block, the part's view (or its
picture) for a part, a picture for an image. Null when there is no block `i`.

### contentHeight

```c
i32 contentHeight(void)
```

The height the blocks take, gaps included, at the view's width. The view takes
this height itself; the delegate hears it change through
[`docHeightDidChange`](#delegate).

### relayout

```c
void relayout(void)
```

Lays the blocks out again at the view's width: a text block as tall as its
text, a part's live view at the document's width (as tall as it asked, else as
tall as its kind says at that width, else its box's shape), a picture or image
to fit the width. The view calls it when its width or a block's height changes.

### insertPartAtCaret

```c
UXDocPart* insertPartAtCaret(u8* type)
```

A new part of a registered kind at the caret, its source the kind's new one.
The text block splits at the caret, the part stands between the halves, and
typing goes on in the half after it. The part is as wide as the view (at most
480) and as tall as its kind says. Returns the new part, or null when no kind
has the type. One undo step.

### insertPartAtCaretWithSource

```c
UXDocPart* insertPartAtCaretWithSource(u8* type, Data* source)
```

The same as [`insertPartAtCaret`](#insertpartatcaret), with `source` (copied)
in place of the kind's new one: a saved part, or one pasted or dragged from
another document. It works for every kind the same way, including kinds loaded
from a bundle, so a kind needs no way of its own to be told what to start
with. The part gets a fresh content id: read `cid` from the result to rewrite
anything that named the part it came from. A null `source` gives the kind's
new one. One undo step.

```c
UXDocPart* p = dv.insertPartAtCaretWithSource((u8*)"application/vnd.e3.cells", saved);
// p.cid is new: rewire references from the saved part's old id to it
```

### removeBlock

```c
void removeBlock(u32 i)
```

Takes out the part or image at block `i`; the text either side joins into one
block. One undo step.

A container taken out leaves the parts it held in the document, back in the
flow and shown. A part a container held is taken out of the container's source
too, in the same step.

### movePartIntoContainer

```c
bool movePartIntoContainer(u32 i, u32 c, i32 index)
```

Moves the part at block `i` into the container at block `c`, at `index` in the
container's order (-1 or past the end: last). The container's kind rewrites its
source (`partSourceWithChildren`) and its view is made again from it. The part's
block moves to stand after the container with its other children, in their
order, so the document still reads in turn, and the text either side of where
it was joins up. A part another container held leaves that one first. One undo
step. False when block `i` is not a part (text, an image, a container), block
`c` is not a container, or a kind can't rewrite its children.

### movePartOutOfContainer

```c
bool movePartOutOfContainer(u32 i)
```

Takes the part at block `i` out of the container holding it: the container's
source no longer names it, and the part stands in the flow straight after the
container and the parts it still holds. One undo step. False when no container
holds it or its kind can't rewrite its children.

### moveBlock

```c
u32 moveBlock(u32 i, i32 delta)
```

Moves the part or image at block `i` past its neighbour, up (`delta` -1) or down
(+1): past the next part, or into the text beside it, which then joins with the
text the part leaves. Returns its new index, or `i` when it cannot move. One
undo step.

### caretBlock

```c
i32 caretBlock(void)
```

The text block the caret is in, the last one the user was in, or -1 when there
is none.

### selectPart

```c
void selectPart(i32 j)
```

Selects the part at block `j`, with a ring round it, or none (-1).
`dv.selectedPart` is the selected part's block, or -1; `dv.focusedPart` is the
block whose part's view has the keyboard, or -1. The delegate's
`docSelectionDidChange` hears of either changing.

### selectAll

```c
void selectAll(void)
```

Selects the whole document, as a selection across blocks.

### isSpanning

```c
bool isSpanning(void)
```

Whether a selection spans more than one block.

### undo

```c
void undo(void)
```

Takes back the latest change: a run of typing in a text block, or one of the
document's own changes.

### redo

```c
void redo(void)
```

Puts back the change undo took back.

### canUndo

```c
bool canUndo(void)
```

Whether there is a change to take back. Use it to enable an Undo menu item.

### canRedo

```c
bool canRedo(void)
```

Whether there is a change to put back.

### insertionPointAt

```c
void insertionPointAt(i32 x, i32 y, i32* block, i32* caret)
```

Where a drop at point (x, y) of the document would land: a text block in
`block` and the byte offset in it in `caret`. Over text, the offset nearest the
point (the platform's own answer where the text view is native); over a part,
the end of the text before it or the start of the text after it; past the end,
the end of the last text. A part held by a container is not in the flow, so its
container stands for it. `block` is -1 when the document has no text block.

### moveCaretTo

```c
void moveCaretTo(i32 block, i32 caret)
```

Puts the caret at byte offset `caret` of text block `block`, with the keyboard
there: where the next [`insertPartAtCaret`](#insertpartatcaret) or typing goes.
Nothing for a block that is not text.

### partWantsHeight

```c
static bool partWantsHeight(UXView* partView, i32 height)
```

A part's view asks for another height, such as a spreadsheet that gained a
chart. Its box takes the height, the text after it moves down and the document
grows. The view calls it with itself and need not know its document: the
document is found from its superviews. Returns false when the view is in no
document. The height stands when the document lays out again.

### partDidChange

```c
static bool partDidChange(UXView* partView)
```

A part's view says its content changed, such as a cell edited or a molecule
turned. Call it from the view, or from anywhere inside it. The delegate hears
[`docPartDidChange`](#delegate) and then `docDidChange`, as for an edit to the
text. Returns false when the view is in no document.

### setSpellChecking / setGrammarChecking

```c
void setSpellChecking(bool on)
void setGrammarChecking(bool on)
```

Passed to every text block, now and as blocks are added (see
[`UXTextView.setSpellChecking`](/versions/1.1/compiler/api/uxkit/uxtextview/#setspellchecking--setgrammarchecking)).
Parts aren't checked. Spelling is on by default and grammar off, and a document
being read checks nothing.

### checkSpellingNow

```c
i32 checkSpellingNow(void)
bool showSpellingPanel(void)
bool selectNextMisspelling(void)
```

Check Document Now across the text blocks: returns the count marked, or -1
where the platform can't check on request. `showSpellingPanel` opens the
platform's panel for the block the user is in. `selectNextMisspelling` steps
from that block on through the rest.

### delegate

```c
weak : UXDocViewDelegate* delegate;

protocol UXDocViewDelegate
    {
    optional void docDidChange(UXDocView* v);
    optional void docPartDidChange(UXDocView* v, UXDocPart* p);
    optional void docHeightDidChange(UXDocView* v, i32 height);
    optional u8* docUnreadablePartNote(UXDocView* v, UXDocPart* p);
    optional void docSelectionDidChange(UXDocView* v, i32 block);
    optional i32 docCanAcceptDrop(UXDocView* v, Array<String>* types);
    optional bool docPerformDrop(UXDocView* v, UXPasteboard* pb, i32 block, i32 caret);
    }
```

`docDidChange` is told of every change to the document: typing, a part inserted,
moved or removed, an undo, and a part's own change. `docPartDidChange` comes
first when a part's view called [`partDidChange`](#partdidchange).
`docHeightDidChange` is told the document's new height. `docUnreadablePartNote`
gives the line shown under a part this application has a kind for but cannot
read, such as one made with a newer major version; without it, the line is
"Made with a newer version".

`docSelectionDidChange` is told which part the user is in: its block, or -1 when
the user goes to text or to the document itself. A part is the one the user is
in when it is selected, with a ring round it (by the arrow keys or
[`selectPart`](#selectpart)), or when its view has the
keyboard: Control-Tab into it, Return on a selected part, a click into a sheet's
grid, or a click into a native text field the part holds. It is told once per
change, never twice for the same block. When the keyboard leaves the document
altogether, for a field beside it, the part the user was last in stays, so a
panel beside the document can act on it.

```c
class Composer : Object<UXDocViewDelegate>
    {
    ConnectionsPanel* panel;
    void docSelectionDidChange(UXDocView* v, i32 block)
        {
        panel.showPart(block >= (i32)0 ? v.doc().blockAt((u32)block).part : (UXDocPart*)0);
        }
    }
```

`docCanAcceptDrop` is asked, while a drag is over the document, with the types
it offers: the operation the app would do (`UX_DRAG_COPY`, `UX_DRAG_MOVE`,
`UX_DRAG_LINK`), or `UX_DRAG_NONE` to refuse it, which leaves the drop to the
application's own handlers. `docPerformDrop` gets the drag's data and where it
was let go, and says whether the app took it. See [Drops](#drops).

The delegate is held weakly.
