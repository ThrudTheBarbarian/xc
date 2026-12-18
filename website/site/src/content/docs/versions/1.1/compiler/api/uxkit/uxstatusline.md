---
title: UXStatusLine
description: "A status line: a message, an optional determinate or indeterminate progress bar, and an optional Cancel button, updated from any thread."
slug: versions/1.1/compiler/api/uxkit/uxstatusline
banner:
  content: 'This is the documentation for xc 1.1. <a href="/compiler/">The current documentation</a> describes the newest version.'
pagefind: false
---

`UXStatusLine` is one line across a window's foot: a message, a
[`UXProgressBar`](/versions/1.1/compiler/api/uxkit/uxprogressbar/) after it when a job is
running, and a Cancel button at the end when the job can be stopped. The bar
reads the line's own [`Progress`](/versions/1.1/compiler/api/progress/): determinate when the
total is above 0, the moving indeterminate bar when it is 0.

```c
#use <UXKit>
```

## Overview

```c
UXStatusLine* st = new UXStatusLine();
content.addSubview(st, UXGeom.make(0, 572, 800, 28));
st.setCancellable(&self.stopReencrypt);

// on a worker thread, as each message is done:
st.postProgress(done, total, "Re-encrypting messages");

// and when it has finished:
st.postDone("480 messages re-encrypted");
```

The message takes the room the bar and Cancel leave: the bar is 160 points
wide unless [`setBarWidth`](#setbarwidth) says otherwise, Cancel is 76, with 8
between them. The line lays itself out again when it is resized and when the bar
or Cancel comes or goes.

## Threads

[`setText`](#settext), [`setProgress`](#setprogress) and the other setters are
for the main thread. [`postProgress`](#postprogress), [`postText`](#posttext) and
[`postDone`](#postdone) may be called from any thread: each copies its message at
once and posts the change to the main `RunLoop`, so a long job on another thread
reports without touching views. The message is always the line's own copy, so a
buffer the caller reuses is safe.

## In a form

A UI document or a JSON form can hold a `UXStatusLine`:

| Attribute | Meaning |
|---|---|
| `text` | The message. |
| `total` | Shows the bar: done of `total`, or the indeterminate bar for 0. Without it, no bar. |
| `completed` | How much is done. |
| `barWidth` | The bar's width (160 when absent). |

```json
{ "id": "status", "class": "UXStatusLine", "text": "Re-encrypting",
  "total": 480, "completed": 48, "bottom": 0, "left": 0, "right": 0, "height": 28 }
```

Cancel has no attribute: the app sets it with [`setCancellable`](#setcancellable).

## Conforms to

- Inherits [`UXView`](/versions/1.1/compiler/api/uxkit/uxview/). Its parts are a
  [`UXLabel`](/versions/1.1/compiler/api/uxkit/uxlabel/), a
  [`UXProgressBar`](/versions/1.1/compiler/api/uxkit/uxprogressbar/) and a
  [`UXButton`](/versions/1.1/compiler/api/uxkit/uxbutton/), each native where the platform has
  one.

## Topics

**Message** · [setText](#settext) · [text](#text)
**Progress** · [setProgress](#setprogress) · [hideProgress](#hideprogress) · [showsProgress](#showsprogress) · [fractionPerMille](#fractionpermille) · [isIndeterminate](#isindeterminate) · [setBarWidth](#setbarwidth)
**Cancel** · [setCancellable](#setcancellable) · [isCancellable](#iscancellable)
**From any thread** · [postProgress](#postprogress) · [postText](#posttext) · [postDone](#postdone)
**Finishing** · [finish](#finish)

### setText

```c
void setText(u8* s)
```

The message, copied. Nil is an empty message.

### text

```c
u8* text(void)
```

The message shown.

### setProgress

```c
void setProgress(i64 done, i64 total)
```

Shows the bar at `done` of `total`. A total of 0 shows the indeterminate bar.
`done` is held between 0 and the total.

### hideProgress

```c
void hideProgress(void)
```

Takes the bar away and gives its room to the message.

### showsProgress

```c
bool showsProgress(void)
```

Whether the bar is shown.

### fractionPerMille

```c
i32 fractionPerMille(void)
```

How much is done, 0 to 1000; 0 while the bar is indeterminate.

### isIndeterminate

```c
bool isIndeterminate(void)
```

Whether the total is 0.

### setBarWidth

```c
void setBarWidth(i32 w)
```

The bar's width in points (160 by default).

### setCancellable

```c
void setCancellable(callback c void(UXStatusLine* line))
```

Shows a Cancel button at the end of the line, which calls `c` when pressed.
Passing 0 takes it away. The line does not stop the job itself: the callback
does, for example by setting a flag the worker reads.

### isCancellable

```c
bool isCancellable(void)
```

Whether Cancel is shown.

### postProgress

```c
void postProgress(i64 done, i64 total, u8* s)
```

From any thread: on the main `RunLoop`, the message `s` (when not nil) and the
bar at `done` of `total`. The message is copied before the call returns.

### postText

```c
void postText(u8* s)
```

From any thread: the message, copied, set on the main `RunLoop`.

### postDone

```c
void postDone(u8* s)
```

From any thread: [`finish`](#finish) on the main `RunLoop` with the message,
copied.

### finish

```c
void finish(u8* s)
```

The finished state: the message, no bar and no Cancel.
