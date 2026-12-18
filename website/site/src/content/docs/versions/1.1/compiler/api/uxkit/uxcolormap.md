---
title: UXColorMap
description: "Values to colours: a scale from 0 to 1 through colour stops, for a heat map, a surface coloured by height, or a legend."
slug: versions/1.1/compiler/api/uxkit/uxcolormap
banner:
  content: 'This is the documentation for xc 1.1. <a href="/compiler/">The current documentation</a> describes the newest version.'
pagefind: false
---

`UXColorMap` turns numbers into colours. It is a run of colour stops spaced
evenly from 0 to 1, joined linearly. A heat map, a surface coloured by height
and a legend beside them all use the same map, so they agree.

```c
#import "UXColorMap.xc"
```

## Overview

```c
UXColorMap* cm = UXColorMap.viridis();
u32 c = cm.colorFor(z, zMin, zMax); // 0xAARRGGBB
u32 d = cm.colorAt(0.25);
```

**The maps.**
- `viridis`, `magma`, `inferno` and `plasma` are perceptually uniform: their
  lightness rises steadily, so they read in grey and for most colour-blind eyes.
- `cividis` is tuned for red-green colour blindness.
- `grey` runs from black to white.
- [`fromStops`](#fromstops) makes a map from an app's own colours.

Each standard map is ten evenly spaced stops from its published table.

**Out of range.** A value below the range gets the first stop and one above it
the last. NaN gets [`nanColor`](#setnancolor), mid grey unless the app sets it.

The arithmetic is plain IEEE double with no library calls, so a map gives the
same colours on every target.

## Topics

[viridis](#viridis) · [magma](#magma) · [inferno](#inferno) · [plasma](#plasma) · [cividis](#cividis) · [grey](#grey) · [named](#named) · [fromStops](#fromstops) · [colorAt](#colorat) · [colorFor](#colorfor) · [setNanColor](#setnancolor) · [stopCount](#stopcount) · [stop](#stop)

### viridis

```c
static UXColorMap* viridis(void)
```

Dark violet through blue and green to yellow.

### magma

```c
static UXColorMap* magma(void)
```

Black through purple and red to pale yellow.

### inferno

```c
static UXColorMap* inferno(void)
```

Black through purple, red and orange to pale yellow.

### plasma

```c
static UXColorMap* plasma(void)
```

Deep blue through purple and orange to yellow.

### cividis

```c
static UXColorMap* cividis(void)
```

Dark blue through grey to yellow, for red-green colour blindness.

### grey

```c
static UXColorMap* grey(void)
```

Black to white.

### named

```c
static UXColorMap* named(u8* name)
```

A standard map by name: `"viridis"`, `"magma"`, `"inferno"`, `"plasma"`,
`"cividis"`, or `"grey"` (or `"gray"`). Any other name gives nil.

### fromStops

```c
static UXColorMap* fromStops(u32* argb, i32 count)
```

A map from `count` colours of the app's own, spaced evenly and copied.

### colorAt

```c
u32 colorAt(double t)
```

The colour at `t` from 0 to 1, clamped, blended linearly in each channel
(alpha too) between the two stops around it.

### colorFor

```c
u32 colorFor(double v, double lo, double hi)
```

The colour for `v` on the range `lo`..`hi`, with `lo` at the first stop. A range
of no width gives the middle colour.

### setNanColor

```c
void setNanColor(u32 argb)
```

The colour NaN gets.

### stopCount

```c
i32 stopCount(void)
```

### stop

```c
u32 stop(i32 i)
```
