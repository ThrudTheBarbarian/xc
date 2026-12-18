---
title: UXResponder
description: "The responder chain: an event nobody consumes climbs from a view to its superview, to the window, to the application. Overriding without calling super consumes it."
slug: versions/1.1/compiler/api/uxkit/uxresponder
banner:
  content: 'This is the documentation for xc 1.1. <a href="/compiler/">The current documentation</a> describes the newest version.'
pagefind: false
---

`UXResponder` is the base of the **responder chain**, the path an unhandled
event climbs:

```
view → superview → … → contentView → window → application
```

Every [`UXView`](/versions/1.1/compiler/api/uxkit/uxview/) is a responder, so in practice you
use this class by overriding one of its handlers.

```c
#use <UXKit>            // or #import "UXResponder.xc"
```

## Overview

Each base handler **forwards to the next responder** and does nothing else. The
chain is ordinary virtual dispatch through a linked list, with no lookup or
probe. It gives three rules:

- **Override, do not call super** → you consumed it. It stops here.
- **Override and call super** → you saw it *and* passed it on.
- **Do not override** → it goes straight past you.

```c
class Board : UXView {
    void mouseDown(UXEvent* e) {
        self.pick(e.x, e.y);      // consumed: no super call, the window never sees it
    }
}
```

### Why it is not AppKit's version

AppKit walks its chain by asking `respondsToSelector:`. xc has no reflection, no
selectors and no message forwarding, and the chain does not need them. Because
the base implementation forwards, the chain is **explicit and compiler-checked**
rather than probed at run time. A misspelled override is a method that never
runs, rather than a message that quietly goes nowhere.

### Ownership

```c
weak: UXResponder* nextResponder
```

A responder never owns the next one. The chain runs *upward* (a view points at
its superview, which points at the window) while ownership runs *downward*. The
weak link stops the two directions forming a cycle around every view in the
tree.

## Topics

[setNextResponder](#setnextresponder) · [mouseDown](#mousedown) · [mouseUp](#mouseup) · [mouseDragged](#mousedragged) · [scrollWheel](#scrollwheel) · [magnify](#magnify) · [holdDelay](#holddelay) · [mouseHeld](#mouseheld) · [mouseMoved](#mousemoved) · [mouseExited](#mouseexited) · [rightMouseDown](#rightmousedown) · [otherMouseDown](#othermousedown) · [keyPreview](#keypreview) · [keyDown](#keydown) · [keyUp](#keyup) · [acceptsFirstResponder](#acceptsfirstresponder) · [takesTabKey](#takestabkey) · [becomeFirstResponder](#becomefirstresponder) · [resignFirstResponder](#resignfirstresponder) · [performEditRole](#performeditrole) · [validateEditRole](#validateeditrole) · [editStateChanged](#editstatechanged)

### setNextResponder

```c
void setNextResponder(UXResponder* r)
```

Links this responder to the next one up. The view tree does this when a view is
added to a parent. Call it directly only when building a chain outside the tree.

### mouseDown

```c
void mouseDown(UXEvent* e)
```

A press, in **window** coordinates. Convert them to get coordinates relative to
the view:

```c
void mouseDown(UXEvent* e) {
    UXRect a = self.absoluteFrame();
    i16 lx = e.x - a.x;
    i16 ly = e.y - a.y;
}
```

A [`UXControl`](/versions/1.1/compiler/api/uxkit/uxcontrol/) consumes its press and fires its
action rather than passing it up.

### mouseUp

```c
void mouseUp(UXEvent* e)
```

A release.

A toolkit-drawn **drag** does not arrive as events. Pressing a scrollbar or a
split divider enters the driver's modal `trackDragStep`, which follows the
pointer itself and returns only when the button comes up. Use that primitive for
a draggable widget. Waiting for `mouseDragged`/`mouseUp` pairs on those paths
waits forever.

### mouseDragged

```c
void mouseDragged(UXEvent* e)
```

Movement with a button held, on backends that report it.

### scrollWheel

```c
void scrollWheel(UXEvent* e)
```

The wheel: `e.b` is the DOM's `deltaY` in pixels (positive scrolls down, 100 a
notch), so code ported from a web page reads the same number, and `e.a` is the
whole notches (positive scrolls up). This handler is designed to climb. A table row or
a cell does not scroll, so it forwards, and the first ancestor that scrolls (the
table, or a [`UXScrollView`](/versions/1.1/compiler/api/uxkit/uxscrollview/)) consumes it. The
wheel acts on whatever the pointer is over, not on the focused view.

### holdDelay

```c
i32 holdDelay(void)      // default 0
```

How long, in milliseconds, a press followed with `trackMouse` must stay still
before [`mouseHeld`](#mouseheld). The default 0 asks for no long press.

### mouseHeld

```c
void mouseHeld(UXEvent* e)
```

A long press. The press followed with `trackMouse` has stayed within 4 pixels
of where it went down for `holdDelay()` milliseconds, with the button still
held. It comes once a press, at the pointer's point, and the drag goes on to
its release.

```c
i32 holdDelay(void) { return 400; }
void mouseDown(UXEvent* e) { self.trackMouse(e); }
void mouseHeld(UXEvent* e) { self.openPickMenu(e.x, e.y); }
```

macOS, Windows, Linux, the web and GEM on the Atari time it. On iOS and Android
a drag arrives as events rather than through `trackMouse`, so there is no long
press.

### magnify

```c
void magnify(UXEvent* e)
```

A pinch on a trackpad, at `e.x, e.y`, with `e.a` the change in scale in
thousandths. Like the wheel, it goes to the view under the pointer, takes no
focus, and climbs. A view that zooms multiplies its scale by
`1 + e.a / 1000.0` on each one.
### mouseMoved

```c
void mouseMoved(UXEvent* e)
```

The pointer moved with no button held, at `e.x, e.y`: hover. Like the wheel, it
goes to the view under the pointer and gives it no focus, and an unhandled one
climbs to the next responder. On GEM it reaches the focused window only, since
that is where gemd sends motion.

### mouseExited

```c
void mouseExited(UXEvent* e)
```

The pointer has left this view: the last move was over it, and this one, at
`e.x, e.y`, is over another view or no view. A view that lights something in
`mouseMoved` turns it off here. It does not climb: each view is told only that
the pointer has left it.

### rightMouseDown

```c
void rightMouseDown(UXEvent* e)
```

A press of the secondary button, at `e.x, e.y`. It is separate from `mouseDown`,
so a view that opens a context menu and a view that selects can tell them apart.
Like a click, it gives the window the keyboard. An unhandled one climbs.

### otherMouseDown

```c
void otherMouseDown(UXEvent* e)
```

A press of the middle button, at `e.x, e.y`, with `e.buttons` set to
`UX_BUTTON_MIDDLE`. It gives the window the keyboard and climbs, like
`rightMouseDown`. GEM has no middle button.

### keyPreview

```c
bool keyPreview(UXEvent* e)
```

Asked by the window before `keyDown`, when this responder has the keyboard: true
takes the key, and `keyDown` is not called. It lets a view put its delegate
ahead of a subclass's `keyDown`, as `UXTableView` does with
[`tableKey`](/versions/1.1/compiler/api/uxkit/uxtabledelegate/#tablekey). False by default.

### keyDown

```c
void keyDown(UXEvent* e)
```

A key, delivered to the **first responder** and climbing from there. See
[`UXEvent`](/versions/1.1/compiler/api/uxkit/uxevent/) for decoding `e.key` and `e.modifiers`.

### keyUp

```c
void keyUp(UXEvent* e)
```

A key's release, delivered like `keyDown`, with the same `e.key`. A game or a
view that acts while a key is held pairs the two. GEM reports no releases.

### acceptsFirstResponder

```c
bool acceptsFirstResponder(void)      // default false
```

Whether the view can take the keyboard. Return true to accept;
[`UXTextField`](/versions/1.1/compiler/api/uxkit/uxtextfield/) does. The default is false, so
a plain view does not take focus when clicked.

### takesTabKey

```c
bool takesTabKey(void)                // default false
```

Whether the view, having the keyboard, takes Tab itself, as a spreadsheet moves
to the next cell, rather than the window moving on to the next control. Return
true and Tab reaches the view's `keyDown`. Control-Tab still moves on, and in a
[`UXDocView`](/versions/1.1/compiler/api/uxkit/uxdocview/) it leaves the part.

### becomeFirstResponder

```c
bool becomeFirstResponder(void)       // default true
```

Called when the view receives the keyboard. Returning **false refuses it**.

### resignFirstResponder

```c
bool resignFirstResponder(void)       // default true
```

Called when the view is asked to give up the keyboard. Returning **false
declines**. A field holding an invalid value uses this to keep focus until the
value is fixed:

```c
bool resignFirstResponder(void) {
    return self.isValid();      // refuse to leave a bad value
}
```

### performEditRole

```c
bool performEditRole(u8* role)        // default false
```

An Edit menu command while this responder has the keyboard, or is on the
chain above the one that has: `"copy"`, `"cut"`, `"paste"`, `"selectAll"`,
`"delete"`, `"undo"` or `"redo"`. Return true when it was carried out.

The command goes to the window's first responder, then up the chain (the
superviews, the window, the application) until one returns true. It arrives
from the menu item with that role (see `UXMenuItem.setRole`) or from its
shortcut: Command on macOS and iOS, Control elsewhere. A shortcut that nothing
takes goes on as an ordinary key, so a view sees it either as a role or as a
key, never both. A native text field or text view carries out its own copy and
paste.

```c
bool performEditRole(u8* role) {
    if (UXStr.same(role, "copy")) { self.copySelection(); return true; }
    if (UXStr.same(role, "paste")) { self.pasteHere(); return true; }
    return false;                  // the chain goes on up
}
```

### validateEditRole

```c
bool validateEditRole(u8* role)       // default false
```

Whether this responder would take the command now. The menu's item for the
role is enabled when one on the chain says yes: Copy with something selected,
Paste with something to paste. The items are asked again whenever the
keyboard moves, and when a responder calls `editStateChanged`.

### editStateChanged

```c
void editStateChanged(void)
```

Tells the menus that what this responder would take has changed (a selection
made or cleared, something copied), so the Edit items are enabled again as
`validateEditRole` now says.

The menu bar's Edit items follow these calls on every backend. An item with an
action of its own keeps its own enabled state. With no responder taking it, an
item chosen from the menu goes to the focused native text control: on macOS
through the system, on Windows and GTK through the control's own copy and
paste. On the web a page's text field copies only through its own keys.

## A note on `self.`

Every call to an overridable method inside the toolkit is written `self.method()`
rather than bare `method()`. The compiler devirtualises a bare self-call, so it
runs the **base** implementation. In a responder chain that means events vanish
instead of reaching your override. Write `self.` in your own responders too.

## Example

A view that handles a click itself and lets the wheel climb to whatever scrolls:

```c
class Board : UXView {
    i32 clicks;
    void init(void) { super.init(); clicks = 0; }

    // Consumed — no super call.
    void mouseDown(UXEvent* e) {
        clicks = clicks + 1;
        self.setNeedsDisplay();
    }

    // Seen, then passed up.
    void scrollWheel(UXEvent* e) {
        Stdio.printf("wheel over the board: %d\n", e.a);
        super.scrollWheel(e);
    }
}
```

## Conforms to

- The base class of [`UXView`](/versions/1.1/compiler/api/uxkit/uxview/), and so of every
  view and control in the toolkit

## See also

- [`UXEvent`](/versions/1.1/compiler/api/uxkit/uxevent/): what the handlers receive
- [`UXWindow`](/versions/1.1/compiler/api/uxkit/uxwindow/): hit-tests a press to find where
  the chain starts, and owns the first responder
- [`UXControl`](/versions/1.1/compiler/api/uxkit/uxcontrol/): consumes its press and fires
  an action
