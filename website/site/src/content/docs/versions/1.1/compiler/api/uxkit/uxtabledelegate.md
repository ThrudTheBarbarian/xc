---
title: UXTableDelegate
description: "Two optional methods: the table's selection settled, and a key while the table has the keyboard. A table with no delegate is fully functional."
slug: versions/1.1/compiler/api/uxkit/uxtabledelegate
banner:
  content: 'This is the documentation for xc 1.1. <a href="/compiler/">The current documentation</a> describes the newest version.'
pagefind: false
---

`UXTableDelegate` is how a [`UXTableView`](/versions/1.1/compiler/api/uxkit/uxtableview/)
tells you the selection changed, and offers you its keys first. Both methods
are optional.

```c
#use <UXKit>            // or #import "UXTableView.xc"
```

## Overview

```c
protocol UXTableDelegate {
    optional void tableSelectionDidChange(UXTableView* t, i32 row);
    optional bool tableKey(UXTableView* t, UXEvent* e);
}
```

Because the methods are `optional`, **a table with no delegate is fully
functional**. It draws, scrolls and selects. Add a delegate when you need to
know what was selected.

```c
void tableSelectionDidChange(UXTableView* t, i32 row) {
    if (row < 0) { status.setText((u8*)"nothing selected"); return; }
    status.setText(((Track* ?)tracks.get(row)).name);
}
```

## Topics

[tableSelectionDidChange](#tableselectiondidchange) · [tableKey](#tablekey)

### tableSelectionDidChange

```c
optional void tableSelectionDidChange(UXTableView* t, i32 row)
```

The selection came to rest at `row`.

**`row < 0` means nothing is selected.** The table sends this when the user
clicks away and after a reload drops the previous selection, so handle it as a
normal state.

The table is passed in, so one delegate can serve several tables.

### Multiple selection is not this method

With `setAllowsMultipleSelection(true)` the delegate still reports a single
**anchor** row, because a delegate callback carries one row. The full selection
arrives as a [`IndexSet`](/versions/1.1/compiler/api/indexset/) on the
[`UXEventSelected`](/versions/1.1/compiler/api/uxkit/uxevent/) event.

There are two reasons for the split:

- An anchor alone **replays as one row** however many were chosen, so a
  recording of a multi-select would be wrong.
- On a backend whose table is a native list, the click never reaches the
  toolkit. It arrives as `WM_NOTIFY`/`LVN_ITEMCHANGED`, so the event is the only
  record of what happened.

Use this method for "the user picked a row". Read the event's index set when you
need the whole selection.

### tableKey

```c
optional bool tableKey(UXTableView* t, UXEvent* e)
```

A key while the table has the keyboard: a letter, a digit, punctuation,
Delete, Backspace, Return, Escape or an arrow. Keys with Command (Apple's
platforms) or Control and Alt (elsewhere) stay the menus' and the platform's.
Return true when you took the key.

The table offers each key in this order, the same on every platform:

1. `tableKey`.
2. The table's own [`keyDown`](/versions/1.1/compiler/api/uxkit/uxresponder/#keydown), so
   a `UXTableView` subclass can take keys there.
3. The platform's own handling, for a key neither took: the arrows, Page Up and
   Down, Home and End, and type-select where the platform has it (AppKit's table,
   the Windows list's incremental search).

```c
// single-key triage in a message list: J and K move, E archives, # trashes
bool tableKey(UXTableView* t, UXEvent* e) {
    u16 k = e.key;
    if (k == (u16)106) { self.next(); return true; }     // j
    if (k == (u16)107) { self.previous(); return true; } // k
    if (k == (u16)101) { self.archive(); return true; }  // e
    if (k == (u16)35 || k == (u16)UX_KEY_DELETE) { self.trash(); return true; }
    return false;                                        // the table's own
}
```

Where the table is a native control (AppKit, Windows, GTK, Android), the key is
offered when the control has the keyboard. Where it is drawn, or the platform's
list takes no keys (iOS), it is offered while the table is its window's first
responder; a click on a row makes it that. An outline's source has
[`outlineKey`](/versions/1.1/compiler/api/uxkit/uxoutlinedatasource/#outlinekey), which it
is asked before this.

## See also

- [Tables, outlines and data sources](/versions/1.1/compiler/api/uxkit/guide-tables/): the
  working program
- [`UXTableDataSource`](/versions/1.1/compiler/api/uxkit/uxtabledatasource/): the required
  half
- [`UXEvent`](/versions/1.1/compiler/api/uxkit/uxevent/): `UXEventSelected`, and why it is
  an outcome rather than input
