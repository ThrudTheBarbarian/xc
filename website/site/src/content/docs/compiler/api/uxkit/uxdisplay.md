---
title: UXDisplay
description: "A display the app can cover or place a window on: its frame in screen coordinates and whether it is the primary display."
---

`UXDisplay` is one entry of
[`UXApplication.displays()`](/compiler/api/uxkit/uxapplication/): a display the
app can cover or place a window on.

```c
#use <UXKit>            // or #import "UXApplication.xc"
```

## Overview

```c
Array* ds = app.displays();
for (u32 i = (u32)0; i < ds.count(); i = i + (u32)1)
    {
    UXDisplay* d = (UXDisplay* ?)ds.get(i);
    Stdio.printf("display %u: %d,%d %dx%d primary=%d\n", i, (i32)d.x, (i32)d.y, (i32)d.w, (i32)d.h, d.primary ? (i32)1 : (i32)0);
    }
```

The frame is in the same screen coordinates as
[`UXWindow`](/compiler/api/uxkit/uxwindow/) frames: `x` to the right, and `y`
**down** from the top edge of the primary display, across the whole desktop. A
display left of or above the primary one has a negative `x` or `y`.

The list comes from the platform: `NSScreen.screens` on macOS,
`EnumDisplayMonitors` on Windows, `gdk_display_get_monitors` on GTK. Where the
platform does not list displays, the app answers one display of the screen size
it booted with. The values are the platform's logical points or pixels, as
everywhere else in UXKit.

[`UXScreenSaver`](/compiler/api/uxkit/uxscreensaver/) opens one cover window on
each display it lists.

## Fields

```c
i32 x, y, w, h   // the display's frame, in screen coordinates (y down)
bool primary     // the display that holds the origin (the one with the menu bar on macOS)
```

## Topics

[displays](#displays)

### displays

```c
Array* displays(void)
```

On [`UXApplication`](/compiler/api/uxkit/uxapplication/): the displays, in the
platform's order, primary first. Each entry is a `UXDisplay`; a new array each
call.
