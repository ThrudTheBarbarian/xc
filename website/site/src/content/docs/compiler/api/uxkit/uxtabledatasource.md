---
title: UXTableDataSource
description: "Two methods make a table: how many rows, and what goes in this cell. The view never holds your data."
---

`UXTableDataSource` is what a [`UXTableView`](/compiler/api/uxkit/uxtableview/)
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

[numberOfRows](#numberofrows) · [valueForCell](#valueforcell) · [heightOfRow](#heightofrow) · [viewForCell](#viewforcell) · [attributedValueForCell](#attributedvalueforcell)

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
slant, size and colour (see [`UXTextStyle`](/compiler/api/uxkit/uxtextstyle/)),
wrapped to the cell's width, as many lines as fit. `viewForCell` wins where
both answer.

## Changing the data

```c
tracks.add(Track.make((u8*)"Ochre", (u8*)"Mirrer", 5));
table.reloadData();
```

Change the model, then tell the view. `reloadData` makes the table ask again;
there is no snapshot to keep in step.

## See also

- [Tables, outlines and data sources](/compiler/api/uxkit/guide-tables/): the
  whole pattern, with a working program
- [`UXTableView`](/compiler/api/uxkit/uxtableview/): columns, selection, and
  what a native list backend does differently
- [`UXTableDelegate`](/compiler/api/uxkit/uxtabledelegate/): the optional other
  half, for selection
- [`UXOutlineDataSource`](/compiler/api/uxkit/uxoutlinedatasource/): the same
  idea for a tree
