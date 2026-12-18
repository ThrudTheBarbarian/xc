---
title: UXStatusItem
description: "The app's item in the system's corner: a menu-bar extra on macOS, a tray icon on Windows. A picture, a count, a tooltip, and a menu or a click."
slug: versions/1.1/compiler/api/uxkit/uxstatusitem
banner:
  content: 'This is the documentation for xc 1.1. <a href="/compiler/">The current documentation</a> describes the newest version.'
pagefind: false
---

`UXStatusItem` puts the app in the system's own corner: a menu-bar extra on
macOS and a tray icon on Windows. An app that keeps running with no window open
([`setQuitsWhenLastWindowCloses(false)`](/versions/1.1/compiler/api/uxkit/uxapplication/#setquitswhenlastwindowcloses))
stays within reach through it: a picture, a count beside it, a tooltip, and a
menu or a click.

```c
#import "UXStatusItem.xc"
```

```c
UXStatusItem* s = UXStatusItem.make();
s.setImage(icon, true);          // a template on macOS: drawn in the menu bar's colour
s.setCount(unread);              // "3" beside it; 0 clears it
s.setToolTip((u8*)"3 unread");
s.setAccessibilityLabel((u8*)"Mail");
s.setMenu(menu);                 // Open, Check Mail, Quit
```

| Backend | Status item |
|---|---|
| macOS | `NSStatusItem` in the menu bar; the count is the words beside the picture |
| Windows | a notification-area (tray) icon; the count follows the tooltip in brackets |
| Linux (GTK), iOS, Android, the web | none: [`supported`](#supported) is `false`, and an item made there does nothing |

GTK 4 has no tray, and a StatusNotifierItem's menu needs the DBusMenu protocol
as well, so GTK has none. A Linux app's way back to its window is its own, for
example a second launch.

## Clicks

A secondary click (right-click, or Control-click on macOS) always shows the
menu. A primary click calls [`onClick`](#onclick) if the app set one, and
otherwise shows the menu. With neither set, a primary click tells the app as
a click on its Dock icon does: `UXApplicationShouldReopenNotification`, so the
app opens its window again.

## Topics

**Making one** · [supported](#supported) · [make](#make)
**What it shows** · [setImage](#setimage) · [setBadge](#setbadge) · [setCount](#setcount) · [badge](#badge) · [setToolTip](#settooltip) · [setAccessibilityLabel](#setaccessibilitylabel)
**Clicks** · [setMenu](#setmenu) · [onClick](#onclick) · [showMenu](#showmenu)
**Showing** · [show](#show) · [hide](#hide) · [isShown](#isshown) · [remove](#remove)

### supported

```c
static bool supported(void)
```

Whether this platform has status items: `true` on macOS and Windows.

### make

```c
static UXStatusItem* make(void)
```

A new item, shown, with nothing in it yet. Where there are none, the item's
calls do nothing.

### setImage

```c
void setImage(UXImage* im, bool template)
```

The picture: 16 by 16 on Windows (32 on a scaled display), and up to 18 points
high on macOS. A `template` picture is a shape in black and alpha that macOS
draws in the menu bar's own colour, light or dark; Windows shows it as given.

### setBadge

```c
void setBadge(u8* text)
```

Words beside the picture on macOS, and after the tooltip on Windows: a count, a
state. The item keeps its own copy. `0` clears it.

### setCount

```c
void setCount(i32 n)
```

A count as the badge; `0` clears it.

### badge

```c
u8* badge(void)
```

The badge as set, or `0`.

### setToolTip

```c
void setToolTip(u8* tip)
```

The tooltip. The item keeps its own copy.

### setAccessibilityLabel

```c
void setAccessibilityLabel(u8* label)
```

What a screen reader says for the item. On Windows, where the tooltip is what
is read, it stands in for a missing tooltip.

### setMenu

```c
void setMenu(UXMenu* m)
```

The menu a click shows (see [Clicks](#clicks)); `0` for none. Its items fire as
in any [`UXMenu`](/versions/1.1/compiler/api/uxkit/uxmenu/).

### onClick

```c
callback onClick void(UXStatusItem* s);
```

Called on a primary click instead of showing the menu.

### showMenu

```c
bool showMenu(void)
```

Shows the menu at the item now; `true` when an item was picked (and fired).

### show

```c
void show(void)
```

### hide

```c
void hide(void)
```

Hides the item and keeps it, to show again.

### isShown

```c
bool isShown(void)
```

### remove

```c
void remove(void)
```

Takes the item away for good.
