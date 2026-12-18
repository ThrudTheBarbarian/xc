---
title: UXFindBar
description: "The standard find bar: a search field, the match count, previous and next, match case and Done, for any UXFindable view."
slug: versions/1.1/compiler/api/uxkit/uxfindbar
banner:
  content: 'This is the documentation for xc 1.1. <a href="/compiler/">The current documentation</a> describes the newest version.'
pagefind: false
---

`UXFindBar` is the bar an app shows for Edit > Find. It has a search field,
the count ("3 of 12"), previous and next buttons, a match-case toggle, and
Done. It drives any [`UXFindable`](/versions/1.1/compiler/api/uxkit/uxfindable/) view:
[`UXTextView`](/versions/1.1/compiler/api/uxkit/uxtextview/),
[`UXDocView`](/versions/1.1/compiler/api/uxkit/uxdocview/) or
[`UXHTMLView`](/versions/1.1/compiler/api/uxkit/uxhtmlview/).

```c
#import "UXFindBar.xc"
```

## Overview

```c
UXFindBar* bar = new UXFindBar();
bar.attachTo((UXFindable*)messageView);
content.addSubview(bar, UXGeom.make((i16)0, (i16)0, (i16)w, (i16)UX_BAR_HEIGHT));
bar.setHidden(true);
UXFindBar.addFindItems(editMenu, bar); // Find..., Find Next, Find Previous
```

The app places the bar, usually above the content it searches, and it's
[`UX_BAR_HEIGHT`](/versions/1.1/compiler/api/uxkit/uxformatbar/) high. Its buttons are drawn
in the look of the format bar's.

**Keys.**

| Key | macOS | Elsewhere |
|---|---|---|
| Show the bar, the keyboard in its field | ⌘F | Ctrl+F |
| Next match | Return in the field, ⌘G | Return, F3 |
| Previous match | Shift-Return in the field, ⇧⌘G | Shift-Return, Shift+F3 |
| Hide the bar and clear the find | Escape, or Done | Escape, or Done |

Typing in the field finds as it goes, from where the view's selection is.

## Topics

[attachTo](#attachto) · [show](#show) · [done](#done) · [next](#next) · [previous](#previous) · [setMatchCase](#setmatchcase) · [countText](#counttext) · [addFindItems](#addfinditems) · [onDone](#ondone)

### attachTo

```c
void attachTo(UXFindable* f)
```

The view the bar finds in. A find in the view it was attached to before is
cleared.

### show

```c
void show(void)
```

Shows the bar with the keyboard in its field and the field's text selected,
so typing replaces it.

### done

```c
void done(void)
```

Hides the bar and clears the find, as Escape and Done do, then calls
[`onDone`](#ondone).

### next

```c
void next(void)
```

Makes the next match current, finding first if nothing has been found for the
field's text yet.

### previous

```c
void previous(void)
```

Makes the previous match current.

### setMatchCase

```c
void setMatchCase(bool on)
```

Matches letters in their case only, and finds again.

### countText

```c
String* countText(void)
```

What the bar shows beside its buttons: "3 of 12", "No matches", or nothing
before the field has text.

### addFindItems

```c
static void addFindItems(UXMenu* menu, UXFindBar* bar)
```

Adds Find… (⌘F), Find Next (⌘G, F3 off Apple's platforms) and Find Previous
(⇧⌘G, Shift+F3) to `menu`, in that order, acting on `bar`.

### onDone

```c
callback onDone void(UXFindBar* bar)
```

Called when the bar is hidden by Escape or Done; an app puts the keyboard back
in the content here, say.
