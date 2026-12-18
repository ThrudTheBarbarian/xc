---
title: UXStack
description: "A row or a column of views that lays itself out: spacing, insets, alignment across the stack and distribution along it, again whenever it is resized or a view in it changes."
slug: versions/1.1/compiler/api/uxkit/uxstack
banner:
  content: 'This is the documentation for xc 1.1. <a href="/compiler/">The current documentation</a> describes the newest version.'
pagefind: false
---

`UXStack` places its views in a row or a column. Each arranged view keeps
the size it was added with, and the stack positions them: `spacing` apart,
inside its insets, aligned across the stack and distributed along it. The
stack draws nothing.

It lays out again whenever its frame changes, whether through `setFrame` or
the window's springs-and-struts pass, and whenever a view is added,
inserted, removed, hidden or shown. A hidden view takes no room. Nested
stacks follow their parents.

```c
#use <UXKit>
```

## Overview

```c
UXStack* buttons = UXStack.row(8);
content.addSubview(buttons, UXGeom.make(0, 260, 400, 40));
buttons.setPadding(6);
buttons.setDistribution(UX_STACK_DIST_FILL);
buttons.addArrangedSubview(help, 80, 28);
buttons.addArrangedSubview(spacer, 0, 28);
buttons.addArrangedSubview(cancel, 80, 28);
buttons.addArrangedSubview(ok, 80, 28);
buttons.setGrows(spacer, true);
buttons.setAutoresizeMask(UX_FLEX_WIDTH | UX_ANCHOR_BOTTOM);
```

Help sits at the left and Cancel and OK at the right, because the spacer
takes the room left over. When the window widens, the stack widens with it
and the spacer takes the extra width.

The stack decides its views' frames, so an arranged view's own
autoresizing mask is cleared. The stack must already be in a view tree
before views are added to it, as with `addSubview`.

## Along the stack: distribution

| Constant | Placement |
|---|---|
| `UX_STACK_DIST_NATURAL` (default) | Each view at its own size, packed from the start |
| `UX_STACK_DIST_EQUAL` | The room after spacing shared equally |
| `UX_STACK_DIST_FILL` | Each view at its own size; the room left over goes to the views marked with `setGrows`, shared equally, or else to the last view |
| `UX_STACK_DIST_SPACED` | Each view at its own size, the first at the start and the last at the end, with equal gaps that are never less than `spacing` |

## Across the stack: alignment

| Constant | Placement |
|---|---|
| `UX_STACK_ALIGN_FILL` (default) | Each view as wide as the column (as tall as the row), inside the insets |
| `UX_STACK_ALIGN_START` | Each view at its own size, at the left (top) inset |
| `UX_STACK_ALIGN_CENTRE` | Each view at its own size, centred |
| `UX_STACK_ALIGN_END` | Each view at its own size, at the right (bottom) inset |

In a column, a view whose height depends on its width
([`preferredHeightFor`](/versions/1.1/compiler/api/uxkit/uxview/), as wrapped text does)
is as tall as it asks at the width it gets.

## In documents

In an rsc document, a box of class `UXStack` arranges its children in the
document's order, each at its designed size. Its attributes use the words of
a [JSON form](/versions/1.1/compiler/api/uxkit/guide-rsc/)'s stack:

| Attribute | Values |
|---|---|
| `axis` | `row` or `column` (the default) |
| `spacing` | pixels (8 by default) |
| `padding` | pixels, on every side |
| `insets` | `top,left,bottom,right`, in pixels |
| `align` | `fill` (the default), `start`, `centre`, `end` |
| `distribute` | `natural` (the default), `equal`, `fill`, `spaced` |

A child with the attribute `grow` set to `1` takes the room left over when
`distribute` is `fill`. A JSON form's `UXStack` is arranged by the form's
layout with the same arithmetic.

## Topics

**Making one** · [row](#row--column) · [column](#row--column)
**The arrangement** · [setAxis](#setaxis) · [setSpacing](#setspacing) · [setInsets](#setinsets) · [setPadding](#setpadding) · [setAlignment](#setalignment) · [setDistribution](#setdistribution)
**Arranged views** · [addArrangedSubview](#addarrangedsubview) · [insertArrangedSubview](#insertarrangedsubview) · [adoptArrangedSubview](#adoptarrangedsubview) · [removeArrangedSubview](#removearrangedsubview) · [arrangedCount](#arrangedcount--arrangedat) · [arrangedAt](#arrangedcount--arrangedat) · [setPreferredSize](#setpreferredsize) · [setGrows](#setgrows)
**Laying out** · [relayout](#relayout)

### row / column

```c
static UXStack* row(i32 spacing)
static UXStack* column(i32 spacing)
```

A stack along that axis with that spacing. `new UXStack()` is a column
with spacing 8.

### setAxis

```c
void setAxis(i32 a)
```

`UX_STACK_ROW` or `UX_STACK_COLUMN`.

### setSpacing

```c
void setSpacing(i32 s)
```

The gap between neighbouring views, in pixels.

### setInsets

```c
void setInsets(i32 top, i32 left, i32 bottom, i32 right)
```

The margins inside the stack's frame.

### setPadding

```c
void setPadding(i32 p)
```

The same inset on every side.

### setAlignment

```c
void setAlignment(i32 a)
```

Where each view sits across the stack: one of the `UX_STACK_ALIGN_`
constants.

### setDistribution

```c
void setDistribution(i32 d)
```

Where the room along the stack goes: one of the `UX_STACK_DIST_` constants.

### addArrangedSubview

```c
void addArrangedSubview(UXView* v, i32 w, i32 h)
```

Adds `v` as a subview at the end of the stack, asking for `w` by `h`. In a
row, `w` is its size along the stack and `h` its size across it; in a column,
the other way round.

### insertArrangedSubview

```c
void insertArrangedSubview(UXView* v, i32 w, i32 h, i32 at)
```

As `addArrangedSubview`, at position `at` (`0` is first; past the end
appends).

### adoptArrangedSubview

```c
void adoptArrangedSubview(UXView* v)
```

Arranges a view that is already a subview of the stack, asking for its
present size. The rsc loader uses it for a stack's designed children.

### removeArrangedSubview

```c
void removeArrangedSubview(UXView* v)
```

Stops arranging `v`. It stays a subview where it is; call
`removeFromSuperview` as well to take it away.

### arrangedCount / arrangedAt

```c
i32 arrangedCount(void)
UXView* arrangedAt(i32 i)
```

The arranged views in order, hidden ones included.

### setPreferredSize

```c
void setPreferredSize(UXView* v, i32 w, i32 h)
```

The size an arranged view asks for.

### setGrows

```c
void setGrows(UXView* v, bool g)
```

With `UX_STACK_DIST_FILL`, the views marked to grow share the room left
over.

### relayout

```c
void relayout(void)
```

Places the arranged views for the stack's present frame. The stack calls
it itself on every change; call it after changing something it cannot see,
such as a wrapping view's text.
