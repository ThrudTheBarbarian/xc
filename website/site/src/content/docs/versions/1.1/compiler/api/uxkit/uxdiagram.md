---
title: UXDiagram
description: "A diagram as a model: shapes with words, connectors with heads and labels, text fitted to boxes, hit testing, layout from UXGraphLayout or UXSequenceLayout, and SVG."
slug: versions/1.1/compiler/api/uxkit/uxdiagram
banner:
  content: 'This is the documentation for xc 1.1. <a href="/compiler/">The current documentation</a> describes the newest version.'
pagefind: false
---

`UXDiagram` holds a diagram: shapes with words in them, and connectors between
them. Everything about it that is arithmetic lives here: fitting words to a box,
arrowheads, hit testing, building one from a layout, and writing it as SVG.
[`UXDiagramView`](/versions/1.1/compiler/api/uxkit/uxdiagramview/) draws it.

```c
UXDiagram* d = new UXDiagram();
d.addShape((u8*)"silo", UX_DIAGRAM_CYLINDER, 0, 0, 0, 0, (u8*)"Silo A");
d.addShape((u8*)"mill", UX_DIAGRAM_RECT, 0, 0, 0, 0, (u8*)"Raw mill");
d.addShape((u8*)"kiln", UX_DIAGRAM_ROUNDED, 0, 0, 0, 0, (u8*)"Kiln 2");
d.addConnector((u8*)"f1", (u8*)"silo", (u8*)"mill");
UXDiagramConnector* c = d.addConnector((u8*)"f2", (u8*)"mill", (u8*)"kiln");
c.label = String.withCString((u8*)"raw meal");
d.sizeShapesForText(140);                     // each box as big as its words
d.layoutAsGraph(UX_GRAPH_LEFT_RIGHT, UX_DIAGRAM_CURVED);
String* svg = d.toSVG();
```

## Overview

Every shape and connector carries your identifier and your words, and nothing
else is assumed about what the diagram shows. Coordinates are whole pixels at
zoom 1, with y downwards.

**Shapes** (`UX_DIAGRAM_*`): `RECT`, `ROUNDED`, `ELLIPSE`, `DIAMOND`,
`PARALLELOGRAM`, `CYLINDER`, `NOTE` (a folded corner), `TEXT` (words only) and
`FRAME` (an outline with its words in a tab at the top left, for a group or a
sequence diagram's fragment). Each has a fill, a stroke, a stroke width, a dash,
a text colour, a largest and a smallest font size, and a padding.

**Words fitted to the box**: wrapped at spaces (and at `\n`), centred, and set at
the largest size, from `fontSize` down to `minFontSize`, at which every line
fits. If they still do not fit at the smallest size, as many lines as fit are
kept and the last ends with an ellipsis; a single word wider than the box is cut
short the same way. Words are not broken between letters.

**Connectors** have a route read one of three ways: `UX_DIAGRAM_STRAIGHT` (a
polyline), `UX_DIAGRAM_ORTHO` (horizontal and vertical legs) or
`UX_DIAGRAM_CURVED` (a cubic Bézier spline, `p0 c1 c2 p1 c1 c2 p2 …`). Each end
takes a head, `UX_DIAGRAM_HEAD_NONE`, `_OPEN` (a V), `_FILLED`, `_DIAMOND` or
`_CIRCLE`, and the line stops under a filled head so it does not show through.
A label sits where you put it, or at the middle of the route.

**Measuring words**: with the driver where there is one, else a fixed estimate
(0.55 em a character) that is the same on every target. Set `measure` to use
your own.

## Topics

[addShape](#addshape) · [addConnector](#addconnector) · [shape / connector](#shape--connector) · [setText](#settext) · [fitText](#fittext) · [sizeForText / sizeShapesForText](#sizefortext--sizeshapesfortext) · [connectStraight](#connectstraight) · [layoutAsGraph](#layoutasgraph) · [applyGraphLayout](#applygraphlayout) · [fromSequenceLayout](#fromsequencelayout) · [hitTest / idAt](#hittest--idat) · [bounds / normalise](#bounds--normalise) · [toSVG](#tosvg) · [arrowHead](#arrowhead) · [UXDiagramShape](#uxdiagramshape) · [UXDiagramConnector](#uxdiagramconnector) · [UXDiagramFit](#uxdiagramfit)

### addShape

```c
UXDiagramShape* addShape(u8* ident, i32 kind, i32 x, i32 y, i32 w, i32 h, u8* text)
```

Adds a shape with your identifier and words. A `TEXT` shape starts with no fill
or stroke, a `FRAME` with no fill, and a `NOTE` with a pale yellow fill.

### addConnector

```c
UXDiagramConnector* addConnector(u8* ident, u8* from, u8* to)
```

Adds a connector between two shapes, by identifier (either may be empty, for a
free line). Its route is empty until you add points, call `connectStraight`, or
lay the diagram out.

### shape / connector

```c
UXDiagramShape* shape(u8* ident)
UXDiagramConnector* connector(u8* ident)
```

The shape or connector with that identifier, or nil.

### setText

```c
bool setText(u8* ident, u8* text)
```

Sets the words of the shape (or the label of the connector) with that
identifier. A layout gives only identifiers, so a diagram built from one names
its elements this way.

### fitText

```c
UXDiagramFit* fitText(String* text, i32 w, i32 h, i32 maxSize, i32 minSize)
```

The words set in a box `w` by `h`, as described above.

### sizeForText / sizeShapesForText

```c
void sizeForText(UXDiagramShape* s, i32 maxWidth)
void sizeShapesForText(i32 maxWidth)
```

Sizes a shape (or every shape) to its words at its own font size, wrapped at
most `maxWidth` wide, allowing for what its outline takes: a diamond's words sit
in its middle half, an ellipse's in the box inside it.

### connectStraight

```c
void connectStraight(UXDiagramConnector* c)
```

A straight route between the two shapes' outlines, along the line between their
centres.

### layoutAsGraph

```c
UXGraphLayout* layoutAsGraph(i32 direction, i32 route)
```

Lays the shapes and connectors out with
[`UXGraphLayout`](/versions/1.1/compiler/api/uxkit/uxgraphlayout/), each shape at its own
size (labels too), and takes its positions and its routes of kind `route`.
`direction` is `UX_GRAPH_TOP_DOWN` or `UX_GRAPH_LEFT_RIGHT`. Returns the layout,
for its crossings and size.

### applyGraphLayout

```c
void applyGraphLayout(UXGraphLayout* L, i32 route)
```

Takes positions and routes from a layout you ran yourself, matching nodes and
edges by identifier. A node with no shape becomes a rectangle, and an edge with
no connector becomes one.

### fromSequenceLayout

```c
static UXDiagram* fromSequenceLayout(UXSequenceLayout* S)
```

A sequence diagram from a laid-out
[`UXSequenceLayout`](/versions/1.1/compiler/api/uxkit/uxsequencelayout/): a box per
participant with a dashed lifeline (`ident#life`), a bar per activation
(`ident#act0`, …), an arrow per message (a loop for a self-message) and a frame
per fragment. Each element's words start as its identifier; rename them with
`setText`.

### hitTest / idAt

```c
i32 hitTest(i32 x, i32 y, i32 tolerance, i32* index)
String* idAt(i32 x, i32 y, i32 tolerance)
```

What is at a point: the topmost shape whose outline holds it (an ellipse,
diamond or parallelogram by its own outline, not its box), else the nearest
connector within `tolerance` pixels of its route (a curve along the curve), else
a frame by its edge or tab. `hitTest` returns `UX_DIAGRAM_HIT_SHAPE`,
`UX_DIAGRAM_HIT_CONNECTOR` or `UX_DIAGRAM_HIT_NONE` and the index; `idAt` returns
the identifier, or nil.

### bounds / normalise

```c
UXRect bounds(void)
void normalise(i32 margin)
```

The box around every shape, route and label; `normalise` moves everything so it
starts at `margin`, `margin`.

### toSVG

```c
String* toSVG(void)
```

The diagram as an SVG document: the same outlines, routes, heads and words, each
element in a group with its identifier, the words as text (escaped), in fonts
that print as themselves (Helvetica Neue first).

### arrowHead

```c
static UXGraphInts* arrowHead(i32 kind, i32 px, i32 py, i32 qx, i32 qy, i32 len)
```

A head's outline at the tip `px`, `py`, coming from `qx`, `qy`: three points for
a filled triangle or an open V, four for a diamond, and a centre and radius for a
circle.

### UXDiagramShape

`ident`, `kind`, `x`, `y`, `w`, `h`, `text`, `fill` and `stroke` (`0xRRGGBB`, or
`UX_DIAGRAM_NONE`), `strokeWidth`, `dashOn` and `dashOff` (0 for solid),
`textColour`, `fontSize`, `minFontSize`, `padding`. `contains(x, y)` tests a
point against its outline.

### UXDiagramConnector

`ident`, `from`, `to`, `route`, `points` (a
[`UXGraphInts`](/versions/1.1/compiler/api/uxkit/uxgraphlayout/#uxgraphints) of x, y pairs),
`headStart`, `headEnd`, `label`, `labelX` and `labelY` (-1: at the middle),
`stroke`, `strokeWidth`, `dashOn`, `dashOff`, `textColour`, `fontSize`.
`polyline()` is the route with a curve flattened, for measuring.

### UXDiagramFit

`size` (the font size the words came out at), `lineHeight`, `lines` (an `Array`
of `String`), `line(i)`, `count()`, and `truncated` when words were left out.
