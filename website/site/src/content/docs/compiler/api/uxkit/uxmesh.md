---
title: UXMesh
description: "A triangle mesh read from STL, binary or ASCII: its triangles, their normals and its bounds."
---

`UXMesh` holds a triangle mesh: each triangle's three corners, a normal for each
triangle, and the bounding box. It reads STL files in either form, and is what a
[`UXModelView`](/compiler/api/uxkit/uxmodelview/) shows. Nothing in it draws.

```c
#import "UXMesh.xc"
```

## Overview

```c
UXMesh* m = UXMesh.fromSTL(bytes, length, (u8*)"bracket.stl");
if (m == nil) {
    // not an STL file, or a damaged one
}
Stdio.printf("%d triangles, %g x %g x %g\n", m.triangleCount(), m.width(), m.height(), m.depth());
```

**Binary or ASCII.** A binary STL is an 80-byte header, a 32-bit count and 50
bytes per triangle, so its length says exactly what it is. The length is checked
first, because a binary file may begin with the word `solid` too. Anything else
is read as ASCII (`solid … facet normal … outer loop`, three `vertex` lines,
`endloop`, `endfacet` … `endsolid`), with keywords in any case.

**Refused input.** `fromSTL` returns nil for a truncated binary file, text that
isn't STL, an ASCII facet cut short or holding a word that isn't a number, a
solid with no facets, and a corner that is NaN or infinite.

**Normals.** A file's normal is kept when it is close to unit length and points
the same way as the triangle's winding (counter-clockwise seen from outside, as
every STL writer means it). Otherwise, including the zero normals many writers
leave, it's computed from the winding.

The numbers are read by UXKit itself, not by the C library, so a file reads to the
same values on every target.

## Topics

[fromSTL](#fromstl) · [toBinarySTL](#tobinarystl) · [withCapacity](#withcapacity) · [addTriangle](#addtriangle) · [box](#box) · [sphere](#sphere) · [triangleCount](#trianglecount) · [vertex](#vertex) · [normal](#normal) · [width](#width) · [height](#height) · [depth](#depth) · [centreX](#centrex) · [centreY](#centrey) · [centreZ](#centrez) · [radius](#radius) · [computeNormals](#computenormals)

### fromSTL

```c
static UXMesh* fromSTL(u8* bytes, i32 len, u8* nm)
```

The mesh in an STL file's bytes, binary or ASCII, named `nm`; nil if it isn't one.

### toBinarySTL

```c
Data* toBinarySTL(void)
```

The mesh as a binary STL, with each triangle's normal.

### withCapacity

```c
static UXMesh* withCapacity(i32 triangles, u8* nm)
```

An empty mesh with room for `triangles`, for building one in code.

### addTriangle

```c
void addTriangle(double x0, double y0, double z0, double x1, double y1, double z1, double x2, double y2, double z2)
```

Adds a triangle, its corners counter-clockwise seen from outside; its normal and
the bounds follow. The mesh must have been made with room for it.

### box

```c
static UXMesh* box(double x0, double y0, double z0, double x1, double y1, double z1, u8* nm)
```

An axis-aligned box: 12 triangles, wound outwards.

### sphere

```c
static UXMesh* sphere(double r, i32 levels, u8* nm)
```

A sphere of radius `r` round the origin: an octahedron split `levels` times,
8 × 4^levels triangles.

### triangleCount

```c
i32 triangleCount(void)
```

### vertex

```c
double vertex(i32 t, i32 c, i32 a)
```

Triangle `t`'s corner `c` (0–2), axis `a` (0–2 for x, y, z).

### normal

```c
double normal(i32 t, i32 a)
```

Triangle `t`'s unit normal, axis `a`. A degenerate triangle's is 0, 0, 0.

### width

```c
double width(void)
```

The bounding box along x. [`height`](#height) and [`depth`](#depth) are along y
and z.

### height

```c
double height(void)
```

### depth

```c
double depth(void)
```

### centreX

```c
double centreX(void)
```

The bounding box's centre; [`centreY`](#centrey) and [`centreZ`](#centrez) likewise.

### centreY

```c
double centreY(void)
```

### centreZ

```c
double centreZ(void)
```

### radius

```c
double radius(void)
```

Half the bounding box's diagonal: a sphere round the centre that holds the whole
model. The camera of a [`UXModelView`](/compiler/api/uxkit/uxmodelview/) frames it.

### computeNormals

```c
void computeNormals(void)
```

Recomputes every normal from its triangle's winding.
