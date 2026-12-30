---
title: UXScreenSaver
description: "A built-in screensaver cover: the app's own view, full screen on every display after a period with no input, closed by any input."
---

`UXScreenSaver` opens a cover of the app's own drawing once the user has been idle
long enough: one borderless window per display, above the menu bar, Dock or
taskbar, taking the keyboard and the pointer. Any input closes it and is
consumed. It is an ordinary app window, so it works the same on macOS, Windows
and Linux (GTK) — including GNOME and Wayland, which have no third-party
screensaver API.

```c
#use <UXKit>            // or #import "UXScreenSaver.xc"
```

## Overview

```c
UXScreenSaver* s = UXScreenSaver.make();
s.setIdleSeconds(300);                 // 0 (the default): never opens by itself
s.setContentView(block UXView* (i32 display) { return new ForestView(display); });
s.onDismiss(block void (void) { ... }); // optional: closed by input
s.start();                              // while the app runs
```

After `idleSeconds` with no user input the cover opens: one window for each
display of [`UXApplication.displays()`](/compiler/api/uxkit/uxapplication/), each
holding the view the content block returned for that display (plain black
without one). Any input — a key, a mouse button, the wheel, a pinch, or the
pointer moving more than 8 px — closes every cover window, restores the key
window, calls the dismiss hook and is consumed. The cover swallows the key
*before* the menu shortcuts, so Command-Q or Control-Q dismisses the cover
instead of quitting.

[`show`](#show) opens the cover at once and [`hide`](#hide) closes it without
calling the dismiss hook.

For a program that is also run by the desktop's own screensaver host (Windows
`.scr`, the xscreensaver hack on Linux X11, or a macOS `.saver` bundle served
over loopback), see [`UXScreenSaverHost`](/compiler/api/uxkit/uxscreensaverhost/).

## Where the idle time comes from

The clock is the **system's** idle time — seconds since the last keyboard,
pointer or touch input on the session, whether or not the app has focus — so the
cover opens while the user is working in another app. Each desktop backend
answers it its own way:

| backend | idle time from |
| --- | --- |
| AppKit | `CGEventSourceSecondsSinceLastEventType` (the combined session state, every event type) |
| Win32 | `GetLastInputInfo` and `GetTickCount`; `-1` in a session with no interactive desktop (session 0) |
| GTK | the session bus: `org.gnome.Mutter.IdleMonitor.GetIdletime`, then `org.freedesktop.ScreenSaver.GetSessionIdleTime`, then XScreenSaver's `XScreenSaverQueryInfo` when `DISPLAY` is set |
| web, iOS, Android, GEM | unknown (`-1`), and no cover: [`show`](#show) answers false |

Where the idle time is unknown the cover opens only on [`show`](#show). An app
with a clock of its own — or a test — gives one with
[`setIdleSource`](#setidlesource).

## The cover windows

| backend | the cover window is |
| --- | --- |
| AppKit | a borderless `NSWindow` subclass (so it can become key) at `NSScreenSaverWindowLevel`, joining all Spaces, sized to the display's frame; the pointer is hidden per display with `CGDisplayHideCursor` and shown again when the cover closes; a local key monitor takes key downs before the main menu's key equivalents |
| Win32 | a borderless topmost popup (`WS_POPUP`, `WS_EX_TOPMOST`, not in the taskbar) at the monitor's rectangle, foreground and focused; `ShowCursor(FALSE)` hides the pointer until the cover closes |
| GTK | an undecorated window made fullscreen on its monitor (`gtk_window_fullscreen_on_monitor`), its pointer a 1×1 transparent cursor |

The content views are ordinary [`UXView`](/compiler/api/uxkit/uxview/)s: they
paint through the usual damage path and animate with
[`UXTimer`](/compiler/api/uxkit/uxtimer/) or
[`RunLoop`](/compiler/api/runloop/). The cover holds nothing else —
no GPU state, no second window system.

## Details and limits

- A screen lock or sleep is not detected here: the lock screen simply sits above
  the cover. The cover stays open when the user unlocks if it had opened.
- Displays are listed when the cover opens; a display plugged in or unplugged
  while it is covered is not followed.
- The coordinates are the platform's logical points or pixels, as everywhere
  else in UXKit.
- The cover windows are not the app's own windows: `app.windows` does not list
  them, and closing the app's last ordinary window still ends the app.
- The cover windows are closed on the next turn of the run loop, outside the
  native event that dismissed them (a key or click arriving in that instant is
  still consumed).
- The idle clock must fall below `idleSeconds` again after a dismissal before
  the cover can reopen, so input that closed it resets the wait.

## Topics

[make](#make) · [setIdleSeconds](#setidleseconds) · [idleSeconds](#idleseconds) · [setContentView](#setcontentview) · [onDismiss](#ondismiss) · [setIdleSource](#setidlesource) · [start](#start) · [stop](#stop) · [isStarted](#isstarted) · [idleNow](#idlenow) · [poll](#poll) · [isShowing](#isshowing) · [show](#show) · [hide](#hide) · [reap](#reap) · [dismiss](#dismiss) · [filterInput](#filterinput)

### make

```c
static UXScreenSaver* make(void)
```

A new screensaver cover, idle seconds 0 (never opens by itself) and plain black
content.

### setIdleSeconds

```c
void setIdleSeconds(i32 seconds)
```

Seconds with no input before the cover opens by itself; `0` (or less) never
opens by itself. Takes effect at the next poll and may be changed while started.

### idleSeconds

```c
i32 idleSeconds(void)
```

The value last set.

### setContentView

```c
void setContentView(block make UXView* (i32 display))
```

The view for display `display` (its index in
[`UXApplication.displays()`](/compiler/api/uxkit/uxapplication/)): called once
per display each time the cover opens, and the view it returns fills that
display's cover window. Returning 0 (or leaving the block unset) shows plain
black.

### onDismiss

```c
void onDismiss(block cb void(void))
```

Called once after input closes the cover, with the key window already restored
and [`isShowing`](#isshowing) false. Not called by [`hide`](#hide) or
[`stop`](#stop).

### setIdleSource

```c
void setIdleSource(block src i64(void))
```

Where the idle time comes from: seconds since the last user input, or `-1`
unknown. The default is the system's idle time (table above); an app with a
clock of its own, or a test, gives its own here.

### start

```c
void start(void)
```

Starts watching the idle clock: a timer on the main run loop checks it every
half second (so the app must be in `run()`) and opens the cover when the idle
time reaches [`idleSeconds`](#idleseconds). Also polls once at once; starting
twice is a no-op.

### stop

```c
void stop(void)
```

Stops watching and closes the cover if it is up, without calling the dismiss
hook.

### isStarted

```c
bool isStarted(void)
```

Whether `start` has been called and `stop` has not.

### idleNow

```c
i64 idleNow(void)
```

The idle time now in seconds: from the idle source, else the driver's, else
`-1`.

### poll

```c
void poll(void)
```

Checks the idle clock now — what the timer calls. Opens the cover if the idle
time has reached `idleSeconds` and the clock has been below it since the cover
last closed.

### isShowing

```c
bool isShowing(void)
```

Whether the cover is up.

### show

```c
bool show(void)
```

Opens the cover now: one cover window per display, in front, holding the
keyboard and the pointer. Answers `false` — and opens nothing — where the
backend cannot make cover windows (the web, iOS, Android, GEM), or when the app
is not running.

### hide

```c
void hide(void)
```

Closes the cover without calling the dismiss hook, and restores the key window.
The idle clock must fall below the threshold again before the cover can reopen.

### reap

```c
void reap(void)
```

Internal: once the windows `hide` asked the run loop to close are gone, makes
the next `show` build new ones. Called by `poll`, `isShowing` and `show`.

### dismiss

```c
void dismiss(void)
```

Closes the cover because of input and calls the dismiss hook (what the input
filter calls).

### filterInput

```c
bool filterInput(UXEvent* e)
```

The input filter set on every cover window
([`UXWindow.setInputFilter`](/compiler/api/uxkit/uxwindow/)): consumes every
event while the cover is up, closing it on a key down, a mouse button, the
wheel, a pinch, a window-system close, or a pointer move more than 8 px from
the first move seen since it opened.

## Example

```c
class ClockView : UXView
    {
    i32 t;
    void drawRect(UXGraphics* g, UXRect dirty)
        {
        g.fillRectRGB(self.bounds(), (i32)8, (i32)12, (i32)24);
        // ... digits at (t)
        }
    void tick(UXTimer* timer)
        {
        t = t + (i32)1;
        self.setNeedsDisplay();
        }
    }

class AppDelegate : Object<UXApplicationDelegate>
    {
    UXScreenSaver* saver;
    i32 applicationDidStart(UXApplication* app)
        {
        saver = UXScreenSaver.make();
        saver.setIdleSeconds((i32)300);
        saver.setContentView(block UXView* (i32 display) { return new ClockView(); });
        saver.onDismiss(block void (void) { Stdio.printf("welcome back\n"); });
        saver.start();
        return (i32)0;
        }
    }
```
