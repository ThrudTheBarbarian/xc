---
title: UXAxes3D
description: "A box round a 3-D model with three labelled axes and the app's own ticks, for a UXModelView."
slug: versions/1.1/compiler/api/uxkit/uxaxes3d
banner:
  content: 'This is the documentation for xc 1.1. <a href="/compiler/">The current documentation</a> describes the newest version.'
pagefind: false
---

`UXAxes3D` puts a box round the model in a
[`UXModelView`](/versions/1.1/compiler/api/uxkit/uxmodelview/). It has three labelled axes,
and ticks whose places and words the app supplies. It's what makes a surface
read as a plot.

```c
#import "UXModelView.xc"
```

## Overview

```c
UXAxes3D* ax = new UXAxes3D();
ax.setBounds(0, 10, 0, 10, -1, 1); // or none: the mesh's own bounds
ax.setLabel(0, (u8*)"x");
ax.addTick(0, 0.0, (u8*)"0");
ax.addTick(0, 5.0, (u8*)"5");
// ... the other axes
modelView.setAxes(ax);
```

**The axes.** Axes 0, 1 and 2 are the model's x, y and z, whichever of them is
[up](/versions/1.1/compiler/api/uxkit/uxmodelview/#setupaxis).

**The ticks are the app's.** The app supplies both where each tick goes and what
it says, such as a date or a value with its unit, so nothing here formats a
number. A tick outside the box is left out.

**What is drawn.** The three faces of the box farther from the eye are drawn
behind the model, with their edges and a grid line at each tick. Each axis's
tick labels and name go beside the box edge along that axis that is on the
box's outline and lowest on screen, or leftmost for the up axis. They sit just
outside the box, so they stay readable as the camera orbits.

**Pictures and text.** The far faces and the grid are part of the model view's
picture, so [`snapshot`](/versions/1.1/compiler/api/uxkit/uxmodelview/#snapshot) has them.
The labels are text the view draws over the picture, so the window and
[`renderAt`](/versions/1.1/compiler/api/uxkit/uxview/#renderat) show them, but `snapshot`
doesn't. [`labels`](#labels) says where each label goes, for an app that draws
its own.

## Topics

[setBounds](#setbounds) · [clearBounds](#clearbounds) · [setLabel](#setlabel) · [addTick](#addtick) · [setTicks](#setticks) · [clearTicks](#clearticks) · [setGrid](#setgrid) · [setColors](#setcolors) · [setTextSize](#settextsize) · [labels](#labels)

### setBounds

```c
void setBounds(double x0, double x1, double y0, double y1, double z0, double z1)
```

The box, in model units. Without it the box is the mesh's own bounds. The model
view frames the box and the mesh together.

### clearBounds

```c
void clearBounds(void)
```

Back to the mesh's bounds.

### setLabel

```c
void setLabel(i32 axis, u8* text)
```

The axis's name, drawn beyond its tick labels. Nil removes it.

### addTick

```c
void addTick(i32 axis, double at, u8* text)
```

A tick at `at` on `axis`, labelled `text`. An empty `text` gives a grid line
with no label.

### setTicks

```c
void setTicks(i32 axis, double* at, u8** text, i32 n)
```

Replaces an axis's ticks with `n` at once. A nil `text` gives grid lines only.

### clearTicks

```c
void clearTicks(i32 axis)
```

### setGrid

```c
void setGrid(bool on)
```

Grid lines at the ticks on the far faces; on by default.

### setColors

```c
void setColors(u32 box, u32 grid, u32 text)
```

The edges, the grid lines and the labels, as `0xAARRGGBB`.

### setTextSize

```c
void setTextSize(i32 points)
```

The labels' size; 11 by default.

### labels

```c
Array<UXAxisLabel>* labels(UXMesh* m, UXModelCamera* cam, i32 w, i32 h)
```

Where each tick label and axis name goes for this mesh, camera and view size. Each
`UXAxisLabel` has its `text`, its `axis`, whether it `isName`, an anchor point
`x`, `y` in view pixels, and its alignment there: `alignH` 0 starts at the
point, 1 is centred on it, 2 ends at it; `alignV` 0 has its top there, 1 its
middle, 2 its bottom.
