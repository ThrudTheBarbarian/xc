---
title: UXOutlineDataSource
description: "Four methods make a tree. It addresses by item rather than row, because a row's meaning changes when something above it expands."
slug: versions/1.1/compiler/api/uxkit/uxoutlinedatasource
banner:
  content: 'This is the documentation for xc 1.1. <a href="/compiler/">The current documentation</a> describes the newest version.'
pagefind: false
---

`UXOutlineDataSource` is what a
[`UXOutlineView`](/versions/1.1/compiler/api/uxkit/uxoutlineview/) asks for its contents.
It has four methods, and three optional ones for the source-list look. Unlike a
table's data source, it addresses by **item**, not by row.

```c
#use <UXKit>            // or #import "UXOutlineView.xc"
```

## Overview

```c
protocol UXOutlineDataSource {
    i32     numberOfChildren(UXOutlineView* o, Object* item);
    Object* childOfItem(UXOutlineView* o, Object* item, i32 i);
    bool    isExpandable(UXOutlineView* o, Object* item);
    u8*     valueForItem(UXOutlineView* o, Object* item, i32 col);
    optional u8*  badgeForItem(UXOutlineView* o, Object* item);
    optional bool isGroupItem(UXOutlineView* o, Object* item);
    optional u8*  iconForItem(UXOutlineView* o, Object* item);
    optional i16 heightOfItem(UXOutlineView* o, Object* item);
    optional UXView* viewForItem(UXOutlineView* o, Object* item, i32 col, UXView* reuse);
    optional AttributedString* attributedValueForItem(UXOutlineView* o, Object* item, i32 col);
}
```

### Why item and not row

A tree cannot address anything by row index, because a row's meaning changes
when something above it expands: row 4 is a different node before and after
opening row 2. The outline hands you back the item itself.

**An item is any `Object*` you like.** The outline never inspects it; it only
gives it back. Your existing model nodes work unchanged. There is no wrapper
type to build and keep in sync, and no identifier to map.

### `item == 0` is the root

This convention keeps every method to two lines:

```c
i32 numberOfChildren(UXOutlineView* o, Object* item) {
    Node* n = item == (Object*)0 ? root : (Node* ?)item;
    return n.kids.count();
}
```

The outline asks about the root first, then walks down through whatever you
return. There is no separate call for the root, because `0` means the root.

## Topics

[numberOfChildren](#numberofchildren) · [childOfItem](#childofitem) · [isExpandable](#isexpandable) · [valueForItem](#valueforitem) · [badgeForItem](#badgeforitem) · [isGroupItem](#isgroupitem) · [iconForItem](#iconforitem) · [heightOfItem, viewForItem, attributedValueForItem](#heightofitem-viewforitem-attributedvalueforitem) · [menuForItem](#menuforitem) · [outlineKey](#outlinekey)

### numberOfChildren

```c
i32 numberOfChildren(UXOutlineView* o, Object* item)
```

How many children `item` has, or the root's children when `item` is `0`.

### childOfItem

```c
Object* childOfItem(UXOutlineView* o, Object* item, i32 i)
```

The i'th child, in display order. Sort a level here; the outline does not
sort.

### isExpandable

```c
bool isExpandable(UXOutlineView* o, Object* item)
```

Whether this item can be opened.

**This is separate from [`numberOfChildren`](#numberofchildren).** A
node can be expandable *before* its children are known, so a lazily loaded
tree can show a disclosure triangle without fetching anything first.
A directory that has not been read yet answers `true` here and does its work in
`numberOfChildren` when the user opens it.

For an eagerly loaded model the implementation is
`n.kids.count() > 0`.

### valueForItem

```c
u8* valueForItem(UXOutlineView* o, Object* item, i32 col)
```

The text for one item in one column. Like a table's cell, this returns
**text**, so formatting belongs here.

`item` is never `0` for a real row, so a null check is only needed if your
model can contain one.

### badgeForItem

```c
optional u8* badgeForItem(UXOutlineView* o, Object* item)
```

A row's badge in the [source-list look](/versions/1.1/compiler/api/uxkit/uxoutlineview/#setsourcelist),
such as an unread count. It is drawn in a pill at the row's right. Return `0`
or `""` for no badge.

### isGroupItem

```c
optional bool isGroupItem(UXOutlineView* o, Object* item)
```

Whether a row is a group heading in the source-list look, such as
"Favourites" or an account. A heading is drawn small and bold. It is never
selected: a click opens or closes it.

### iconForItem

```c
optional u8* iconForItem(UXOutlineView* o, Object* item)
```

The name of the [`UXIcon`](/versions/1.1/compiler/api/uxkit/uxicon/) shown in front of a
row's title in the source-list look, or `0` for none. Group headings show no
icon.

### heightOfItem, viewForItem, attributedValueForItem

```c
optional i16 heightOfItem(UXOutlineView* o, Object* item)
optional UXView* viewForItem(UXOutlineView* o, Object* item, i32 col, UXView* reuse)
optional AttributedString* attributedValueForItem(UXOutlineView* o, Object* item, i32 col)
```

An item's own row height, a view for its cell, and styled text for its cell.
They work as the table's
[`heightOfRow`](/versions/1.1/compiler/api/uxkit/uxtabledatasource/#heightofrow),
[`viewForCell`](/versions/1.1/compiler/api/uxkit/uxtabledatasource/#viewforcell) and
[`attributedValueForCell`](/versions/1.1/compiler/api/uxkit/uxtabledatasource/#attributedvalueforcell)
do, by item rather than row.

The native outlines on macOS and Linux draw them as their tables do: a cell
with a view or styled text is a native cell the toolkit draws into, and items
take their own heights, including the rows the user reveals by opening an item.
The tree view on Windows draws such cells over their labels too, but it has one
item height, so items of their own heights all take the tallest.

### menuForItem

```c
optional UXMenu* menuForItem(UXOutlineView* o, Object* item)
```

An item's context menu, or 0 for none, as a table's
[`menuForRow`](/versions/1.1/compiler/api/uxkit/uxtabledatasource/#menuforrow): shown on a
secondary click (a long press on iOS and Android) with the item selected
first, or for the selected item from the keyboard, on every platform the same
way.

### outlineKey

```c
optional bool outlineKey(UXOutlineView* o, UXEvent* e)
```

A key while the outline has the keyboard; true when you took it. Asked first,
then the table delegate's
[`tableKey`](/versions/1.1/compiler/api/uxkit/uxtabledelegate/#tablekey), then the
outline's `keyDown`, then the platform's own handling, as for a table.

## See also

- [Tables, outlines and data sources](/versions/1.1/compiler/api/uxkit/guide-tables/): a
  working outline alongside a table
- [`UXOutlineView`](/versions/1.1/compiler/api/uxkit/uxoutlineview/): expansion state and
  indentation
- [`UXOutlineNode`](/versions/1.1/compiler/api/uxkit/uxoutlinenode/): the outline's own
  per-row bookkeeping
- [`UXTableDataSource`](/versions/1.1/compiler/api/uxkit/uxtabledatasource/): the flat
  equivalent
