---
title: UXBanner
description: "A strip across a window that can't be missed: a sign and a sentence or two, on a tint that says how serious it is."
slug: versions/1.1/compiler/api/uxkit/uxbanner
banner:
  content: 'This is the documentation for xc 1.1. <a href="/compiler/">The current documentation</a> describes the newest version.'
pagefind: false
---

`UXBanner` is a strip across a window that the user can't miss: a sign at the
left and a sentence or two, wrapped to the width, on a tint that says how
serious it is. A compose window puts one above the recipients; a message viewer
puts one above a message that failed its checks.

```c
#import "UXBanner.xc"

UXBanner* warn = new UXBanner();
warn.setText((u8*)"Dave will receive this unencrypted, so anyone who sees his copy can read it.");
warn.setLevel(UX_BANNER_WARNING);
content.addSubview(warn, UXGeom.make((i16)0, (i16)0, (i16)w, (i16)warn.preferredHeight(w)));
```

### setText / setLevel

```c
void setText(u8* s)
void setLevel(i32 level)
```

The words, and how serious they are:

| Level | Tint | Sign |
|---|---|---|
| `UX_BANNER_INFO` | blue | `i` |
| `UX_BANNER_WARNING` (the default) | amber | `!` |
| `UX_BANNER_DANGER` | red | `!` |

A bar down the left edge carries the level's colour too.

### preferredHeight

```c
i32 preferredHeight(i32 w)
```

The height the strip needs at width `w`, with its text wrapped. Size the banner
to it, and again when the window's width or the text changes.
