---
title: UXFoldView
description: "A collapsible container whose open and close is an animated fold: a header, clipped content, layout callbacks and reduced-motion support."
---

`UXFoldView` is a collapsible container with a header row (chevron, title and an
optional preview) over a clipped content view. Opening and closing changes its
height smoothly and calls its `onLayout` callback on every change, so the views
below (or a scroll view's document height) can reflow.

```c
#import "UXFoldView.xc"

UXFoldView* fold = new UXFoldView();
fold.setTitle((u8*)"Source spreadsheet");
fold.setPreview((u8*)"3 columns");
fold.setContentHeight((i32)180);
fold.content.addSubview(sheet, UXGeom.make((i16)0, (i16)0, (i16)320, (i16)180));
fold.onLayout = &self.onFoldHeight;   // reflow the parent or the scroll document
fold.setAction(&self.onFoldChanged);  // fires after a user toggle
parent.addSubview(fold, UXGeom.make((i16)0, (i16)0, (i16)320, (i16)208));
```

Clicking the header (or Space, Return, Left/Right when it has the keyboard)
toggles it. The user's toggle fires the action; `setExpanded` does not.

`preferredHeightFor(w)` returns the header plus the visible body height, so a
[`UXStack`](/compiler/api/uxkit/uxstack/) or a JSON form laying the fold out by
rules follows it: call `stack.relayout()` or `UXRscInstance.relayout()` from
`onLayout`. When `UXAccessibility.prefersReducedMotion()` is true, or
`setAnimated(false)` was called, it jumps to the end state instead of animating.

The content is hidden from a screen reader while closed. The header reads as a
button whose accessibility value is `"expanded"` or `"collapsed"`.

## Methods

### `setContent(UXView* v)`

Replaces the body. The default is a plain `UXView` in `content`.

### `setContentHeight(i32 h)`

Sets the body's height when open. While closed the view is only the header
high; `preferredHeightFor` reports the current visible height during a fold.

### `setHeaderHeight(i32 h)` / `headerSize()`

The header strip's height (default 28, at least 12).

### `setPreview(u8* s)` / `preview()`

Words shown in the header after the title; nil or empty removes them.

### `setExpanded(bool on)` / `isExpanded()`

Opens or closes at once, without animating and without firing the action.

### `setAnimated(bool on)` / `isAnimated()`

Whether a user toggle animates (default true). Reduced motion still wins.

### `setDuration(i32 ms)` / `setEasing(i32 mode)`

The fold's animation time (default 180 ms) and `UXAnimation` easing curve
(default `UX_EASE_IN_OUT`).

### `toggle()`

The user's toggle: animates, hides or shows the content, and fires the action.

### `onLayout`

A `callback void(void)` called whenever the height changes, including every
animation tick.

### `preferredHeightFor(i32 w)`

The header plus the visible body height; used by stacks and forms that lay out
views from their preferred heights.
