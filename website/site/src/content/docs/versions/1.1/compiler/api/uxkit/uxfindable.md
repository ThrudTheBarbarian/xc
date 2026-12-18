---
title: UXFindable
description: "Finding text in a view: every match highlighted, the current one selected and scrolled to. UXTextView, UXDocView and UXHTMLView answer it."
slug: versions/1.1/compiler/api/uxkit/uxfindable
banner:
  content: 'This is the documentation for xc 1.1. <a href="/compiler/">The current documentation</a> describes the newest version.'
pagefind: false
---

`UXFindable` is the protocol a view answers so its text can be searched, as
Edit > Find does. [`UXTextView`](/versions/1.1/compiler/api/uxkit/uxtextview/),
[`UXDocView`](/versions/1.1/compiler/api/uxkit/uxdocview/) and
[`UXHTMLView`](/versions/1.1/compiler/api/uxkit/uxhtmlview/) answer it, and
[`UXFindBar`](/versions/1.1/compiler/api/uxkit/uxfindbar/) drives any of them.

```c
#import "UXFind.xc"
```

## Overview

```c
UXFindable* f = (UXFindable*)messageView;
i32 n = f.find((u8*)"invoice", true, false); // n matches, all highlighted
f.findNext();                                 // the next one, wrapping at the end
f.clearFind();                                // the highlights gone
```

**Matching.** A match is a run of the text's UTF-8 bytes equal to the text
asked for. Without `matchCase`, ASCII letters match in either case; other
characters match exactly. Matches don't overlap. `UXTextView.setFindWholeWord`
keeps only matches with no letter or digit either side.

**The current match.** A find makes current the first match at or after the
selection, or the last one before it when going backward, and wraps round
when there is none that side. It's selected in its view and scrolled to.

**How each view shows its matches.**

| View | Every match | The current one |
|---|---|---|
| `UXTextView` | the native view's own highlight (AppKit, GTK, the web), else drawn | selected, so the platform shows and scrolls to it |
| `UXDocView` | each text block's highlight; a part whose kind answers `partFind` shows its own | selected in its block; the scroll view the document is in scrolled to it; a part in a container revealed |
| `UXHTMLView` | marked in the page by the app's script through the web view | stronger, and scrolled into view |

On Windows, iOS and Android a text view shows the current match as its
selection but doesn't highlight the others. A `UXHTMLView` on a backend with no
web view to script searches the page's text: the count and the current match,
with nothing highlighted.

The highlights are shown, not part of the text: they never reach its runs, its
undo or what is read back.

**Parts.** In a `UXDocView`, a part whose kind answers the optional
`UXPartKind.partFind`, `partFindShow` and `partFindClear` is searched in its
place among the blocks.

## Topics

[find](#find) · [findNext](#findnext) · [findPrevious](#findprevious) · [currentMatch](#currentmatch) · [matchCount](#matchcount) · [clearFind](#clearfind)

### find

```c
i32 find(u8* text, bool forward, bool matchCase)
```

Finds `text`: every match highlighted, the first at or after the selection
(before it, when `forward` is false) made current, selected and scrolled to.
Returns the number of matches. An empty `text` clears the find.

### findNext

```c
i32 findNext(void)
```

Makes the next match current, wrapping from the last to the first. Returns its
number, counting from 1, or 0 when there are no matches.

### findPrevious

```c
i32 findPrevious(void)
```

Makes the previous match current, wrapping from the first to the last.
Returns its number, counting from 1, or 0 when there are none.

### currentMatch

```c
i32 currentMatch(void)
```

The current match's number, counting from 1, or 0 when there is none.

### matchCount

```c
i32 matchCount(void)
```

How many matches the last find found.

### clearFind

```c
void clearFind(void)
```

Takes the highlights away and forgets the find.
