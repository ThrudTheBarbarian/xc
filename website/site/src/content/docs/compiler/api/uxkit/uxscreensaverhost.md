---
title: UXScreenSaverHost
description: "Run a program as a desktop's own screensaver host: the Windows .scr modes (/s show, /c configure, /p preview), the Linux X11 xscreensaver hack and the macOS .saver bridge, with the same content view as UXScreenSaver."
---

`UXScreenSaverHost` lets a program be run by the desktop's screensaver host as
well as on its own. On Windows a screensaver is an executable with a `.scr`
extension that the system starts with `/s` (show, full screen), `/c` or
`/c:<hwnd>` (configure) or `/p <hwnd>` (preview into a window it owns). On
Linux X11, xscreensaver runs a hack with `XSCREENSAVER_WINDOW` set to the
window it owns (or `-window-id <id>`), and the host draws the content into
that window. On macOS the system's screen saver loads a `.saver` bundle
in its own sandboxed process: build one with `tools/build_saver.sh` and keep
the app running — `UXScreenSaverHost.bridge` serves the content view to the
bundle's view over a loopback socket. `parse` recognises the Windows and
Linux invocations and `run` opens what the mode asks for; the macOS bridge is
started by the app itself with `start`.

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

`parse` answers 0 for a normal run — any other arguments, or a platform with
no screensaver host (macOS, iOS, Android, the web, GEM) — so the same
executable runs as the app and, copied to a `.scr` file on Windows or run by
xscreensaver on Linux X11, as the screensaver. On macOS the app stays the
ordinary app and serves its content to a `.saver` bundle while it runs: build
the bundle once with `tools/build_saver.sh Forest.saver forest "Forest"`,
install it in `~/Library/Screen Savers`, and start the bridge in the app:

```c
UXScreenSaverHost* host = UXScreenSaverHost.bridge((u8*)"forest");
if (host != (UXScreenSaverHost*)0)
    {
    host.setContentView(block make UXView* (i32 display) { return new ForestView(display); });
    host.start(); // while the app runs; stop() when it ends
    }
```

| mode | arguments | what `run` does |
| --- | --- | --- |
| show | `/s` (or `/S`, `-s`) | opens the cover at once on every display with the content view (`UXScreenSaver.show()` with the idle clock off) and ends the program when any input dismisses it |
| configure | `/c`, `/c:<hwnd>`, `-c <hwnd>` | opens a window titled "Settings" with the view from `setConfigView`, owned by the window handle given (the owner takes no input until it closes); without a config view, the client delegate's `applicationDidStart` runs |
| preview | `/p <hwnd>` | opens an embedded child window in the window handle given, drawing the content view for display 0, filling the parent's client area and following its resizes, and ends when the parent window is destroyed |
| show (X11) | `XSCREENSAVER_WINDOW=<id>`, or `-window-id <id>` | draws the content view for display 0 in the X11 window given, following its resizes, and ends when the window is destroyed or unmapped (or, with `-window-id`, a key or button is pressed) |
| bridge (macOS) | — | `UXScreenSaverHost.bridge(ident)`: serves the content view to the `.saver` bundle built with `tools/build_saver.sh` for `ident` while `start()` runs, and stops with `stop()` |

The handle is read as a number: `0x…` or digits and letters (`1A2B`) in hex,
plain digits in decimal.

## Platform support

Win32 and Linux X11 (the GTK backend) through `parse`/`run`. The macOS
`.saver` bridge (`bridge`, `start`, `stop`) is macOS only and answers 0 (or
false) on the other platforms; `parse` always answers 0 on macOS, Wayland/GNOME,
iOS, Android, the web and GEM, where the built-in cover is the only path.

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

## The X11 xscreensaver hack

xscreensaver starts a hack as an ordinary program with `XSCREENSAVER_WINDOW`
set to the id of a window it owns and keeps reading input and killing the
program itself. GTK 4 cannot draw into another program's X11 window, so the
host has a small X11 path of its own: `UXScreenSaverHost` watches the window
through the GTK driver's X11 hooks (`libUXX11.c`, Xlib loaded with `dlopen`),
renders the content view offscreen with `UXView.renderAt` and puts the whole
picture into the window with `XPutImage`. It redraws on `Expose` and
`ConfigureNotify` (following the window's size), runs `RunLoop` timers so the
content still animates, and ends the program when the window sends
`DestroyNotify` or `UnmapNotify`; with `-window-id <id>` a key or button press
also ends it, as input dismisses the built-in cover. The build links
`libUXX11.c` into the GTK library (`libUXGtk.so`).

## The macOS .saver bundle

macOS's screen saver runs a `.saver` bundle in the system's own sandboxed
process (`legacyScreenSaver`). That process cannot run the app's code and can
talk to it only over loopback (its entitlements allow reading any file and
loopback networking), so the bundle's view is a client of the running app:

* `tools/build_saver.sh <out.saver> <ident> [name] [--sign <identity>]` builds
  a bundle from `UXSaverView.m` (a `ScreenSaverView`): its `Info.plist`
  carries `UXSaverBridge` = `<ident>`. Without `--sign` it is signed ad hoc;
  a bundle given to other people wants a Developer ID signature, the hardened
  runtime and notarisation like the app.
* The app calls `UXScreenSaverHost.bridge(ident)` and `start()`. It listens on
  `127.0.0.1` on an ephemeral port and writes `127.0.0.1:<port>` to
  `~/Library/Application Support/UXKit/ScreenSaver/<ident>.bridge`.
* Each time the system animates the view (`animateOneFrame`), the view asks
  for a frame at its pixel size (bounds × backing scale): 12 bytes `UXS1`,
  width, height (little-endian), and the app answers `UXF1`, width, height and
  width × height RGBA bytes, row 0 the top (`renderAt` of the content view at
  that size). The view draws the picture scaled into its bounds, black behind
  it.
* Without the app running (or `stop()`), or while it restarts, the view is
  black; it finds the bridge file again and reconnects by itself. A small
  frame takes a few milliseconds; full-screen frames go over loopback at the
  system's animation interval (twice a second by default; 1/20 s here).

## Topics

[parse](#parse) · [mode](#mode) · [parentWindow](#parentwindow) · [setContentView](#setcontentview) · [setConfigView](#setconfigview) · [setClientDelegate](#setclientdelegate) · [run](#run) · [bridge](#bridge) · [start](#start) · [stop](#stop) · [isServing](#isserving) · [bridgePath](#bridgepath) · [hostStarted](#hoststarted) · [hostFinished](#hostfinished) · [hostSync](#hostsync) · [hostX11](#hostx11) · [bridgeTick](#bridgetick)

### parse

```c
static UXScreenSaverHost* parse(i32 argc, u8** argv)
```

The host invocation in the program's arguments, or 0 for a normal run. On
Windows: `/s`, `/c`, `/c:<hwnd>`, `/p <hwnd>`. On Linux X11:
`XSCREENSAVER_WINDOW` set to a window id, or `-window-id <id>` (or
`--window-id <id>`).

### mode

```c
i32 mode(void)
```

`UX_HOST_SHOW` (1), `UX_HOST_CONFIG` (2), `UX_HOST_PREVIEW` (3),
`UX_HOST_BRIDGE` (4) or `UX_HOST_NONE` (0).

### parentWindow

```c
pointer parentWindow(void)
```

The foreign window handle the host was given: `/p`'s parent, `/c`'s owner, the
X11 window of the xscreensaver hack; 0 without one.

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

### bridge

```c
static UXScreenSaverHost* bridge(u8* ident)
```

The macOS `.saver` bridge host for `ident` (the bundle's `UXSaverBridge`
key), or 0 when `ident` is empty and on every platform but macOS. The app
then calls `start()`; it is not run through `run`.

### start

```c
bool start(void)
```

Starts serving: opens the loopback socket, writes the bridge file and answers
the bundle view's frame requests from the main run loop every 16 ms until
`stop()`. False when the host is not a bridge, `ident` is unusable, or it is
already serving.

### stop

```c
void stop(void)
```

Stops serving: cancels the tick, closes the socket and removes the bridge
file. The bundle's view goes black.

### isServing

```c
bool isServing(void)
```

True between `start()` and `stop()`.

### bridgePath

```c
u8* bridgePath(void)
```

The bridge file's path while serving
(`~/Library/Application Support/UXKit/ScreenSaver/<ident>.bridge`), else `""`.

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

### hostX11

```c
i32 hostX11(void)
```

Internal (Linux X11): the xscreensaver hack loop — draws the content view in
the X11 window `parentWindow` names until it is destroyed or unmapped, then
stops the app. Answers -1 when the backend has no X11 host or the window
cannot be opened, 1 when drawing failed, 0 when it ended as it should.

### bridgeTick

```c
void bridgeTick(void)
```

Internal (macOS): the bridge's timer — accepts the bundle view's connection,
and when it has asked for a frame renders the content view at that size with
`UXView.renderAt` and sends it (black when there is no image). The content
view is made on the first request (`makeContent(0)`, or `SaverBlankView`
without one) and kept until `stop()`.
