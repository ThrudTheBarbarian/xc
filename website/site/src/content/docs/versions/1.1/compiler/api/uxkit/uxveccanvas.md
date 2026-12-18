---
title: UXVecCanvas
description: "A drawing kept as filled polygons and text, drawn on the screen, written as SVG and rasterized to the same image bytes on every target."
slug: versions/1.1/compiler/api/uxkit/uxveccanvas
banner:
  content: 'This is the documentation for xc 1.1. <a href="/compiler/">The current documentation</a> describes the newest version.'
pagefind: false
---

`UXVecCanvas` holds a drawing as a list of filled polygons and lines of text,
in fixed point (16 units a pixel, `UXV`). It draws through `UXGraphics` on the
screen, writes itself as an SVG, and rasterizes itself into a `UXImage` with
an integer rasterizer of its own (16 samples a pixel), so an image of it is
the same bytes on every target. [`UXStaffView`](/versions/1.1/compiler/api/uxkit/uxstaffview/)
and [`UXChessBoardView`](/versions/1.1/compiler/api/uxkit/uxchessboardview/) are built on it.

Each polygon is one contour, filled in order: a hollow shape is a dark shape
with a light one drawn over it. Text uses the backend's font on the screen
and in an SVG, and a built-in 5x7 face in an image.

```c
#import "UXVecCanvas.xc"
```

```c
UXVecCanvas* c = UXVecCanvas.make(100, 60);
c.rect(10 * UXV, 10 * UXV, 40 * UXV, 20 * UXV, 0xFF3060C0);
c.ellipse(70 * UXV, 30 * UXV, 20 * UXV, 12 * UXV, 4, 0xFFE04020);
c.text((u8*)"Hi", 10 * UXV, 40 * UXV, 12, 0, true, 0xFF000000);
String* svg = c.toSVG();
```

## Building

### make

```c
static UXVecCanvas* make(i32 w, i32 h)
```

A canvas in pixels; `background` is white (0xAARRGGBB).

### fillPolygon / rect / ellipse / disc

```c
void fillPolygon(UXVecInts* p, u32 c)
void rect(i32 x, i32 y, i32 w, i32 h, u32 c)
void ellipse(i32 cx, i32 cy, i32 rx, i32 ry, i32 rot, u32 c)
void disc(i32 cx, i32 cy, i32 r, u32 c)
```

Filled shapes, in fixed point and 0xAARRGGBB. An ellipse is turned by `rot`
64ths of a turn.

### line / stroke / cubic

```c
void line(i32 x0, i32 y0, i32 x1, i32 y1, i32 w, u32 c)
void stroke(UXVecInts* pts, i32 w, bool closed, u32 c)
static void cubic(UXVecInts* out, i32 x0, i32 y0, i32 x1, i32 y1, i32 x2, i32 y2, i32 x3, i32 y3)
```

A straight stroke `w` wide; a polyline or closed polygon stroked with rounded
joins; and a cubic Bézier appended to a point list as twelve points.

### text / textWidth

```c
void text(u8* s, i32 x, i32 y, i32 size, i32 anchor, bool bold, u32 c)
static i32 textWidth(u8* s, i32 size)
```

A line of text, its top at `y`, at `size` pixels; `x` is its left, centre or
right for `anchor` 0, 1 or 2. `textWidth` is the built-in face's width.

## Output

### draw

```c
void draw(UXGraphics* g, i32 ox, i32 oy)
```

The drawing on the screen, at a pixel offset: in a view's `drawRect`.

### toSVG / toImage

```c
String* toSVG(void)
UXImage* toImage(void)
```

An SVG of it, and an image of it.

### hashImage / hashString

```c
static u32 hashImage(UXImage* im)
static u32 hashString(String* s)
```

One number for an image's pixels or a string's bytes: for comparing drawings
across targets.
