---
title: UXStaffView
description: "A view showing a UXScore: music from ABC notation, laid out at the view's width, the same on every backend."
slug: versions/1.1/compiler/api/uxkit/uxstaffview
banner:
  content: 'This is the documentation for xc 1.1. <a href="/compiler/">The current documentation</a> describes the newest version.'
pagefind: false
---

`UXStaffView` shows a [`UXScore`](/versions/1.1/compiler/api/uxkit/uxscore/) laid out at
the view's width. It is drawn through `UXGraphics` from vector shapes, with no
music font, so it looks the same on every backend. A screen reader reads it as
its summary ("Air, 3/4, D major, 4 bars").

It draws what [`UXScore`](/versions/1.1/compiler/api/uxkit/uxscore/#what-it-reads) reads:
notes, rests, chords, ties, tuplets and beams; chord symbols and annotations;
decorations and dynamics; grace notes; slurs; first and second endings; lyrics,
verse under verse, centred under their notes; and several voices, a staff each
with their bars lined up, a group braced as a grand staff when `%%score` asks,
and two voices on one staff (by `&` or `%%score (S A)`) with stems up and down.

```c
#import "UXScore.xc"
```

```c
UXStaffView* v = new UXStaffView();
v.setABC((u8*)"T:Air\nM:3/4\nL:1/8\nK:D\nf2 ed cB|A4 F2|G2 E2 C2|D6|]\n");
content.addSubview(v, UXGeom.make((i16)10, (i16)10, (i16)640, (i16)v.preferredHeightFor(640)));
```

### setABC / setScore

```c
void setABC(u8* abc)
void setScore(UXScore* s)
```

The music to show. The accessibility label becomes the score's summary.

### setStaffSpace

```c
void setStaffSpace(i32 px)
```

Pixels between staff lines (8 by default, at least 4). Everything scales with it.

### preferredHeightFor

```c
i32 preferredHeightFor(i32 w)
```

The height the score takes at a width: give the view that height.

### toSVG / toImage / toPNG

```c
String* toSVG(i32 w)
UXImage* toImage(i32 w)
Data* toPNG(i32 w)
```

The score at a width as an SVG, an image or a PNG. The image and the PNG are
the same bytes on every target.
