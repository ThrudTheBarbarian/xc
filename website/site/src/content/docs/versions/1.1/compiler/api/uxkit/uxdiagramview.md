---
title: UXDiagramView
description: "A UXDiagram drawn: zoom and pan, a selection, a delegate for clicks and context menus, accessibility, and PNG, SVG and PDF export, the same on every backend."
slug: versions/1.1/compiler/api/uxkit/uxdiagramview
banner:
  content: 'This is the documentation for xc 1.1. <a href="/compiler/">The current documentation</a> describes the newest version.'
pagefind: false
---

`UXDiagramView` draws a [`UXDiagram`](/versions/1.1/compiler/api/uxkit/uxdiagram/). It is a
drawn view: every outline, route, head and word goes through
[`UXGraphics`](/versions/1.1/compiler/api/uxkit/uxgraphics/) (stroked and filled by
[`UXPainter`](/versions/1.1/compiler/api/uxkit/uxpainter/)), so a diagram is the same picture
on AppKit, Win32, GTK, iOS, Android and the web.

```c
UXDiagramView* v = new UXDiagramView();
content.addSubview(v, UXGeom.make(0, 0, 600, 400));
v.setDiagram(d);
v.delegate = (UXDiagramViewDelegate*)self;
v.zoomToFit();
```

## Overview

| Input | What it does |
|---|---|
| Pinch, Command or Control with the wheel | Zoom, keeping the point under the pointer still |
| `+` and `-` | Zoom in and out by a quarter |
| `0` | Zoom to fit |
| The wheel, a drag on empty space, the arrow keys | Pan |
| A click | Selects the shape or connector under it (a ring shows it); on empty space, nothing |
| A second click on the same element within 400 ms | A double-click, to the delegate |
| A secondary click | Selects what is under it, and the delegate's context menu |
| Escape | Nothing selected |

A screen reader reads each shape that has words as an element of its own, and
each connector between two shapes as "A to B" (with its label). Shapes without
words, such as a sequence diagram's activation bars, are not read.

**Export.** `toSVG()` works everywhere and keeps the words as text. `toPNG()` is
the view as it is drawn now, at its zoom and pan, read from the window. `toPDF()`
prints the SVG through `UXPrint` where the
backend prints HTML to a file (AppKit, GTK); on the web the browser's own print
dialog saves PDFs, so print the SVG there.

## Topics

[setDiagram](#setdiagram) · [delegate](#delegate) · [zoom and pan](#zoom-and-pan) · [zoomToFit](#zoomtofit) · [select / selectedId](#select--selectedid) · [hitAt / idAtView](#hitat--idatview) · [toViewX / toDiagramX](#toviewx--todiagramx) · [toSVG](#tosvg) · [toPNG / snapshot](#topng--snapshot) · [toPDF](#topdf) · [In a form](#in-a-form)

### setDiagram

```c
void setDiagram(UXDiagram* d)
```

Shows this diagram (nothing selected). Change the diagram and call
`setNeedsDisplay` to draw it again.

### delegate

```c
UXDiagramViewDelegate* delegate;
```

Every method is optional:

```c
void diagramSelectionChanged(UXDiagramView* v, String* ident);   // nil: nothing selected
void diagramDoubleClicked(UXDiagramView* v, String* ident);
void diagramContextMenu(UXDiagramView* v, String* ident, i32 x, i32 y); // x, y in the window
```

### zoom and pan

```c
i32 zoom;                         // per mille: 1000 is 1:1
i32 minZoom;                      // 100
i32 maxZoom;                      // 8000
i32 panX;                         // the diagram point at the view's top left
i32 panY;
void zoomAt(i32 z, i32 vx, i32 vy)
void setZoom(i32 z)               // about the view's middle
void panBy(i32 viewDx, i32 viewDy)
```

### zoomToFit

```c
void zoomToFit(void)
```

The whole diagram in the view, centred, with a margin, never above 1:1.

### select / selectedId

```c
void select(u8* ident)
String* selectedId(void)
```

Selects the shape or connector with that identifier (nil: nothing), and tells
the delegate.

### hitAt / idAtView

```c
i32 hitAt(i32 vx, i32 vy, i32* index)
String* idAtView(i32 vx, i32 vy)
```

What is under a point in the view, at any zoom: as
[`UXDiagram.hitTest`](/versions/1.1/compiler/api/uxkit/uxdiagram/#hittest--idat), with a
tolerance of 5 view pixels for lines.

### toViewX / toDiagramX

```c
i32 toViewX(i32 dx)
i32 toViewY(i32 dy)
i32 toDiagramX(i32 vx)
i32 toDiagramY(i32 vy)
```

Between diagram and view coordinates at the current zoom and pan.

### toSVG

```c
String* toSVG(void)
```

The diagram as SVG.

### toPNG / snapshot

```c
Data* toPNG(void)
UXImage* snapshot(void)
```

The view as it is drawn now, from the window: nil when it is not on screen.

### toPDF

```c
bool toPDF(u8* path)
```

The diagram as a PDF at `path`, with the words as text: true where the backend
prints HTML to a file.

### In a form

A form can place a `UXDiagramView` by its class name. The owner gives it its
diagram in code.
