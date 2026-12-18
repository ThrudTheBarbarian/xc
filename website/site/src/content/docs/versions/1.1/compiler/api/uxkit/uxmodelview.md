---
title: UXModelView
description: "A view that shows a 3-D mesh: orbit, zoom and pan it, shaded or wireframe, with GL where the backend has it."
slug: versions/1.1/compiler/api/uxkit/uxmodelview
banner:
  content: 'This is the documentation for xc 1.1. <a href="/compiler/">The current documentation</a> describes the newest version.'
pagefind: false
---

`UXModelView` shows a [`UXMesh`](/versions/1.1/compiler/api/uxkit/uxmesh/) in three
dimensions. The user orbits, zooms and pans it; the app chooses shaded or
wireframe, one or two lights, and the colours. It draws with GL where the
backend has it, and with UXKit's own renderer everywhere else, and both draw the
same picture.

```c
#import "UXModelView.xc"
```

A program that uses it links its platform's GL library, as any program that uses
[`UXGL`](/versions/1.1/compiler/api/uxkit/uxgl/) does: `-framework OpenGL` on macOS,
`-framework OpenGLES` on iOS, `--needed libGLESv3.so` on Android, and `-lGL` on
Linux. Windows and the web need nothing more. On iOS, leaving out
`-framework OpenGLES` still links, but the app crashes at launch on
`_glCreateShader`.

## Overview

```c
UXModelView* mv = new UXModelView();
parent.addSubview(mv, UXGeom.make(0, 0, 400, 300));
mv.setMesh(UXMesh.fromSTL(bytes, length, (u8*)"bracket.stl"));
UXImage* picture = mv.snapshot(); // e.g. a part kind's preview
```

**The pointer and the keys:**
- Drag to orbit.
- Shift-drag, or drag with the second or middle button, to pan.
- The wheel, a pinch, + and − zoom.
- The arrow keys orbit.
- 0 puts the camera back.

**The camera.** It looks at the centre of the model's bounding box, framing its
[`radius`](/versions/1.1/compiler/api/uxkit/uxmesh/#radius), from a three-quarter view above
the front and right. Its yaw, pitch, zoom and pan are a `UXModelCamera`, which
[`currentCamera`](#currentcamera) returns and [`setCamera`](#setcamera) copies in.
[`onCameraChange`](#oncamerachange) hears each move.

**The light.** A key light from the upper left and a fill light from the right,
both in camera space, so the model stays lit as it turns, plus ambient light. One
light is the key alone. Flat shading gives each triangle one shade; smooth shading
averages the normals at each shared corner.

**GL or not.** The view starts drawn by UXKit's renderer. On a backend with GL,
it moves to GL at its first change while in a window: a mesh, a style or a frame
set. The GL path is given the same screen-space triangles and corner colours the
renderer computes, the faces that look at the viewer sorted far to near, so it
needs no depth buffer and differs from the renderer only where the GPU samples
triangle edges. A context too old for vertex arrays (GL 2) keeps the renderer.

**Snapshots.** [`snapshot`](#snapshot) is always the renderer's picture at the
view's size. It is the same on every target to the bit, and needs no window,
which is what a part kind wants for its preview picture. [`glFrame`](#glframe) is
GL's own last frame.

**Plots.** A surface z = f(x, y) reads as a plot with these:
- its corners [coloured by height](/versions/1.1/compiler/api/uxkit/uxmesh/#colorbyheight);
- both sides drawn, with [`setTwoSided`](#settwosided);
- z up, with [`setUpAxis`](#setupaxis);
- a corner view from above, with [`setViewAngles`](#setviewangles);
- an [axes box](/versions/1.1/compiler/api/uxkit/uxaxes3d/), with [`setAxes`](#setaxes).

```c
m.colorByHeight(UXColorMap.viridis(), 2, zMin, zMax);
mv.setMesh(m);
mv.setTwoSided(true);
mv.setUpAxis(2);
mv.setViewAngles(-135.0, 30.0); // 0 and resetCamera come back here
UXAxes3D* ax = new UXAxes3D();
ax.setLabel(0, (u8*)"x");
ax.addTick(0, 0.0, (u8*)"0");
// ...
mv.setAxes(ax);
```

The box's far faces and grid are part of the picture. Its labels are text the
view draws over the picture, so a view with axes draws with UXKit's renderer on
every backend, and the text always lies over what it labels.

**Accessibility.** The view is an image whose label is the model's name,
triangle count and size: "bracket.stl, 12 triangles, 40 × 12.5 × 8".

## Example: a part kind for STL files

The view and the mesh carry no file types of their own. A part kind for a
[`UXDocView`](/versions/1.1/compiler/api/uxkit/uxdocview/) is a few lines:

```c
class STLKind : Object<UXPartKind>
    {
    u8* partType(void) { return (u8*)"model/stl"; }
    u8* partName(void) { return (u8*)"3-D model"; }
    UXView* makePartView(Data* source, bool editable)
        {
        UXModelView* mv = new UXModelView();
        mv.setMesh(UXMesh.fromSTL(source.bytes(), (i32)source.length(), (u8*)"model.stl"));
        return mv;
        }
    UXImage* partPreview(UXView* v, i32 w, i32 h)
        {
        return ((UXModelView*)v).snapshotAt(w, h);
        }
    }
```

## Topics

[setMesh](#setmesh) · [currentMesh](#currentmesh) · [setWireframe](#setwireframe) · [setSmooth](#setsmooth) · [setLights](#setlights) · [setBackgroundColour](#setbackgroundcolour) · [setPartColour](#setpartcolour) · [setLineColour](#setlinecolour) · [currentStyle](#currentstyle) · [currentCamera](#currentcamera) · [setCamera](#setcamera) · [resetCamera](#resetcamera) · [setViewAngles](#setviewangles) · [setUpAxis](#setupaxis) · [setTwoSided](#settwosided) · [setAxes](#setaxes) · [currentAxes](#currentaxes) · [axesChanged](#axeschanged) · [axisLabels](#axislabels) · [onCameraChange](#oncamerachange) · [snapshot](#snapshot) · [snapshotAt](#snapshotat) · [glFrame](#glframe) · [drawsWithGL](#drawswithgl)

### setMesh

```c
void setMesh(UXMesh* m)
```

Shows `m` (nil for nothing), puts the camera back and updates the label.

### currentMesh

```c
UXMesh* currentMesh(void)
```

### setWireframe

```c
void setWireframe(bool on)
```

The edges of the faces that look at the viewer, in the line colour, instead of
shaded faces.

### setSmooth

```c
void setSmooth(bool on)
```

Smooth shading: each corner's normal averaged over the triangles that share it.

### setLights

```c
void setLights(i32 n)
```

1 (the key light) or 2 (key and fill).

### setBackgroundColour

```c
void setBackgroundColour(u32 argb)
```

Colours are `0xAARRGGBB`.

### setPartColour

```c
void setPartColour(u32 argb)
```

### setLineColour

```c
void setLineColour(u32 argb)
```

### currentStyle

```c
UXModelStyle* currentStyle(void)
```

The colours, shading and lights, as one object.

### currentCamera

```c
UXModelCamera* currentCamera(void)
```

### setCamera

```c
void setCamera(UXModelCamera* c)
```

Copies the camera in: the yaw, pitch, zoom and pan of another view, or a saved one.

### resetCamera

```c
void resetCamera(void)
```

Back to the start angles, at zoom 1 with no pan.

### setViewAngles

```c
void setViewAngles(double azimuth, double elevation)
```

Where the camera starts, and where [`resetCamera`](#resetcamera) and the 0 key
put it back. The azimuth turns about the up axis and the elevation is above the
horizontal, both in degrees; a positive elevation looks down on the model, kept
within ±89. The default is a three-quarter view from above, about 34 and 26.
Moves the camera there now.

### setUpAxis

```c
void setUpAxis(i32 axis)
```

The model's up axis: 1 for y (the default, as STL parts are drawn), or 2 for z,
for a surface z = f(x, y). With z up, x runs right and y away from the viewer at
azimuth 0.

### setTwoSided

```c
void setTwoSided(bool on)
```

Draws the faces that look away too, lit as if turned to the viewer: an open sheet
seen from either side.

### setAxes

```c
void setAxes(UXAxes3D* ax)
```

A [`UXAxes3D`](/versions/1.1/compiler/api/uxkit/uxaxes3d/) box round the model, or nil for
none. The view keeps the object; after changing its ticks, call
[`axesChanged`](#axeschanged).

### currentAxes

```c
UXAxes3D* currentAxes(void)
```

### axesChanged

```c
void axesChanged(void)
```

Draws the axes again after the app has changed them.

### axisLabels

```c
Array<UXAxisLabel>* axisLabels(void)
```

Where the view draws each tick label and axis name at its size now.

### onCameraChange

```c
callback onCameraChange void(UXModelView* v);
```

Called after each move the user makes.

### snapshot

```c
UXImage* snapshot(void)
```

The renderer's picture at the view's size.

### snapshotAt

```c
UXImage* snapshotAt(i32 w, i32 h)
```

The renderer's picture at any size.

### glFrame

```c
UXImage* glFrame(void)
```

GL's last frame at the drawable's size, or nil when the view isn't drawing with GL.

### drawsWithGL

```c
bool drawsWithGL(void)
```
