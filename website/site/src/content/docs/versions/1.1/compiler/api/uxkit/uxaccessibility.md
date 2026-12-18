---
title: UXAccessibility
description: "The system's accessibility settings an app follows: reduce motion, and spoken announcements."
slug: versions/1.1/compiler/api/uxkit/uxaccessibility
banner:
  content: 'This is the documentation for xc 1.1. <a href="/compiler/">The current documentation</a> describes the newest version.'
pagefind: false
---

`UXAccessibility` answers the system's accessibility settings that an app's own
drawing has to follow, and speaks announcements through the platform's screen
reader.

```c
#import "UXWindow.xc"
```

## Overview

```c
if (UXAccessibility.prefersReducedMotion())
    {
    // show a still picture instead of playing the animation
    }
NotificationCenter.shared().addObserver(self, &self.motionChanged,
    String.withCString(UXReducedMotionDidChangeNotification), nil);
```

Native controls follow the system's settings themselves. A view that animates
on its own, such as a chart that moves, a part that plays, or a transition the
app draws, asks `prefersReducedMotion` and shows a still picture when it's true.
It listens for `UXReducedMotionDidChangeNotification` to follow a change while
the app runs.

| Platform | The setting |
|---|---|
| macOS | System Settings, Accessibility, Display, Reduce motion |
| iOS | Settings, Accessibility, Motion, Reduce Motion |
| Windows | Settings, Accessibility, Visual effects, Animation effects off |
| Linux (GTK) | `gtk-enable-animations` off, which GNOME's Reduce animation sets |
| Web | the browser's `prefers-reduced-motion`, which passes on the system's setting |
| Android | Accessibility, Remove animations (animator duration scale 0) |

Where a platform has no such setting, the answer is false.

## Topics

[prefersReducedMotion](#prefersreducedmotion) · [setReducedMotionOverride](#setreducedmotionoverride) · [reducedMotionOverride](#reducedmotionoverride) · [reducedMotionChanged](#reducedmotionchanged) · [announce](#announce)

## Reduce motion

### prefersReducedMotion

```c
static bool prefersReducedMotion(void)
```

Whether the system asks apps to keep motion to a minimum. The answer is kept
between changes, so it's cheap enough to ask while drawing.

### setReducedMotionOverride

```c
static void setReducedMotionOverride(i32 mode)
```

The app's own answer in place of the system's: 0 the system's (the default), 1
motion allowed, 2 reduced. A Settings choice can use it, and so can a test or
an offscreen tour that needs a known answer. Any other value reads as 0.
`UXReducedMotionDidChangeNotification` is posted if the answer changes.

### reducedMotionOverride

```c
static i32 reducedMotionOverride(void)
```

The override as set: 0, 1 or 2.

### reducedMotionChanged

```c
static void reducedMotionChanged(void)
```

Asks again and, when the answer is new, posts
`UXReducedMotionDidChangeNotification`, with `"reduced"` in its user info. Each
backend calls it from the platform's own signal: the workspace's
display-options notification on macOS, UIKit's Reduce Motion notification on
iOS, `WM_SETTINGCHANGE` on Windows, the `gtk-enable-animations` notify on GTK,
the media query's change event on the web, and the activity resuming on
Android. An app doesn't normally call it.

## Announcements

### announce

```c
static void announce(u8* text)
```

Has the platform's screen reader speak `text` now, as a status message: an
operation finished, or a count changed.
