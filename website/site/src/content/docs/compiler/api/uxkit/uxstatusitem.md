---
title: UXStatusItem
description: "The app's item in the system's corner: a menu-bar extra on macOS, a tray icon on Windows, a StatusNotifierItem on the Linux desktop. A picture, a count, a tooltip, and a menu or a click."
---

`UXStatusItem` puts the app in the system's own corner: a menu-bar extra on
macOS, a tray icon on Windows, and on the Linux desktop a StatusNotifierItem
with its menu over DBusMenu. An app that keeps running with no window open
([`setQuitsWhenLastWindowCloses(false)`](/compiler/api/uxkit/uxapplication/#setquitswhenlastwindowcloses))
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
| Linux (GTK) | a StatusNotifierItem (`org.kde.StatusNotifierItem`) with its menu as `com.canonical.dbusmenu` on the session bus; the count follows the tooltip in brackets |
| iOS, Android, the web | none: [`supported`](#supported) is `false`, and an item made there does nothing |

GTK 4 has no tray widget. A Linux desktop's tray is a D-Bus protocol instead:
the item exports `org.kde.StatusNotifierItem` at `/StatusNotifierItem` and its
menu `com.canonical.dbusmenu` at `/MenuBar`, and registers with
`org.kde.StatusNotifierWatcher` (now, and again whenever a watcher appears on
the bus), so KDE Plasma's tray and GNOME with the AppIndicator extension show
it. There is no XEmbed fallback: GTK 4 has none.

The tray host draws the Linux menu itself. The item pushes its menu whenever
[`setMenu`](#setmenu) is called and again when the host is about to show it or
reads its layout, so changes made to the menu's items in place show too; a
pick comes back with the item's position and fires that
[`UXMenuItem`](/compiler/api/uxkit/uxmenuitem/). A primary click is `Activate`
(the host shows the menu itself, `ItemIsMenu`, when there is a menu and no
[`onClick`](#onclick)); `SecondaryActivate` calls the item's primary action,
and `ContextMenu` its secondary. With no session bus to reach, `make()` returns
an item with no id, and every call on it does nothing: a Linux app's way back
to its window is then its own, for example a second launch.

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

Whether this platform has status items: `true` on macOS, Windows and the Linux desktop (GTK).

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
draws in the menu bar's own colour, light or dark; Windows and the Linux tray
show it as given (Linux sends the pixels as an `IconPixmap`, ARGB32).

### setBadge

```c
void setBadge(u8* text)
```

Words beside the picture on macOS, and after the tooltip on Windows and the
Linux tray: a count, a state. The item keeps its own copy. `0` clears it. On
the Linux tray a count with no tooltip and no accessibility label is also the
item's `Title`.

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

The tooltip. The item keeps its own copy. On the Linux tray it is the
`ToolTip` text, with the badge after it in brackets.

### setAccessibilityLabel

```c
void setAccessibilityLabel(u8* label)
```

What a screen reader says for the item. On Windows, where the tooltip is what
is read, it stands in for a missing tooltip. On the Linux tray it is the item's
`Title` (else the tooltip, else the badge).

### setMenu

```c
void setMenu(UXMenu* m)
```

The menu a click shows (see [Clicks](#clicks)); `0` for none. Its items fire as
in any [`UXMenu`](/compiler/api/uxkit/uxmenu/). On the Linux tray setting it
pushes the menu to the host as DBusMenu (labels, enabled, separators,
submenus, and a checked item as a toggle); the menu is pushed again whenever
the host asks for it, so items changed in place show.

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
Where the tray host draws the menu itself (the Linux desktop), there is
nothing for the app to show, and this does nothing (`false`).

### show

```c
void show(void)
```

### hide

```c
void hide(void)
```

Hides the item and keeps it, to show again. On the Linux tray `hide` sets its
`Status` to `Passive`, and `show` back to `Active`.

### isShown

```c
bool isShown(void)
```

### remove

```c
void remove(void)
```

Takes the item away for good.
