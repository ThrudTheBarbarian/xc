---
title: UXScreenSaverHost
description: "Run a program as a desktop's own screensaver host: the Windows .scr modes (/s show, /c configure, /p preview), with the same content view as UXScreenSaver."
---

`UXScreenSaverHost` lets a program be run by the desktop's screensaver host as
well as on its own. On Windows a screensaver is an executable with a `.scr`
extension that the system starts with `/s` (show, full screen), `/c` or
`/c:<hwnd>` (configure) or `/p <hwnd>` (preview into a window it owns).
`parse` recognises those arguments; `run` opens what the mode asks for.

```c
#use <UXKit>            // or #import "UXScreenSaver.xc"
```

## Overview

```c
i32 main(i32 argc, u8** argv)
    {
    UXApplication* app = new UXApplication();
    UXScreenSaverHost* host = UXScreenSaverHost.parse(argc, argv);
    if (host != (UXScreenSaverHost*)0)
        {
        host.setContentView(block make UXView* (i32 display) { return new ForestView(display); });
        host.setConfigView(block make UXView* (void) { return new SettingsView(); });
        return host.run(app);
        }
    ... the ordinary app ...
    }
```

`parse` answers 0 for a normal run — any other arguments, or a platform whose
backend has no embedded child windows (everything but Win32) — so the same
executable runs as the app and, copied to a `.scr` file, as the screensaver.

| mode | arguments | what `run` does |
| --- | --- | --- |
| show | `/s` (or `/S`, `-s`) | opens the cover at once on every display with the content view (`UXScreenSaver.show()` with the idle clock off) and ends the program when any input dismisses it |
| configure | `/c`, `/c:<hwnd>`, `-c <hwnd>` | opens a window titled "Settings" with the view from `setConfigView`, owned by the window handle given (the owner takes no input until it closes); without a config view, the client delegate's `applicationDidStart` runs |
| preview | `/p <hwnd>` | opens an embedded child window in the window handle given, drawing the content view for display 0, filling the parent's client area and following its resizes, and ends when the parent window is destroyed |

The handle is read as a number: `0x…` or digits and letters (`1A2B`) in hex,
plain digits in decimal.

## Platform support

Only Win32. On macOS, Linux, iOS, Android, the web and GEM `parse` always
answers 0. (The X11 xscreensaver hack and the macOS `.saver` shim are separate;
macOS and Wayland have no third-party screensaver host that stays inside an app
window, so the built-in cover is the path there.)

## The configure window

`openOwned` (see [`UXWindow`](/compiler/api/uxkit/uxwindow/)) makes the window
owned by the foreign handle: a Win32 window whose `GWLP_HWNDPARENT` is that
window, with the owner disabled until the window closes. Closing the settings
window ends the host.

## The preview window

The preview is an embedded window (`UXWindow.openEmbedded`): a `WS_CHILD`
window of the parent handle, sized to the parent's client rectangle. The host
checks it every 150 ms on the main run loop with `UXWindow.syncEmbedded`,
refitting it to the parent and ending when the parent is gone.

## Topics

[parse](#parse) · [mode](#mode) · [parentWindow](#parentwindow) · [setContentView](#setcontentview) · [setConfigView](#setconfigview) · [setClientDelegate](#setclientdelegate) · [run](#run) · [hostStarted](#hoststarted) · [hostFinished](#hostfinished) · [hostSync](#hostsync)

### parse

```c
static UXScreenSaverHost* parse(i32 argc, u8** argv)
```

The host invocation in the program's arguments, or 0 for a normal run.

### mode

```c
i32 mode(void)
```

`UX_HOST_SHOW` (1), `UX_HOST_CONFIG` (2), `UX_HOST_PREVIEW` (3) or
`UX_HOST_NONE` (0).

### parentWindow

```c
pointer parentWindow(void)
```

The foreign window handle the host was given: `/p`'s parent, `/c`'s owner; 0
without one.

### setContentView

```c
void setContentView(block make UXView* (i32 display))
```

The view the host draws: the same content block as
[`UXScreenSaver`](/compiler/api/uxkit/uxscreensaver/) — one per display on
`/s`, display 0 in the preview. Plain black without one.

### setConfigView

```c
void setConfigView(block make UXView* (void))
```

The settings view a `/c` run opens in its window.

### setClientDelegate

```c
void setClientDelegate(UXApplicationDelegate* client)
```

For `/c` without a config view: the app's own delegate, whose
`applicationDidStart` shows the settings window itself.

### run

```c
i32 run(UXApplication* app)
```

Runs the host on `app`: installs the host's delegate (which starts the cover,
the settings window or the preview window) and returns `app.run()`'s exit code.

### hostStarted

```c
i32 hostStarted(UXApplication* app)
```

Internal: the host delegate's start; opens what the mode asks for. 0 ok, else
an exit code.

### hostFinished

```c
void hostFinished(void)
```

Internal: the cover was dismissed by input — ends the run.

### hostSync

```c
void hostSync(void)
```

Internal: the preview's timer — follows the parent's size, and closes the
window and ends the run when the parent is gone.
