---
title: UXTableDataSource
description: "Two methods make a table: how many rows, and what goes in this cell. The view never holds your data."
slug: versions/1.1/compiler/api/uxkit/uxtabledatasource
banner:
  content: 'This is the documentation for xc 1.1. <a href="/compiler/">The current documentation</a> describes the newest version.'
pagefind: false
---

`UXTableDataSource` is what a [`UXTableView`](/versions/1.1/compiler/api/uxkit/uxtableview/)
asks for its contents. The contract is two methods.

```c
#use <UXKit>            // or #import "UXTableView.xc"
```

## Overview

```c
protocol UXTableDataSource {
    i32 numberOfRows(UXTableView* t);
    u8* valueForCell(UXTableView* t, i32 row, i32 col);
    optional i16 heightOfRow(UXTableView* t, i32 row);
    optional UXView* viewForCell(UXTableView* t, i32 row, i32 col, UXView* reuse);
    optional AttributedString* attributedValueForCell(UXTableView* t, i32 row, i32 col);
}
```

The table **never holds your data**. It asks every time it draws. Your model
stays in whatever shape suits it, and the table is a view *of* it, not a second
copy that can drift out of step.

```c
class Library : Object <UXTableDataSource>
{
    Array<Track>* tracks;

    i32 numberOfRows(UXTableView* t) { return tracks.count(); }

    u8* valueForCell(UXTableView* t, i32 row, i32 col) {
        Track* tr = (Track* ?)tracks.get(row);
        if (col == 0) { return tr.name; }
        if (col == 1) { return tr.artist; }
        return self.formatMinutes(tr.mins);
    }
}
```

## Topics

[numberOfRows](#numberofrows) · [valueForCell](#valueforcell) · [heightOfRow](#heightofrow) · [viewForCell](#viewforcell) · [attributedValueForCell](#attributedvalueforcell) · [swipeActionsForRow](#swipeactionsforrow) · [menuForRow](#menuforrow) · [iconsForCell](#iconsforcell) · [rowDragTypes](#rowdragtypes--rowdragdata) · [rowDragData](#rowdragtypes--rowdragdata)

### numberOfRows

```c
i32 numberOfRows(UXTableView* t)
```

How many rows there are **now**. The table calls this whenever it needs the
count, so return `tracks.count()` directly. There is nothing to cache or
invalidate.

The table is passed in, so one object can be the data source for several tables
and tell them apart by identity.

### valueForCell

```c
u8* valueForCell(UXTableView* t, i32 row, i32 col)
```

The text for one cell.

**A cell returns text.** If your model holds a number, a date or an enum, it
becomes a string here. Formatting (locale, padding, units) stays in your code,
so a column of minutes looks the way you chose.

**Mind the buffer you return.** Returning a pointer into a scratch buffer is
fine, but the table may ask for several cells before drawing any of them. If a
formatted value has to survive that, store it. Formatting and returning
immediately is safe.

`col` indexes the columns you added with `addColumn`, which carry only a title
and a width. A column does not know what it holds, so reordering columns is a
layout change and nothing in your model moves.

### heightOfRow

```c
optional i16 heightOfRow(UXTableView* t, i32 row)
```

A row's own height, for rows that differ (a mail list's, say). Without it every
row is the table's `rowHeight`. The heights are asked for again on each
`reloadData`.

### viewForCell

```c
optional UXView* viewForCell(UXTableView* t, i32 row, i32 col, UXView* reuse)
```

A view for a cell, in place of its text. The view fills the cell and draws what
the row shows: several lines, mixed weights, small glyphs, an unread dot. Return
`0` for a cell that keeps its text.

`reuse` is the view the cell had for its last row, or `0` the first time. Fill
it in for this row and give it back, rather than making a new one each time.
Rows are pooled, so a table of a thousand rows keeps the views it has.

Where the toolkit draws the table (the web, GEM) the view is part of the row. On
macOS the `NSTableView` keeps its own rows, scrolling and selection: a cell with
a view or styled text is a native cell the toolkit draws into, the rest keep
their text, rows take their own heights, and a click selects the row. On iOS the
`UITableView` does the same, a column with a view or styled text drawn by the
toolkit in its cell, and so does the `ListView` on Android. On Windows the
`SysListView32` draws such cells through the toolkit too, but a report-view list
has one row height, so rows of their own heights all take the tallest. On Linux
the `GtkColumnView` shows such a cell in a drawing area in its place, and rows
take their own heights.

### attributedValueForCell

```c
optional AttributedString* attributedValueForCell(UXTableView* t, i32 row, i32 col)
```

Styled text for a cell, in place of its plain text: the runs keep their weight,
slant, size and colour (see [`UXTextStyle`](/versions/1.1/compiler/api/uxkit/uxtextstyle/)),
wrapped to the cell's width, as many lines as fit. `viewForCell` wins where
both answer.

### swipeActionsForRow

```c
optional Array<UXSwipeAction>* swipeActionsForRow(UXTableView* t, i32 row, bool leading)
```

The actions a row offers when the user swipes it, as Mail offers Archive and
Delete. With `leading` false they come from the trailing edge, when the user
swipes left; with `leading` true, from the leading edge. List them in the order
they show, left to right. Return `0` or an empty array for none.

```c
Array<UXSwipeAction>* swipeActionsForRow(UXTableView* t, i32 row, bool leading)
    {
    Array<UXSwipeAction>* a = new Array();
    if (leading)
        {
        a.add(UXSwipeAction.make((u8*)"Read", (i32)$007AFF, (i32)TAG_READ));
        return a;
        }
    a.add(UXSwipeAction.make((u8*)"Archive", (i32)$A259FF, (i32)TAG_ARCHIVE));
    a.add(UXSwipeAction.destructiveAction((u8*)"Delete", (i32)TAG_DELETE));
    return a;
    }
```

A `UXSwipeAction` has a `title`, a colour (`rgb`, as `0xRRGGBB`), a `tag` for
the application, and `destructive`, for an action that removes the row.
`UXSwipeAction.destructiveAction` makes one in red. When the user chooses an
action, the table calls the callback given to `UXTableView.setOnSwipeAction`
with the row and the action's tag:

```c
table.setOnSwipeAction(&self.swiped); // void swiped(UXTableView* t, i32 row, i32 tag)
```

- iOS: the `UITableView`'s own swipe actions. A destructive action at the edge is taken by a full swipe.
- macOS: the `NSTableView`'s row actions, shown when the user swipes a row on the trackpad.
- Where the toolkit draws the table (the web, GEM): a row dragged sideways past 40 px shows that edge's actions as buttons over the row's end. A press on one chooses it, and a press anywhere else puts them away.
- Android: a row dragged sideways past 40 dp shows that edge's actions as coloured buttons in a pop-up over the row's end. A tap on one chooses it.
- macOS, Windows and Linux, a right click on a row with no [`menuForRow`](#menuforrow): its actions as a context menu, the leading edge's first.

### menuForRow

```c
optional UXMenu* menuForRow(UXTableView* t, i32 row)
```

A row's context menu, or 0 for none: the actions on the row, as a mail list
offers Mute, Block and Move on a message. The row is selected first, unless it
is in the selection already, so an item acts on what the selection shows; in
an item's action, [`lastMenuRow`](/versions/1.1/compiler/api/uxkit/uxtableview/#lastmenurow)
is the row the menu was shown for.

```c
UXMenu* menuForRow(UXTableView* t, i32 row)
    {
    UXMenu* m = new UXMenu();
    m.addItem((u8*)"Never legacy", &self.neverLegacy);
    m.addSeparator();
    m.addItem((u8*)"Mute", &self.mute);
    m.addItem((u8*)"Block", &self.block);
    return m;
    }
```

How the user opens it:

- macOS: a right click or a Control-click on the row; Shift-F10, or the menu key where the keyboard has one, for the selected row; VoiceOver's "Show menu".
- Windows: a right click on the row; Shift-F10 or the Apps key for the selected row.
- Linux: a secondary click on the row; Shift-F10 or the Menu key for the selected row.
- The web (the table drawn on the page): a right click on the row; Shift-F10 or the context-menu key. The menu is a list on the page.
- iOS: a long press on the row, as an action sheet; VoiceOver's "Show menu" action on the row.
- Android: a long press on the row, as a `PopupMenu`; Shift-F10 or the menu key on a hardware keyboard.

On iOS and Android a long press shows the row's own menu only: a row with swipe
actions and no menu keeps its swipe.

A table in an rsc form works the same way: the form's owner takes an outlet to
the table, makes itself its data source, and implements `menuForRow`.

### iconsForCell

```c
optional Array<UXCellIcon>* iconsForCell(UXTableView* t, i32 row, i32 col)
```

A short list of small icons a cell shows after its text: a lamp, a lock, a mark
of the app's own. Each is 16 pixels square, with the words a screen reader says
for it. Return 0 or an empty list for none. The icons that fit the cell's width
are drawn; the cell is read as its text followed by each icon's words
("Alice, Lamp lit, Locked").

```c
Array<UXCellIcon>* iconsForCell(UXTableView* t, i32 row, i32 col)
    {
    Array<UXCellIcon>* a = new Array();
    Contact* c = (Contact* ?)contacts.get((u32)row);
    if (col == (i32)0 && c.lampLit)
        {
        a.add(UXCellIcon.withImage(lampImage, (u8*)"Lamp lit"));
        }
    if (col == (i32)0 && c.encrypted)
        {
        a.add(UXCellIcon.named((u8*)"lock", (u8*)"Locked"));
        }
    return a;
    }
```

`UXCellIcon.named(name, label)` names a [`UXIcon`](/versions/1.1/compiler/api/uxkit/uxicon/),
drawn in the cell's ink (white on an emphasised selection).
`UXCellIcon.withImage(image, label)` is the app's own
[`UXImage`](/versions/1.1/compiler/api/uxkit/uximage/), scaled to 16 pixels. Both copy the
label.

The cell is drawn by the toolkit, as a cell with its own view is: inside the
native table's cell on macOS, Windows, Linux, iOS and Android, and in the
table itself on the web. A cell that has its own view
([`viewForCell`](#viewforcell)) shows that view instead.

### rowDragTypes / rowDragData

```c
optional Array<String>* rowDragTypes(UXTableView* t, i32 row);
optional u8* rowDragData(UXTableView* t, i32 row, u8* type);
```

What a row dragged out of the table
([`setDragsRows`](/versions/1.1/compiler/api/uxkit/uxtableview/#setdragsrows)) offers
besides its text: type identifiers of the app's own, in reverse-domain form
(`"net.example.scrap"`), and standard ones. The row's first column always goes
too, as plain text (`UX_DRAG_TYPE_TEXT`), for receivers that know none of them.
`rowDragData` is asked for a type's data only when the row is dropped, as a
string: an id, a path, a serialized value. A view under the drop, such as a
[`UXDocView`](/versions/1.1/compiler/api/uxkit/uxdocview/#drops), decides from the types
while the row is over it and reads the data on the drop.

Within the app the types arrive on every backend. Another app gets the text
only.

```c
Array<String>* rowDragTypes(UXTableView* t, i32 row)
    {
    Array<String>* a = new Array();
    a.add(String.withCString((u8*)"net.example.scrap"));
    return a;
    }
u8* rowDragData(UXTableView* t, i32 row, u8* type)
    {
    return UXStr.same(type, (u8*)"net.example.scrap") ? items.idAt(row) : (u8*)0;
    }
```

## Changing the data

```c
tracks.add(Track.make((u8*)"Ochre", (u8*)"Mirrer", 5));
table.reloadData();
```

Change the model, then tell the view. `reloadData` makes the table ask again;
there is no snapshot to keep in step.

## See also

- [Tables, outlines and data sources](/versions/1.1/compiler/api/uxkit/guide-tables/): the
  whole pattern, with a working program
- [`UXTableView`](/versions/1.1/compiler/api/uxkit/uxtableview/): columns, selection, and
  what a native list backend does differently
- [`UXTableDelegate`](/versions/1.1/compiler/api/uxkit/uxtabledelegate/): the optional other
  half, for selection
- [`UXOutlineDataSource`](/versions/1.1/compiler/api/uxkit/uxoutlinedatasource/): the same
  idea for a tree
