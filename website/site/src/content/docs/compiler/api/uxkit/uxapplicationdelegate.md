---
title: UXApplicationDelegate
description: "The one protocol every UXKit program implements: build your interface in applicationDidStart, and optionally hear about resizes and answer whether the app may quit."
---

`UXApplicationDelegate` is the protocol your controller adopts to become a
program. It has one required method and two optional ones.

```c
#use <UXKit>            // or #import "UXApplication.xc"
```

## Overview

```c
protocol UXApplicationDelegate {
    i32 applicationDidStart(UXApplication* app);
    optional void windowDidResize(UXApplication* app, UXWindow* win,
                                  i32 width, i32 height);
    optional i32 applicationShouldQuit(UXApplication* app, i32 reason);
}
```

```c
class MyApp : Object <UXApplicationDelegate>
{
    i32 applicationDidStart(UXApplication* app) {
        UXView*   content = new UXView();
        UXWindow* win     = new UXWindow();
        app.addWindow(win);
        win.open((u8*)"Hello", UXGeom.make(80, 80, 240, 120), content);
        // … build the interface …
        win.tree.finalise();
        win.displayAll();
        return 0;
    }
}
```

### A delegate, not a base class

Your controller **conforms to a protocol** and does not inherit from an
application class. Its inheritance stays free for whatever your program needs,
and one small class can be the application delegate, a
[table data source](/compiler/api/uxkit/uxtabledatasource/) and a
[table delegate](/compiler/api/uxkit/uxtabledelegate/) at once. This is normal
for a single-window program.

## Topics

[applicationDidStart](#applicationdidstart) · [windowDidResize](#windowdidresize) · [applicationShouldQuit](#applicationshouldquit)

### applicationDidStart

```c
i32 applicationDidStart(UXApplication* app)
```

Runs **once**, after the toolkit is up and before the first event. Build your
interface here.

The toolkit is fully available: the driver has booted, the screen size is
known, and [`UXMetrics`](/compiler/api/uxkit/uxmetrics/) can answer form-factor
questions. Make decisions that depend on the platform here, not at construction
time.

Return `0` for success. A non-zero return means "do not continue". A program
uses it to refuse to run when something it needs is missing. The usual case is
the wiring check in an rsc file-loading app:

```c
i32 applicationDidStart(UXApplication* app) {
    if (!Builder.buildInto(content, self, W, H)) {
        Stdio.printf("FAIL: a wiring name was rejected\n");
        return 1;                      // a typo the rsc path would hit too
    }
    …
    return 0;
}
```

### windowDidResize

```c
optional void windowDidResize(UXApplication* app, UXWindow* win,
                              i32 width, i32 height)
```

The user resized a window. `width` and `height` are the **new content-area**
size.

When this runs, the native frame has finished the drag, and the toolkit has
**already reflowed the tree and repainted** using the autoresize masks. Most
programs (any whose layout springs and struts describe) ignore this method, so
it is `optional`. Implement it when anchors cannot express your layout: a view
whose contents reflow by recomputing, or one that switches arrangement at a
size threshold.

### applicationShouldQuit

```c
optional i32 applicationShouldQuit(UXApplication* app, i32 reason)
```

May the app quit now? It is asked before the app ends for one of these
reasons:

| `reason` | When |
|---|---|
| `UX_QUIT_REASON_USER` | The user quits the app: the Dock, the app menu's Quit, Command-Q (macOS) |
| `UX_QUIT_REASON_SESSION` | The session ends: log out, restart, shut down (macOS, Windows) |
| `UX_QUIT_REASON_LAST_WINDOW` | The user closed the last window, and closing it ends the app (every desktop platform) |

Answer with one of these:

| Answer | What happens |
|---|---|
| `UX_QUIT_NOW` | The app quits, or its last window closes |
| `UX_QUIT_CANCEL` | The app goes on, and the window stays open |
| `UX_QUIT_LATER` | The answer waits until the app calls [`replyToQuit`](/compiler/api/uxkit/uxapplication/#replytoquit) |

Use `UX_QUIT_LATER` when the app has work to finish or a question to ask first,
for example to try sending a message once more or to ask the user about unsaved
changes. Call `replyToQuit(true)` to let it go, or `replyToQuit(false)` to keep
it running. While the answer waits, the app isn't asked again.

```c
i32 applicationShouldQuit(UXApplication* app, i32 reason) {
    if (outbox.count() == 0) {
        return UX_QUIT_NOW;
    }
    app.setQuitReason((u8*)"Sending your messages");
    outbox.sendAll(&self.sent);          // calls sent() when it is done
    return UX_QUIT_LATER;
}
void sent(bool ok) {
    UXApplication.shared().replyToQuit(ok);
}
```

How each platform asks:

- **macOS** asks through `applicationShouldTerminate:`. While a later answer
  waits, AppKit keeps the app's run loop in its modal mode. Work posted to the
  main queue still runs, and so do the app's windows.
- **Windows** asks every top-level window with `WM_QUERYENDSESSION`, and the
  app is asked once. A later answer keeps the session from ending, and the
  shut-down screen shows [`setQuitReason`](/compiler/api/uxkit/uxapplication/#replytoquit)'s
  text; the user may still end the session there. Windows can't resume a session
  it has stopped, so `replyToQuit(true)` ends the app, and the user starts the
  log-out or shut-down again.
- **GTK** asks only when the last window is closed.
- **iOS, Android, GEM and the web** never ask. iOS and Android suspend an app,
  or end it, without asking. A web page can't wait for the answer of the worker
  that runs the app.

The method is optional. Without it, the app quits as it always has.

## What `main` does

The delegate is half of the pattern. The other half is four lines:

```c
void main(void) {
    UXApplication* app = new UXApplication();
    app.setDelegate(new MyApp());
    app.run();                            // does not return
}
```

`run` takes over. The event loop dispatches to windows, windows to views, and
controls to your callbacks. It ends when the last window closes or something
calls [`stop`](/compiler/api/uxkit/uxapplication/).

See [the driver model](/compiler/api/uxkit/guide-drivers/) for turning that
first line into a multiplatform seam.

## See also

- [`UXApplication`](/compiler/api/uxkit/uxapplication/): the run loop, windows,
  the menu bar and the event tap
- [Your first window](/compiler/api/uxkit/guide-first-window/): the whole
  pattern in forty lines
- [`UXWindow`](/compiler/api/uxkit/uxwindow/): what you open in
  `applicationDidStart`
- [`UXMetrics`](/compiler/api/uxkit/uxmetrics/): form-factor answers, available
  when it runs
