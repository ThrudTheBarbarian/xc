// UXApplication.xc — boot, the run loop, and the top of the responder chain.
//
// A program's main() is small: make an UXApplication, give it a delegate, run().
// The loop is evnt_multi — and note the AES has ALREADY consumed menu-bar and
// window-frame clicks before we see anything, so Xtg never tries to own chrome.
#import "UXWindow.xc"
#import "UXEvent.xc"
#import "UXMenu.xc"
#import "NotificationCenter.xc"
#import "UXImage.xc"
#import "UXGraphics.xc" // UXPIX_*
#import "UXString.xc"   // UXStr.toInt, for UX_AUTOQUIT
#import <PlatformCore.xc> // Platform.env: "" where there is no environment (wasm32, XTOS)
#if !(ARCH_6502 || ARCH_m68k || ARCH_wasm32 || ARCH_armv7)
#define UX_HAS_RUNLOOP 1
#import "RunLoop.xc"      // work other threads post to the UI thread (uxRunPosted)
#endif

protocol UXApplicationDelegate
    {
    i32 applicationDidStart(UXApplication * app);
    // The user resized a window (the native frame does the drag; the toolkit has already reflowed the
    // tree and repainted).  width/height are the new content-area size.  OPTIONAL — most apps whose
    // layout is fixed ignore it; an app that anchors or reflows its own views implements it.
    optional void windowDidResize(UXApplication * app, UXWindow * win, i32 width, i32 height);
    // May the app quit now?  Asked before the app is ended by the user (the Dock, the app menu's Quit,
    // Command-Q), by the session ending (log out, restart, shut down) or by the user closing its last
    // window where that ends the app (reason: UX_QUIT_REASON_*).  UX_QUIT_NOW lets it go, UX_QUIT_CANCEL
    // keeps it running, UX_QUIT_LATER holds the answer until the app calls replyToQuit (an app with
    // something unsaved tries once more, or says what would be lost).  OPTIONAL: without it the app
    // quits as before.  Not asked on iOS, Android or GEM, where the system suspends an app or ends it
    // without asking, nor on the web, where a page can't wait for the worker's answer.  (Kept last in
    // the protocol: a method's place is its index for a client built against the library.)
    optional i32 applicationShouldQuit(UXApplication * app, i32 reason);
    }

// A display the app can cover or place a window on (UXApplication.displays): its frame in UXWindow's
// screen coordinates — x to the right, y DOWN from the primary display's top edge, across the whole
// desktop — and whether it is the primary one (the display that holds the origin).
class UXDisplay : Object
    {
    i32 x;
    i32 y;
    i32 w;
    i32 h;
    bool primary;

    void init(void)
        {
        x = (i32)0;
        y = (i32)0;
        w = (i32)0;
        h = (i32)0;
        primary = false;
        }
    }

// The type of that optional method, so it can be taken as a `callback` and tested.
class UXApplication : UXResponder
    {
    UXApplicationDelegate* delegate;
    Array<UXWindow>* windows;
    weak : UXWindow* keyWindow; // the window the keyboard is talking to
    UXMenuBar* menuBar;
    // Files dropped on one of the app's windows (dragged from the Finder, the desktop, a file
    // manager): each one's path, the window, and the point in its content.  0 = drops refused.
    callback fileDropped void(u8* path, i32 window, i32 x, i32 y);
    // A row dragged out of one of the app's tables (UXTableView.setDragsRows) and dropped on a
    // window: the row's first column, the window, the point.
    callback itemDropped void(u8* item, i32 window, i32 x, i32 y);
    // The same row while it is dragged over a window, before it is dropped: (-1, -1) once it
    // has left the window, or is dropped.
    callback itemHovered void(u8* item, i32 window, i32 x, i32 y);
    bool running;
    i32 screenW;
    i32 screenH;
    Array<UXWindow>* pendingCloses; // windows a control's action asked to close (see closeWindowLater)
    Array<UXWindow>* coverWindows;  // screensaver cover windows (UXScreenSaver): not the app's own windows
    turnHook_t* turnFn;             // the app's frame clock (see everyTurn), or 0
    i32 turnMs;
    bool driverCallsTurn;           // true: the driver's own source calls turnFn, the loop does not
    i32 busyCount;                  // beginBusy calls not yet ended
    bool quitsWithLastWindow;       // closing the last window ends the app (setQuitsWhenLastWindowCloses)
    i32 quitPending;                // the UX_QUIT_REASON_* a UX_QUIT_LATER answer holds, or 0
    UXWindow* quitWindow;           // the last window whose closing waits for replyToQuit
    u8* quitReason;                 // what the platform shows while the answer waits (setQuitReason)

    // The running application (set when run() starts) and the driver.  A program built against the
    // installed library (#use <UXKit>) reaches them here: the globals the toolkit keeps them in are
    // the library's own.
    static UXApplication* shared(void)
        {
        return gApp;
        }
    static UXViewDriver* currentDriver(void)
        {
        return gDriver;
        }
    i32 exitCode; // what run() returns (quit)

    // End the app with an exit code, on every backend: where the platform owns the process's end (iOS,
    // Android) the driver ends it with rc; elsewhere the loop stops and run() returns rc, which main
    // returns.  stop() is quit(0).
    void quit(i32 rc)
        {
        exitCode = rc;
        callback q void(i32 rc) = &gDriver.appQuit;
        if (gDriver != (UXViewDriver*)0)
            {
            if (q)
                {
                q(rc);
                return;
                }
            }
        self.stop();
        }

    // ---- the system's appearance ------------------------------------------------------------------
    // Whether the system shows apps dark: AppKit's effectiveAppearance, iOS's trait collection,
    // Android's night mode, Windows' AppsUseLightTheme, GTK's dark theme preference, the web's
    // prefers-color-scheme; false where there is none.  Native controls follow it themselves; a view
    // that draws itself picks its colours from it, and UXAppearanceDidChangeNotification says when to
    // pick again (every window is redrawn after it).  A view can ask uxIsDarkAppearance() as it draws.
    bool isDarkAppearance(void)
        {
        return uxIsDarkAppearance();
        }
    // The app's own appearance, as a Settings choice sets it: 0 the system's (the default), 1 light,
    // 2 dark.  The native controls and window frames follow where the platform lets them (AppKit,
    // iOS, GTK, Android 12 on, Win32's title bars), uxIsDarkAppearance answers it, and
    // UXAppearanceDidChangeNotification is posted if the look changes.
    void setAppearance(i32 mode)
        {
        if (mode < (i32)0 || mode > (i32)2)
            {
            mode = (i32)0;
            }
        gUXAppearanceMode = mode;
        callback f void(i32 mode) = &gDriver.appearanceSet;
        if (gDriver != (UXViewDriver*)0)
            {
            if (f)
                {
                f(mode);
                }
            }
        self.appearanceChanged();
        }
    i32 appearance(void)
        {
        return gUXAppearanceMode;
        }
    // The driver's word that the appearance may have changed: asked again, and when it has, the
    // notification is posted and every window redrawn.
    void appearanceChanged(void)
        {
        // a system settings change that told the appearance may have changed reduce-motion too
        // (Windows' WM_SETTINGCHANGE, a settings snapshot): asked again, posted only if it changed
        UXAccessibility.reducedMotionChanged();
        bool now = uxAskDarkAppearance();
        if (gUXDarkKnown && now == gUXDark)
            {
            return;
            }
        gUXDark = now;
        gUXDarkKnown = true;
        Map* info = new Map();
        info.set(String.withCString((u8*)"dark"), Number.withBool(now));
        NotificationCenter.shared().post(String.withCString(UXAppearanceDidChangeNotification), (Object*)self, info);
        for (Object* o in windows)
            {
            UXWindow* w = (UXWindow* ?)o;
            if (w != (UXWindow*)0 && w.handle != (i32)0)
                {
                w.displayAll();
                }
            }
        }

    // The driver's word that the on-screen keyboard came, went or changed its height: every window places
    // its keyboard bar, and the notification is posted.
    void keyboardChanged(i32 height)
        {
        for (Object* o in windows)
            {
            UXWindow* w = (UXWindow* ?)o;
            if (w != (UXWindow*)0)
                {
                w.placeKeyboardBar();
                }
            }
        Map* info = new Map();
        info.set(String.withCString((u8*)"height"), Number.with(height));
        NotificationCenter.shared().post(String.withCString(UXKeyboardDidChangeNotification), (Object*)self, info);
        }

    void init(void)
        {
        super.init();
        delegate = (UXApplicationDelegate*)0;
        quitPending = (i32)0;
        quitWindow = (UXWindow*)0;
        quitReason = (u8*)0;
        windows = new Array();
        running = false;
        screenW = (i32)0;
        screenH = (i32)0;
        menuBar = (UXMenuBar*)0;
        fileDropped = (callback void(u8 * path, i32 window, i32 x, i32 y))0;
        itemDropped = (callback void(u8 * item, i32 window, i32 x, i32 y))0;
        itemHovered = (callback void(u8 * item, i32 window, i32 x, i32 y))0;
        pendingCloses = new Array();
        coverWindows = new Array();
        turnFn = (turnHook_t*)0;
        turnMs = (i32)0;
        driverCallsTurn = false;
        busyCount = (i32)0;
        exitCode = (i32)0;
        gUXAppearanceHook = &self.appearanceChanged;
        gUXMotionHook = &uxReducedMotionRecheck;
        gUXReopenHook = &self.reopened;
        gUXQuitHook = &self.askQuit;
        gUXKeyboardHook = &self.keyboardChanged;
        gUXEditRoleFn = &self.editRole;
        gUXWindowRoleFn = &self.windowRole;
        gUXWindowRoleStateFn = &self.windowRoleState;
        gUXEditStateFn = &self.editStateChanged;
        gUXKeyViewGoneFn = &self.keyViewGone;
        gUXMoveFocusFromFn = &self.moveFocusFrom;
        quitsWithLastWindow = true;
        gUXTrackMouse = &uxTrackMouse;
        gUXBeginDrag = &uxBeginDrag;
#ifdef UX_PLATFORM_DEFAULT
        // A program built with UXPlatform (or UXKit) gets the driver for its target here, so its
        // main never names one; a program that has chosen a driver already keeps it.
        if (gDriver == (UXViewDriver*)0)
            {
            self.setDriver(UXPlatform.driver());
            }
#endif
        }

    // Install a menu bar.  From here on GEM owns the bar: it draws it, tracks the
    // pull-down, intercepts the click inside evnt_multi, and posts MN_SELECTED.
    // Take files dropped on the app's windows.  The driver accepts a drag of files only while a
    // handler is set.
    void setFileDropHandler(callback h void(u8* path, i32 window, i32 x, i32 y))
        {
        fileDropped = h;
        }
    // A driver's report of a dropped file.  The path is the driver's; copy it to keep it.  The view
    // under the point takes it first if it will (UXView.dropUpdated / dropPerform: the file as a
    // UX_DRAG_TYPE_FILE_URL), else the app's handler.  One drop per file.
    void deliverFileDrop(u8* path, i32 window, i32 x, i32 y)
        {
        UXWindow* w = self.windowWithHandle(window);
        bool took = false;
        if (w != (UXWindow*)0)
            {
            UXDragSession* s = UXApplication.fileSession(path);
            took = w.dragDrop(s, x, y);
            }
        gUXDragSession = (UXDragSession*)0;
        callback h void(u8 * path, i32 window, i32 x, i32 y) = fileDropped;
        if (!took && h)
            {
            h(path, window, x, y);
            }
        self.displayIfNeeded(); // it came from outside the run loop: draw what it changed now
        }
    // Files being dragged over one of the app's windows, before they are dropped (where the driver
    // reports it): (x, y) in its content, (-1, -1) once the drag has left.  The view under the point
    // is asked whether it would take a file.
    void deliverFileHover(i32 window, i32 x, i32 y)
        {
        UXWindow* w = self.windowWithHandle(window);
        if (w == (UXWindow*)0)
            {
            return;
            }
        if (gUXDragSession == (UXDragSession*)0)
            {
            gUXDragSession = UXApplication.fileSession((u8*)"");
            }
        if (x < (i32)0)
            {
            w.dragLeft(gUXDragSession);
            gUXDragSession = (UXDragSession*)0;
            }
        else
            {
            w.dragOver(gUXDragSession, x, y);
            }
        self.displayIfNeeded();
        }
    // A drag of a file: its path as a file:// URL.
    static UXDragSession* fileSession(u8* path)
        {
        UXDragSession* s = UXDragSession.begin((Object*)0, new UXPasteboard(), (i32)UX_DRAG_COPY | (i32)UX_DRAG_LINK);
        u8* url = UXPasteboard.fileURLOf(path);
        s.offer((u8*)UX_DRAG_TYPE_FILE_URL, url);
        UXStr.drop(url);
        return s;
        }
    // The drag of a row of one of the app's tables, from its first report to its drop: the row's own
    // types where its table offers them (gUXDragSource), and always its text.
    static UXDragSession* rowSession(u8* item)
        {
        // a drag of another row (the last one was let go without a drop): a session of its own
        if (gUXDragSession != (UXDragSession*)0 && (gUXDragItem == (String*)0 || item == (u8*)0 ||
                                                    !UXPasteboard.streq(gUXDragItem.cString(), item)))
            {
            gUXDragSession = (UXDragSession*)0;
            }
        if (gUXDragSession == (UXDragSession*)0)
            {
            gUXDragItem = item != (u8*)0 ? String.withCString(item) : (String*)0;
            UXDragSession* s = gUXDragSource != (UXDragSource*)0 ? UXDragSession.withSource(gUXDragSource, (i32)UX_DRAG_COPY | (i32)UX_DRAG_MOVE)
                                                                  : UXDragSession.begin((Object*)0, new UXPasteboard(), (i32)UX_DRAG_COPY | (i32)UX_DRAG_MOVE);
            if (!s.offers((u8*)UX_DRAG_TYPE_TEXT) && item != (u8*)0)
                {
                s.offer((u8*)UX_DRAG_TYPE_TEXT, item);
                }
            gUXDragSession = s;
            }
        return gUXDragSession;
        }

    // Take rows dragged out of the app's own tables and dropped on its windows.
    void setItemDropHandler(callback h void(u8* item, i32 window, i32 x, i32 y))
        {
        itemDropped = h;
        }
    // Follow such a row while it is dragged over the app's windows: a preview of the drop.
    void setItemHoverHandler(callback h void(u8* item, i32 window, i32 x, i32 y))
        {
        itemHovered = h;
        }
    // A row being dragged over a window: the view under the point first (UXView.dropUpdated), and the
    // app's hover handler when no view would take it, or once the drag has left (-1, -1).
    void deliverItemHover(u8* item, i32 window, i32 x, i32 y)
        {
        UXWindow* w = self.windowWithHandle(window);
        UXDragSession* s = UXApplication.rowSession(item);
        i32 op = (i32)UX_DRAG_NONE;
        if (w != (UXWindow*)0)
            {
            if (x < (i32)0)
                {
                w.dragLeft(s);
                }
            else
                {
                op = w.dragOver(s, x, y);
                }
            }
        callback h void(u8 * item, i32 window, i32 x, i32 y) = itemHovered;
        if (h)
            {
            if (op == (i32)UX_DRAG_NONE)
                {
                h(item, window, x, y);
                }
            else
                {
                h(item, window, (i32)-1, (i32)-1); // a view is showing where it lands: no preview of the app's
                }
            }
        self.displayIfNeeded(); // it came from outside the run loop: draw what it changed now
        }
    // The row was dropped: to the view under the point if it takes it, else the app's handler.  Answers
    // whether a view took it.
    bool deliverItemDrop(u8* item, i32 window, i32 x, i32 y)
        {
        UXWindow* w = self.windowWithHandle(window);
        UXDragSession* s = UXApplication.rowSession(item);
        bool took = w != (UXWindow*)0 && w.dragDrop(s, x, y);
        gUXDragSession = (UXDragSession*)0;
        gUXDragSource = (UXDragSource*)0;
        callback h void(u8 * item, i32 window, i32 x, i32 y) = itemDropped;
        if (!took && h)
            {
            h(item, window, x, y);
            }
        self.displayIfNeeded(); // it came from outside the run loop: draw what it changed now
        return took;
        }
    // A drag out of one of the app's views (a table's row, or any view: UXView.beginDrag) starts: what it
    // offers comes from src, with the operations it allows; item is its text, and the key the hover and
    // drop handlers are given.  The session is made now, so a drag that offers no text has none added.
    static void beginItemDrag(UXDragSource* src, i32 ops, u8* item)
        {
        uxBeginRowDrag(src);
        gUXDragSession = UXDragSession.withSource(src, ops);
        gUXDragItem = item != (u8*)0 ? String.withCString(item) : (String*)0;
        }
    // Follow a drag the toolkit tracks itself (the backends whose views follow a press modally, and the
    // tables the toolkit draws) from (x0, y0) in window win to its release: each step to the view under
    // the pointer, the release as a drop.  With wait, it starts only once the press has moved past
    // UX_DRAG_THRESHOLD (a press let go before that is a click: false).  With reportStart, the hover is
    // first told where it began (an outline's line starts at the row).  Answers whether it ran; *op is
    // the operation the drop took (UX_DRAG_NONE when nothing took it).
    // The window a followed drag is over now: the one the pointer is over if it is another of the app's
    // windows (*x, *y become that window's content point), else win with *x, *y as stepped.  Tests set
    // gUXDragPointerWin (and gUXDragPointerX/Y) to stand in for a pointer they cannot move.
    static i32 dragWindowAt(i32 win, i32* x, i32* y)
        {
        if (gUXDragPointerWin > (i32)0)
            {
            *x = gUXDragPointerX;
            *y = gUXDragPointerY;
            return gUXDragPointerWin;
            }
        callback f i32(i32 * px, i32 * py) = &gDriver.pointerWindow;
        if (f)
            {
            i32 px = (i32)0;
            i32 py = (i32)0;
            i32 h = f(&px, &py);
            if (h > (i32)0 && h != win && gApp.windowWithHandle(h) != (UXWindow*)0)
                {
                *x = px;
                *y = py;
                return h;
                }
            }
        return win;
        }
    static bool followItemDrag(UXDragSource* src, i32 ops, u8* item, i32 win, i32 x0, i32 y0, bool wait,
                               bool reportStart, i32* op)
        {
        *op = (i32)UX_DRAG_NONE;
        if (gApp == (UXApplication*)0 || gDriver == (UXViewDriver*)0 || !gDriver.dragTrackingIsModal())
            {
            return false;
            }
        i32 x = x0;
        i32 y = y0;
        i32 over = win; // the window the drag is over (it may cross to another of the app's windows)
        bool moved = !wait;
        if (moved)
            {
            UXApplication.beginItemDrag(src, ops, item);
            }
        while (gDriver.trackDragStep(&x, &y) != (i32)0)
            {
            if (!moved && UXView.dragThresholdPassed(x0, y0, x, y))
                {
                moved = true;
                UXApplication.beginItemDrag(src, ops, item);
                if (reportStart)
                    {
                    gApp.deliverItemHover(item, win, x0, y0);
                    }
                }
            if (moved)
                {
                i32 hx = x;
                i32 hy = y;
                i32 h = UXApplication.dragWindowAt(win, &hx, &hy);
                if (h != over)
                    {
                    gApp.deliverItemHover(item, over, (i32)-1, (i32)-1); // left the window it was over
                    over = h;
                    }
                gApp.deliverItemHover(item, h, hx, hy);
                }
            }
        if (!moved)
            {
            return false;
            }
        i32 dx = x;
        i32 dy = y;
        i32 at = UXApplication.dragWindowAt(win, &dx, &dy); // where it is let go: maybe another window
        if (at != over)
            {
            gApp.deliverItemHover(item, over, (i32)-1, (i32)-1);
            }
        gApp.deliverItemHover(item, at, (i32)-1, (i32)-1);
        UXDragSession* s = gUXDragSession;
        if (gApp.deliverItemDrop(item, at, dx, dy))
            {
            *op = s != (UXDragSession*)0 && s.operation != (i32)UX_DRAG_NONE ? s.operation : (i32)UX_DRAG_COPY;
            }
        return true;
        }

    void setMenuBar(UXMenuBar* mb)
        {
        menuBar = mb;
        mb.install(screenW);
        self.editStateChanged();
        }

    void setDelegate(UXApplicationDelegate* d)
        {
        delegate = d;
        }

    // Select the backend.  Source clients can assign the `gDriver` global directly; clients
    // linking libUXKit.so through `<UXKit>` cannot name that global, so they hand the driver here
    // (the driver is the neutral protocol type — this adds no GEM coupling to UXApplication).
    // The one driver setup, the same on every backend: the app takes the platform's driver and the
    // driver learns its app (UXViewDriver.appAttached).  Windows show unless setHeadless(true).
    void setDriver(UXViewDriver* d)
        {
        gDriver = d;
        if (d != (UXViewDriver*)0)
            {
            d.appAttached((pointer)self);
            }
        }
    // Before run: realize and paint without showing windows, where the platform has that mode (macOS;
    // GL views keep their contexts).  For an app's own headless test runs; the source is the same.
    void setHeadless(bool on)
        {
        if (gDriver != (UXViewDriver*)0)
            {
            gDriver.setHeadless(on);
            }
        }
    i32 screenWidth(void)
        {
        return screenW;
        }
    i32 screenHeight(void)
        {
        return screenH;
        }

    // Boot GEM.  This is the ~20 lines every C GEM app copy-pastes; now it lives
    // in one place, and the app never sees it.
    //
    // NOTE: this is the SERVER path — it initialises the AES, which means the
    // process running it IS the window system (see doc/AES-SERVER.md).  That is
    // true today because aesdesk is the only GEM process, but it is not what an
    // application should do: libGEM's window list is a per-process static, so a
    // second GEM process would get a PRIVATE AES drawing to the same framebuffer.
    //
    // Once the AES server lands this becomes attach(): connect, get an ap_id, get
    // a backing surface.  Nothing else in Xtg changes — views, the responder chain,
    // the draw seam, target/action, the run loop and the .rsc rsc path all sit ON
    // the AES API rather than underneath it, so the split is invisible to them.
    // The BACKEND IS INJECTED, not chosen here — so UXApplication names no GEM type and its
    // whole graph compiles for win64.  The program's bootstrap sets `gDriver` before run()
    // (UXBoot for the GEM tests/demos; `new UXWin32Driver()` for a Win32 app); boot() just
    // brings the chosen backend up.  A null driver here means nobody selected a backend.
    bool boot(void)
        {
        if (gDriver == (UXViewDriver*)0)
            {
            return false;
            }
        return gDriver.boot(&screenW, &screenH); // the driver owns its graphics + theme
        }

    // A view was hidden or disabled (gUXKeyViewGoneFn): the window whose tree it is in moves its
    // keyboard on if the keyboard was there.
    void keyViewGone(UXViewTree* t, u32 index)
        {
        for (u32 i = (u32)0; i < windows.count(); i = i + (u32)1)
            {
            UXWindow* w = (UXWindow*)windows.get(i);
            if (w.tree == t)
                {
                w.keyViewGone((UXView* ?)t.viewAt(index));
                return;
                }
            }
        }

    // The keyboard on from a view (a native text view's Tab), in the window whose tree it is in.
    void moveFocusFrom(UXViewTree* t, u32 index, bool forward)
        {
        for (u32 i = (u32)0; i < windows.count(); i = i + (u32)1)
            {
            UXWindow* w = (UXWindow*)windows.get(i);
            if (w.tree == t)
                {
                w.moveFocusFrom((UXView* ?)t.viewAt(index), forward);
                return;
                }
            }
        }

    // ---- the Edit menu ---------------------------------------------------------
    // An Edit role ("copy", "paste"...) offered to the key window's responder chain, which ends at the
    // application: perform it, or only ask whether it would be taken.  Asked only, an untaken role is
    // still enabled when the native control with the focus would take it (a text field's own copy).
    bool editRole(u8* role, bool perform)
        {
        bool took = keyWindow != (UXWindow*)0 ? keyWindow.editRole(role, perform) : UXResponder.editRoleFrom((UXResponder*)self, role, perform);
        if (took || perform || gDriver == (UXViewDriver*)0)
            {
            return took;
            }
        callback n i32(u8* r) = &gDriver.editRoleNativeValid;
        return n ? n(role) != (i32)0 : false;
        }
    // A Window or application menu role for an item with no action of its own, where the backend's menu
    // does not carry it out itself (everywhere but macOS, whose own items do): "minimize" and "zoom" on
    // the key window (else the frontmost), "front" raises every window, "hide" minimises them all (the
    // nearest thing to hiding an app outside macOS) and "showAll" brings them back.  "hideOthers" hides the
    // other apps, which only macOS can do: false, nothing done.
    bool windowRole(u8* role)
        {
        UXWindow* w = keyWindow;
        if (w == (UXWindow*)0 && windows.count() > (u32)0)
            {
            w = (UXWindow*)windows.get(windows.count() - (u32)1);
            }
        if (UXStr.same(role, (u8*)"minimize"))
            {
            if (w != (UXWindow*)0)
                {
                w.minimize();
                }
            return true;
            }
        if (UXStr.same(role, (u8*)"zoom"))
            {
            if (w != (UXWindow*)0)
                {
                w.zoom();
                }
            return true;
            }
        if (UXStr.same(role, (u8*)"fullscreen"))
            {
            if (w != (UXWindow*)0 && UXWindow.canFullScreen())
                {
                w.toggleFullScreen();
                }
            return true;
            }
        if (UXStr.same(role, (u8*)"toggleToolbar"))
            {
            if (w != (UXWindow*)0 && w.hasToolbar())
                {
                w.setToolbarVisible(!w.isToolbarVisible());
                }
            return true;
            }
        bool front = UXStr.same(role, (u8*)"front");
        bool hide = UXStr.same(role, (u8*)"hide");
        bool showAll = UXStr.same(role, (u8*)"showAll");
        if (!front && !hide && !showAll)
            {
            return false;
            }
        for (u32 i = (u32)0; i < windows.count(); i = i + (u32)1)
            {
            UXWindow* x = (UXWindow*)windows.get(i);
            if (!x.isOpen() || !x.isVisible() || x == w)
                {
                continue;
                }
            if (hide)
                {
                x.minimize();
                }
            else
                {
                if (x.isMinimized())
                    {
                    x.restore();
                    }
                x.orderFront();
                }
            }
        if (w != (UXWindow*)0 && w.isOpen() && w.isVisible())
            {
            if (hide)
                {
                w.minimize();
                }
            else
                {
                if (w.isMinimized())
                    {
                    w.restore();
                    }
                w.orderFront(); // the key window last, so it ends in front
                }
            }
        return true;
        }
    // A stateful window role's state off macOS, as its menu opens (gUXWindowRoleStateFn): "fullscreen" is
    // Enter or Exit Full Screen, dimmed where the platform has none; "toggleToolbar" is Hide or Show
    // Toolbar, dimmed when the key window has no toolbar.  -1 for any other role.
    i32 windowRoleState(u8* role, u8** title)
        {
        bool fs = UXStr.same(role, (u8*)"fullscreen");
        bool tb = UXStr.same(role, (u8*)"toggleToolbar");
        if (!fs && !tb)
            {
            return (i32)-1;
            }
        UXWindow* w = keyWindow;
        if (w == (UXWindow*)0 && windows.count() > (u32)0)
            {
            w = (UXWindow*)windows.get(windows.count() - (u32)1);
            }
        if (fs)
            {
            bool on = w != (UXWindow*)0 && w.isFullScreen();
            *title = on ? (u8*)"Exit Full Screen" : (u8*)"Enter Full Screen";
            return w != (UXWindow*)0 && UXWindow.canFullScreen() ? (i32)1 : (i32)0;
            }
        bool has = w != (UXWindow*)0 && w.hasToolbar();
        *title = has && !w.isToolbarVisible() ? (u8*)"Show Toolbar" : (u8*)"Hide Toolbar";
        return has ? (i32)1 : (i32)0;
        }
    // What has the keyboard changed: the menu bar's Edit items revalidate.
    void editStateChanged(void)
        {
        if (menuBar != (UXMenuBar*)0)
            {
            menuBar.validateEditItems();
            }
        }
    void setKeyWindow(UXWindow* w)
        {
        if (keyWindow != w)
            {
            keyWindow = w;
            self.editStateChanged();
            }
        }

    void addWindow(UXWindow* w)
        {
        windows.add(w);
        w.setNextResponder(self); // window -> application
        if (keyWindow == (UXWindow*)0)
            {
            keyWindow = w;
            }
        }

    // Cover windows (UXScreenSaver): kept apart from the app's own windows so closing the last ordinary
    // window still ends the app and the Windows menu never lists a cover — but events tagged with its
    // handle and the repaint pass reach it.
    void addCoverWindow(UXWindow* w)
        {
        if (w == (UXWindow*)0)
            {
            return;
            }
        coverWindows.add(w);
        w.setNextResponder(self);
        }
    void removeCoverWindow(UXWindow* w)
        {
        if (w == (UXWindow*)0)
            {
            return;
            }
        for (u32 i = (u32)0; i < coverWindows.count(); i = i + (u32)1)
            {
            UXWindow* wi = (UXWindow* ?)coverWindows.get(i);
            if (wi != (UXWindow*)0 && wi.handle == w.handle)
                {
                coverWindows.removeAt(i);
                return;
                }
            }
        }
    // The displays the app can cover or place a window on: each one's frame in the same top-left screen
    // coordinates as UXWindow frames (y down from the primary display's top) and whether it is the
    // primary one.  From the driver's displayList where the platform lists them (macOS NSScreen.screens,
    // Windows EnumDisplayMonitors, GTK's monitors); elsewhere one display of the screen size the app
    // booted with.
    Array* displays(void)
        {
        Array* out = new Array();
        callback f i32(i32* buf, i32 cap) = &gDriver.displayList;
        if (f)
            {
            i32 buf[40]; // 8 displays of 5 i32s each: x, y, w, h, primary
            i32 n = f(&buf[0], (i32)8);
            for (i32 i = (i32)0; i < n && i < (i32)8; i = i + (i32)1)
                {
                UXDisplay* d = new UXDisplay();
                d.x = buf[i * (i32)5];
                d.y = buf[i * (i32)5 + (i32)1];
                d.w = buf[i * (i32)5 + (i32)2];
                d.h = buf[i * (i32)5 + (i32)3];
                d.primary = buf[i * (i32)5 + (i32)4] != (i32)0;
                out.add(d);
                }
            }
        if (out.count() == (u16)0 && screenW > (i32)0 && screenH > (i32)0)
            {
            UXDisplay* d = new UXDisplay();
            d.x = (i32)0;
            d.y = (i32)0;
            d.w = screenW;
            d.h = screenH;
            d.primary = true;
            out.add(d);
            }
        return out;
        }

    // End the run loop, on every backend: the neutral loop sees `running` go false, and a platform
    // loop (AppKit's) is told to end too.
    void stop(void)
        {
        running = false;
        if (gDriver != (UXViewDriver*)0)
            {
            gDriver.requestStop();
            }
        }

    // Work the user is waiting for, such as a long computation on a worker thread: between beginBusy
    // and endBusy the platform must not slow the app down because its windows are hidden or behind
    // others (App Nap on macOS, power throttling on Windows).  The system may still sleep when idle.
    // `reason` says why, where the platform records it.  Calls nest: the app is busy until every
    // beginBusy has its endBusy.  Call both on the UI thread.
    void beginBusy(u8* reason)
        {
        busyCount = busyCount + (i32)1;
        if (busyCount == (i32)1 && gDriver != (UXViewDriver*)0)
            {
            gDriver.setBusy(true, reason);
            }
        }
    void endBusy(void)
        {
        if (busyCount == (i32)0)
            {
            return;
            }
        busyCount = busyCount - (i32)1;
        if (busyCount == (i32)0 && gDriver != (UXViewDriver*)0)
            {
            gDriver.setBusy(false, (u8*)0);
            }
        }

    // The application's icon while it runs: the Dock tile on macOS, the taskbar, Alt-Tab and title-bar
    // icon on Windows (every window, including ones opened later), the page's favicon on the web.  The
    // pixels are copied, so the image may change or go afterwards; set it again to change the icon (a
    // status variant, say).  true when the platform shows it; false where only the app's PACKAGE gives
    // it an icon (iOS, Android, GTK, GEM), which is xcc's packaging step and not a call.
    bool setIcon(UXImage* img)
        {
        if (img == (UXImage*)0 || img.px == (u32*)0)
            {
            return false;
            }
        return gDriver.appSetIcon((u8*)img.px, img.w, img.h, (i32)UXPIX_ARGB32);
        }
    // The same from raw pixels: UXPIX_RGBA bytes (a decoded PNG) or UXPIX_ARGB32 words.
    bool setIconPixels(u8* data, i32 w, i32 h, i32 format)
        {
        if (data == (u8*)0 || w <= (i32)0 || h <= (i32)0)
            {
            return false;
            }
        return gDriver.appSetIcon(data, w, h, format);
        }

    // Close ONE window: destroy its native window, drop it from the list, and quit the app only when
    // that was the last one (closing a secondary window must leave the others — and the app — running).
    void closeWindow(UXWindow* w)
        {
        for (u32 i = (u32)0; i < coverWindows.count(); i = i + (u32)1)
            {
            UXWindow* wi = (UXWindow* ?)coverWindows.get(i);
            if (wi != (UXWindow*)0 && wi.handle == w.handle)
                {
                coverWindows.removeAt(i);
                w.close(); // a cover is not one of the app's windows: never ends the app
                return;
                }
            }
        i32 n = (i32)windows.count();
        for (i32 i = (i32)0; i < n; i = i + (i32)1)
            {
            UXWindow* wi = (UXWindow* ?)windows.get((u32)i);
            if (wi != (UXWindow*)0 && wi.handle == w.handle)
                {
                windows.removeAt((u32)i);
                break;
                }
            }
        if (keyWindow == w)
            {
            keyWindow = windows.count() > (u16)0 ? (UXWindow * ?) windows.get((u32)0) : (UXWindow*)0;
            }
        w.close(); // destroy the native window (handle -> 0)
        // last window closed -> quit, unless the app stays without windows (a Mac app's way)
        if (windows.count() == (u16)0 && quitsWithLastWindow)
            {
            self.stop();
            }
        }
    // ---- may the app quit now? ------------------------------------------------------------------
    // Asks the delegate (applicationShouldQuit), for the drivers and the close of the last window:
    // UX_QUIT_NOW when there is no delegate method.  A UX_QUIT_LATER answer is held for replyToQuit.
    i32 askQuit(i32 reason)
        {
        if (quitPending != (i32)0)
            {
            return (i32)UX_QUIT_LATER; // asked already, the answer still to come
            }
        i32 ans = (i32)UX_QUIT_NOW;
        if (delegate != (UXApplicationDelegate*)0)
            {
            callback f i32(UXApplication * app, i32 why) = &delegate.applicationShouldQuit;
            if (f)
                {
                ans = f(self, reason);
                }
            }
        if (ans == (i32)UX_QUIT_LATER)
            {
            quitPending = reason;
            }
        return ans == (i32)UX_QUIT_CANCEL || ans == (i32)UX_QUIT_LATER ? ans : (i32)UX_QUIT_NOW;
        }
    // The answer to a UX_QUIT_LATER, from any later turn: true lets the app quit (or its last window
    // close), false keeps it running.  Nothing when no answer is waiting.
    void replyToQuit(bool ok)
        {
        i32 r = quitPending;
        if (r == (i32)0)
            {
            return;
            }
        quitPending = (i32)0;
        if (r == (i32)UX_QUIT_REASON_LAST_WINDOW)
            {
            UXWindow* w = quitWindow;
            quitWindow = (UXWindow*)0;
            if (ok && w != (UXWindow*)0 && w.isOpen())
                {
                self.closeWindow(w);
                }
            return;
            }
        callback f void(bool yes) = &gDriver.quitReply;
        if (gDriver != (UXViewDriver*)0)
            {
            if (f)
                {
                f(ok);
                return;
                }
            }
        if (ok)
            {
            self.stop();
            }
        }
    bool isQuitPending(void)
        {
        return quitPending != (i32)0;
        }
    // What the platform shows while a UX_QUIT_LATER answer waits, where it shows something (Windows
    // lists the app as keeping the session from ending, with this text).  Copied.
    void setQuitReason(u8* text)
        {
        UXStr.drop(quitReason);
        quitReason = UXStr.keep(text);
        }
    u8* quitReasonText(void)
        {
        return quitReason != (u8*)0 ? quitReason : (u8*)"Saving your work";
        }
    // The first window on the screen (not hidden), or nil.
    UXWindow* firstVisibleWindow(void)
        {
        for (u32 i = (u32)0; i < windows.count(); i = i + (u32)1)
            {
            UXWindow* wi = (UXWindow* ?)windows.get(i);
            if (wi != (UXWindow*)0 && wi.isVisible())
                {
                return wi;
                }
            }
        return (UXWindow*)0;
        }
    // Whether closing the last window ends the app: yes by default (on every platform).  A Mac app
    // that keeps running with no window open (Mail, until Cmd-Q) says false, and shows a window again
    // when UXApplicationShouldReopenNotification comes (its Dock icon clicked).  quit() still ends it.
    void setQuitsWhenLastWindowCloses(bool q)
        {
        quitsWithLastWindow = q;
        }
    bool quitsWhenLastWindowCloses(void)
        {
        return quitsWithLastWindow;
        }
    // The driver's word that the app's icon was clicked while it runs: told to the app.
    void reopened(bool visible)
        {
        Map* info = new Map();
        info.set(String.withCString((u8*)"hasVisibleWindows"), Number.withBool(visible));
        NotificationCenter.shared().post(String.withCString(UXApplicationShouldReopenNotification), (Object*)self, info);
        }
    // Close a window SAFELY from inside a control's action.  A native button's click is handled inside the
    // backend's window proc (Win32 SENDs WM_COMMAND), so destroying that window there (DestroyWindow) frees
    // it mid-message and crashes.  Queue it instead; the run loop closes it once the proc has returned.
    void closeWindowLater(UXWindow* w)
        {
        if (w != (UXWindow*)0)
            {
            pendingCloses.add(w);
            }
        }
    void drainPendingCloses(void)
        {
        while (pendingCloses.count() > (u16)0)
            {
            UXWindow* w = (UXWindow* ?)pendingCloses.get((u32)0);
            pendingCloses.removeAt((u32)0);
            if (w != (UXWindow*)0 && w.isOpen())
                {
                self.closeWindow(w);
                }
            }
        }
    // interactive AppKit reads this to break [NSApp run]
    bool isRunning(void)
        {
        return running;
        }

    // Drain whatever gemd has already said, without blocking.
    //
    // Under gemd a lot of the truth is ASYNCHRONOUS. Ask for a rect and gemd clamps it;
    // report a content size and gemd takes 16px of your work area for a scrollbar. Neither
    // answer lands in your window until you run an evnt_multi, because that is where the
    // client library absorbs MSG_SIZED / MSG_MOVED / MSG_VSLID and updates its window list.
    //
    // So a client that sets something and immediately reads it back is reading its own
    // request, not gemd's answer. pump() is how you wait for the answer: one evnt_multi with
    // a short timer, which returns as soon as the messages are in.
    void pump(i32 ms)
        {
        UXEvent* ev = new UXEvent();
        gDriver.pumpMessages(ms, ev); // drains window messages, not input
        self.dispatchEvent(ev);
        }

    // A live client's frame clock.  fn() is called once per turn, at most every ms milliseconds
    // (0 = as often as the loop turns), from outside any draw; passing (0, 0) stops it.  The
    // DRIVER decides who does the calling -- see UXViewDriver.setTurnHook, whose answer this
    // remembers: true means the driver armed its own source and the loop keeps its hands off,
    // false means the loop paces itself (a `ms` wait before nextEvent, then fn after the draws).
    // A client that needs to know whether the clock it asked for is the clock it got reads
    // `turnIsDriven()` rather than assuming.
    void everyTurn(turnHook_t* fn, i32 ms)
        {
        turnFn = fn;
        turnMs = ms;
        driverCallsTurn = gDriver.setTurnHook(fn, ms);
        }

    // True where the driver's own source calls the turn hook, false where the neutral loop does.
    bool turnIsDriven(void)
        {
        return driverCallsTurn;
        }

    // The delegate's start moment, factored so BOTH loop shapes share it: the
    // neutral loop below runs it inline; a driver that owns the loop (iOS)
    // calls it from its native start callback (didFinishLaunching) — the
    // settled B+A model, run() staying one call in app code either way.
    i32 startDelegate(void)
        {
        if (delegate == (UXApplicationDelegate*)0)
            {
            return (i32)2;
            }
        // run() booted before handing over, when the platform's shell did not exist yet; only now
        // does the driver know the USABLE screen (a safe area, system bars).  Ask again, so an app
        // sizing its window to the screen in applicationDidStart gets the size it can really use.
        gDriver.boot(&screenW, &screenH);
        i32 rc = delegate.applicationDidStart(self);
        if (rc == (i32)0)
            {
            self.displayIfNeeded();
            }
        return rc;
        }

    // The run loop.  One event; dispatch; repeat — except where the PLATFORM
    // insists on owning the loop (iOS): there run() hands the thread to the
    // driver's native loop, which never returns, and the app's life continues
    // through the driver's callbacks.  The one sanctioned loop inversion
    // (private:PLAN-UXKIT.md, the spiked decision); every other backend keeps the
    // blocking shape below, byte-identical.
    i32 run(void)
        {
        if (!self.boot())
            {
            return (i32)1;
            }
        if (delegate == (UXApplicationDelegate*)0)
            {
            return (i32)2;
            }
        gApp = self; // a modal drag loop (table select / scrollbar) repaints through it

        // running BEFORE the delegate runs, so a delegate that calls stop() during
        // start-up (a test, a one-shot tool) is honoured rather than ignored.
        running = true;
#if UX_HAS_RUNLOOP
        // Blocks other threads post to RunLoop.main() run on this thread: the poster's wake nudges
        // the driver, and the driver calls uxRunPosted here.  One wake now, for what came before.
        gDriver.setPostedHook(&uxRunPosted);
        RunLoop.main().setWakeHook(block void(void) { gDriver.wakeForPosted(); }, true);
        gDriver.wakeForPosted();
#endif
        if (gDriver.driverOwnsRunLoop())
            {
            gDriver.runLoop(); // never returns; startDelegate() fires from the driver
            return (i32)0;
            }
        i32 rc = delegate.applicationDidStart(self);
        if (rc != (i32)0)
            {
            return rc;
            }

        // UX_AUTOQUIT=<ms>: stop after that long, by the same path as stop() (an unattended run of an
        // app that would otherwise wait for a person; a killed one reports nothing and, under Wine,
        // leaves its devices running).  The platform keeps the time where it owns the wait.
        i32 quitAt = (i32)0;
        i32 aq = UXStr.toInt(Platform.env(String.withCString((u8*)"UX_AUTOQUIT")).cString());
        if (aq > (i32)0 && !gDriver.stopAfterMs(aq))
            {
            quitAt = gDriver.nowMs() + aq;
            }

        // One event object, reused: allocating inside the loop churns the heap.
        UXEvent* ev = new UXEvent();
        while (running)
            {
            // With a frame clock the app drives us, so the wait must END: `ms` is how long
            // nextEvent may block before the turn comes round anyway (0 keeps the old
            // block-until-there-is-one behaviour).  A driver that armed its own source answers
            // nextEvent exactly as before and fires fn itself.
            i32 wait = (turnFn != (turnHook_t*)0 && !driverCallsTurn) ? turnMs : (i32)0;
            if (quitAt != (i32)0)
                {
                i32 left = quitAt - gDriver.nowMs();
                if (left <= (i32)0)
                    {
                    self.stop();
                    break;
                    }
                wait = wait > (i32)0 && wait < left ? wait : left;
                }
            gDriver.nextEvent(wait, ev); // block for the next input or window message
            self.dispatchEvent(ev);
            if (gNeedsDisplay)
                {
                self.displayIfNeeded();
                }
            self.drainPendingCloses(); // now safe: no window proc is on the stack
            if (turnFn != (turnHook_t*)0 && !driverCallsTurn)
                {
                turnFn(); // the app's turn: after the draws, outside them
                }
            }
        return exitCode;
        }

    // One repaint per loop iteration, however many views asked for it — and each
    // window repaints only the UNION of the rects its views marked.  A window whose
    // views said nothing costs a single bool test.
    void displayIfNeeded(void)
        {
        if (!gNeedsDisplay)
            {
            return;
            }
        gNeedsDisplay = false;
        for (Object* o in windows)
            {
            UXWindow* w = (UXWindow* ?)o;
            if (w != (UXWindow*)0)
                {
                w.display();
                }
            }
        for (Object* o in coverWindows)
            {
            UXWindow* w = (UXWindow* ?)o;
            if (w != (UXWindow*)0)
                {
                w.display();
                }
            }
        }

    // A TAP on the event stream: every event passes through dispatchEvent, so one hook here sees the
    // lot.  The event recorder is the reason it exists — a recorder cannot capture what it cannot
    // see, and the run loop is the only place the whole stream is in one piece.  The tap is called
    // BEFORE dispatch and must not consume: it is a tee, not a filter.  Replay feeds dispatchMouse /
    // dispatchKey directly, below the tap, so a replay is never itself recorded.
    void setEventTap(callback t void(UXEvent* e))
        {
        gEventTap = t;
        }

    // Dispatch one neutral event.  The driver already decoded the backend's native message,
    // so this names no GEM constant — it is the same on every host.
    void dispatchEvent(UXEvent* ev)
        {
        if (gEventTap != (callback void(UXEvent * e))0)
            {
            gEventTap(ev);
            }
        u8 k = ev.kind;
        if (k == (u8)UXEventMouseDown)
            {
            // A backend that knows WHICH window was clicked tags ev.handle (Win32: client coords can't
            // tell windows apart); one that reports screen coords (GEM) leaves it 0 and we hit-test by point.
            UXWindow* w = ev.handle != (i32)0 ? self.windowWithHandle(ev.handle) : self.windowAt((i32)ev.x, (i32)ev.y);
            if (w != (UXWindow*)0)
                {
                self.setKeyWindow(w); // clicking a window gives it the keyboard
                w.dispatchMouse(ev);
                }
            }
        else if (k == (u8)UXEventMagnify)
            {
            UXWindow* w = self.windowWithHandle(ev.handle);
            if (w != (UXWindow*)0)
                {
                w.dispatchMagnify(ev);
                }
            }
        else if (k == (u8)UXEventWheel)
            {
            // The wheel acts on the window it happened over (the driver tagged it), not the key window.
            UXWindow* w = self.windowWithHandle(ev.handle);
            if (w != (UXWindow*)0)
                {
                w.dispatchWheel(ev);
                }
            }
        else if (k == (u8)UXEventMouseMoved)
            {
            // Hover is like the wheel: it acts on the window it is over, and takes no focus.
            UXWindow* w = ev.handle != (i32)0 ? self.windowWithHandle(ev.handle) : self.windowAt((i32)ev.x, (i32)ev.y);
            if (w != (UXWindow*)0)
                {
                w.dispatchMouseMoved(ev);
                }
            }
        else if (k == (u8)UXEventRightMouseDown)
            {
            // Like a click: it gives the window the keyboard and acts on the point under the pointer.
            UXWindow* w = ev.handle != (i32)0 ? self.windowWithHandle(ev.handle) : self.windowAt((i32)ev.x, (i32)ev.y);
            if (w != (UXWindow*)0)
                {
                self.setKeyWindow(w);
                w.dispatchRightMouse(ev);
                }
            }
        else if (k == (u8)UXEventOtherMouseDown)
            {
            UXWindow* w = ev.handle != (i32)0 ? self.windowWithHandle(ev.handle) : self.windowAt((i32)ev.x, (i32)ev.y);
            if (w != (UXWindow*)0)
                {
                self.setKeyWindow(w);
                w.dispatchOtherMouse(ev);
                }
            }
        else if (k == (u8)UXEventKeyUp)
            {
            if (keyWindow != (UXWindow*)0)
                {
                keyWindow.dispatchKeyUp(ev);
                }
            }
        else if (k == (u8)UXEventKeyDown)
            {
            // The key window's input filter first (a cover takes every key, shortcuts included), then
            // a menu shortcut, then the KEY WINDOW routes it — not "the first window", which is only
            // ever right by accident.
            UXWindow* kw = keyWindow;
            bool took = false;
            if (kw != (UXWindow*)0)
                {
                took = kw.inputFiltered(ev);
                }
            if (took)
                {
                }
            else if (menuBar != (UXMenuBar*)0 && menuBar.performShortcut(ev))
                {
                }
            else if (kw != (UXWindow*)0)
                {
                kw.routeKey(ev);
                }
            }
        else if (k == (u8)UXEventMenuSelect)
            {
            // "title object, item object" -> a bound method call (the backend ran the pull-down).
            if (menuBar != (UXMenuBar*)0)
                {
                menuBar.handleSelection(ev.a, ev.b);
                }
            }
        else if (k == (u8)UXEventClose)
            {
            // Close only the window whose close box was hit; quit only when the LAST window goes.  The
            // window may refuse (onShouldClose) or hide instead (setHidesOnClose); a hidden window stays
            // in the list, so hiding never ends the app.
            UXWindow* w = self.windowWithHandle(ev.handle);
            if (w != (UXWindow*)0 && w.isCoverWindow())
                {
                // a window system's close request (Alt+F4, a desktop gesture) on a cover is input: its
                // filter decides, and the app's close and quit logic stays out of it
                w.inputFiltered(ev);
                }
            else if (w != (UXWindow*)0)
                {
                if (w.userClose())
                    {
                    // the last window, and closing it ends the app: may it?
                    i32 ans = windows.count() == (u16)1 && quitsWithLastWindow ? self.askQuit((i32)UX_QUIT_REASON_LAST_WINDOW)
                                                                               : (i32)UX_QUIT_NOW;
                    if (ans == (i32)UX_QUIT_NOW)
                        {
                        self.closeWindow(w);
                        }
                    else if (ans == (i32)UX_QUIT_LATER && quitPending == (i32)UX_QUIT_REASON_LAST_WINDOW)
                        {
                        quitWindow = w;
                        }
                    }
                else if (!w.isVisible() && keyWindow == w)
                    {
                    keyWindow = self.firstVisibleWindow();
                    }
                }
            // untagged close (no handle) -> treat as app quit
            else
                {
                self.stop();
                }
            }
        else if (k == (u8)UXEventRedraw || k == (u8)UXEventMove)
            {
            // We were not told WHAT changed, so assume all of it.
            UXWindow* w = self.windowWithHandle(ev.handle);
            if (w != (UXWindow*)0)
                {
                w.displayAll();
                }
            }
        else if (k == (u8)UXEventResize)
            {
            // Tell the app FIRST (it may anchor/reflow its own views to the new size), THEN displayAll
            // — which re-lays the tree into the new work area and repositions native controls in one
            // pass, seeing the app's new frames.  realizeTree runs inside displayAll, synchronously.
            UXWindow* w = self.windowWithHandle(ev.handle);
            if (w != (UXWindow*)0)
                {
                i32 nw = (i32)0;
                i32 nh = (i32)0;
                gDriver.windowContentGeometry(w.handle, &nw, &nh);
                // The tree laid out for the new size first, so the observers and the delegate read the
                // views' new frames (a scroll view's width, to fit a document to it) and the native
                // controls go to them in the displayAll below.  Left to the draw, the controls took the
                // old frames in this pass and moved only in the next: a document's text blocks showed
                // out of place at every step of a live resize, then jumped.
                if (nw > (i32)0 && nh > (i32)0)
                    {
                    w.layoutFor((i32)0, (i32)0, nw, nh);
                    }
                w.placeKeyboardBar(); // at the new foot
                // Notify observers, then the delegate, THEN reflow — so any layout either does lands in
                // the one displayAll below (which reflows the tree + repositions native controls).
                Map* size = new Map();
                size.set(String.withCString((u8*)"width"), Number.with(nw));
                size.set(String.withCString((u8*)"height"), Number.with(nh));
                NotificationCenter.shared().post(String.withCString(UXWindowDidResizeNotification), (Object*)w, size);
                if (delegate != (UXApplicationDelegate*)0)
                    {
                    callback f void(UXApplication * app, UXWindow * win, i32 width, i32 height) = &delegate.windowDidResize;
                    if (f)
                        {
                        f(self, w, nw, nh);
                        }
                    }
                w.displayAll();
                }
            }
        }

    UXWindow* windowAt(i32 x, i32 y)
        {
        return self.windowWithHandle(gDriver.windowAtPoint(x, y));
        }

    UXWindow* windowWithHandle(i32 h)
        {
        for (Object* o in windows)
            {
            UXWindow* w = (UXWindow* ?)o;
            if (w != (UXWindow*)0 && w.handle == h)
                {
                return w;
                }
            }
        for (Object* o in coverWindows)
            {
            UXWindow* w = (UXWindow* ?)o;
            if (w != (UXWindow*)0 && w.handle == h)
                {
                return w;
                }
            }
        return (UXWindow*)0;
        }
    // A backend's native control took the platform's keyboard focus (a click or Tab into a native
    // text field): its window's first responder follows (UXWindow.platformFocused).
    void controlTookFocus(UXView* v)
        {
        if (v == (UXView*)0 || v.owner == (UXViewTree*)0)
            {
            return;
            }
        UXWindow* w = self.windowWithHandle(v.owner.winHandle);
        if (w != (UXWindow*)0)
            {
            w.platformFocused(v);
            }
        }
    }

    // The running application, for code that must repaint mid-modal-loop (a table drag-select or a
    // scrollbar thumb drag) where the run loop is blocked and cannot reach displayIfNeeded itself.
    UXApplication* gApp;

// UXView.trackMouse: where the driver tracks a drag modally (the desktops, GEM, the web), follow it to
// the release with trackDragStep, handing the view each move and then the release.  Elsewhere the
// moves and the release reach the view as events, so there is nothing to do.
#define UX_HOLD_SLOP 4 // how far a long press may wander, in pixels
// While trackMouse follows a real press (gUXPressLive was set by the window, then taken), so a view's
// mouseDragged may start a drag of it (UXView.beginDrag); and set when such a drag has followed the
// press to its release, so trackMouse stops there instead of waiting for one more.
bool gUXPressFollowed;
bool gUXPressEnded;

// UXView.beginDrag / dragFromPress: the drag a view starts, followed as a table's row is.  Its text
// (UX_DRAG_TYPE_TEXT, if it offers one) is the key the app's hover and drop handlers are given.
i32 uxBeginDrag(pointer vp, pointer sp, i32 ops, pointer image, i32 x, i32 y, i32 wait)
    {
    UXView* v = (UXView*)(Object*)vp;
    UXDragSource* src = (UXDragSource*)(Object*)sp;
    if (v == (UXView*)0 || src == (UXDragSource*)0 || v.owner == (UXViewTree*)0)
        {
        return (i32)0;
        }
    // only a real press, held now: one the app made up has no release to follow (and on a backend whose
    // step waits for the pointer, following it would wait for ever)
    if (!(gUXPressLive || (wait == (i32)0 && gUXPressFollowed)))
        {
        return (i32)0;
        }
    gUXPressLive = false; // the drag follows this press to its release: trackMouse has nothing left
    u8* item = (u8*)0;
    Array<String>* types = src.dragTypes();
    for (u32 i = (u32)0; types != (Array<String>*)0 && i < types.count(); i = i + (u32)1)
        {
        if (UXPasteboard.streq(types.get(i).cString(), (u8*)UX_DRAG_TYPE_TEXT))
            {
            item = src.dragData((u8*)UX_DRAG_TYPE_TEXT);
            }
        }
    if (item == (u8*)0)
        {
        item = (u8*)"";
        }
    i32 op = (i32)UX_DRAG_NONE;
    bool ran = UXApplication.followItemDrag(src, ops, item, v.owner.winHandle, x, y, wait != (i32)0, false, &op);
    gUXPressEnded = gUXPressFollowed; // the release is taken: a trackMouse round it stops
    if (ran)
        {
        callback f void(i32 op) = &src.dragEnded;
        if (f)
            {
            f(op);
            }
        }
    return ran ? (i32)1 : (i32)0;
    }

void uxTrackMouse(pointer vp, pointer ep)
    {
    UXView* v = (UXView*)(Object*)vp;
    UXEvent* press = (UXEvent*)(Object*)ep;
    if (gDriver == (UXViewDriver*)0 || !gDriver.dragTrackingIsModal() || v == (UXView*)0 || !gUXPressLive)
        {
        return; // events follow (touch), or no real press is held (one the app made up, or already followed)
        }
    gUXPressLive = false;
    i32 x = press != (UXEvent*)0 ? (i32)press.x : (i32)0;
    i32 y = press != (UXEvent*)0 ? (i32)press.y : (i32)0;
    UXEvent* e = new UXEvent();
    e.handle = press != (UXEvent*)0 ? press.handle : (i32)0;
    e.buttons = press != (UXEvent*)0 ? press.buttons : (u16)UX_BUTTON_LEFT; // which button is held
    e.modifiers = press != (UXEvent*)0 ? press.modifiers : (u16)0;
    e.kind = (u8)UXEventMouseDragged;
    i32 nx = x;
    i32 ny = y;
    // A long press: until the view's delay has gone by, each step waits no longer than what is left of
    // it; a press that moves more than UX_HOLD_SLOP from where it went down is no longer held.
    i32 hold = v.holdDelay();
    i32 heldAt = hold > (i32)0 ? gDriver.nowMs() + hold : (i32)0;
    i32 px = x;
    i32 py = y;
    gUXPressFollowed = true;
    gUXPressEnded = false;
    for (;;)
        {
        i32 r = (i32)0;
        if (heldAt != (i32)0)
            {
            i32 left = heldAt - gDriver.nowMs();
            r = left > (i32)0 ? gDriver.trackDragStepWithin(&nx, &ny, left) : (i32)2;
            if (r == (i32)2)
                {
                heldAt = (i32)0; // once a press
                e.kind = (u8)UXEventMouseDragged;
                e.x = (i32)x;
                e.y = (i32)y;
                e.modifiers = gUXModifiers;
                v.mouseHeld(e);
                if (gApp != (UXApplication*)0)
                    {
                    gApp.displayIfNeeded();
                    }
                continue;
                }
            }
        else
            {
            r = gDriver.trackDragStep(&nx, &ny);
            }
        if (r == (i32)0)
            {
            break;
            }
        x = nx;
        y = ny;
        if (heldAt != (i32)0 && (x - px > (i32)UX_HOLD_SLOP || px - x > (i32)UX_HOLD_SLOP ||
                                 y - py > (i32)UX_HOLD_SLOP || py - y > (i32)UX_HOLD_SLOP))
            {
            heldAt = (i32)0; // it moved: not a long press
            }
        e.x = (i32)x;
        e.y = (i32)y;
        e.modifiers = gUXModifiers; // as held now: a drag may start plain and turn into a shift-drag
        v.mouseDragged(e);
        if (gApp != (UXApplication*)0)
            {
            gApp.displayIfNeeded();
            }
        if (gUXPressEnded)
            {
            break; // the view dragged something out (beginDrag): that followed the press to its release
            }
        }
    gUXPressFollowed = false;
    gUXPressEnded = false;
    e.kind = (u8)UXEventMouseUp; // where the pointer last was: not every platform reports the release's point
    e.x = (i32)x;
    e.y = (i32)y;
    e.modifiers = gUXModifiers;
    v.mouseUp(e);
    }

#if UX_HAS_RUNLOOP
// The driver's posted hook (UXViewDriver.setPostedHook): run what other threads posted to
// RunLoop.main(), on the UI thread, and repaint what that changed.
void uxRunPosted(void)
    {
    if (gApp == (UXApplication*)0 || RunLoop.main().runPending() == (u32)0)
        {
        return;
        }
    gApp.displayIfNeeded();
    gApp.drainPendingCloses();
    }
#endif
