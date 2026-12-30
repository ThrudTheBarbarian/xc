// UXScreenSaver.xc — a built-in screensaver cover: the app's own view, full screen on every display
// after a period with no input, closed by any input.
//
//     UXScreenSaver* s = UXScreenSaver.make();
//     s.setIdleSeconds(300);                 // 0 (the default): never opens by itself
//     s.setContentView(block UXView* (i32 display) { return new ForestView(display); });
//     s.onDismiss(block void (void) { ... }); // optional: the cover was closed by input
//     s.start();                              // while the app runs
//
// After idleSeconds with no user input the cover opens: one window per display (UXApplication.displays),
// borderless, covering the whole display above the menu bar, Dock or taskbar, taking the keyboard and
// the pointer and hiding the pointer while it is up.  Any input — a key, a mouse button, the wheel, a
// pinch, or the pointer moving more than a few pixels — closes every cover window, restores the key
// window, calls onDismiss and consumes the event; the idle clock then has to fall below the threshold
// before it can open again.  show() opens the cover at once and hide() closes it (without onDismiss).
//
// The idle time is the system's (the driver's idleSeconds: no input on the session, whether or not the
// app has focus), so the cover opens while the user works in another app.  Where the platform cannot
// say (-1), the cover opens only on show().  The content view is an ordinary UXView: it paints through
// the usual damage path and animates with UXTimer or RunLoop, and the cover holds nothing else.
//
// A screen lock or sleep is not detected here: the lock screen simply sits above the cover.  Displays
// are listed when the cover opens.  The web, iOS, Android and GEM backends cannot cover the screen and
// show() answers false there.
#import "UXWindow.xc"
#import "UXApplication.xc"
#import "UXView.xc"
#import "UXGraphics.xc"
#import "UXEvent.xc"
#if !(ARCH_6502 || ARCH_m68k || ARCH_wasm32 || ARCH_armv7)
#import "RunLoop.xc"      // the idle clock's timer, on the main run loop
#define UX_SCREENSAVER_TIMER 1
#endif
#if OS_linux && !OS_android
u8* getenv(u8* name);     // XSCREENSAVER_WINDOW: the xscreensaver hack's window
#endif
#if OS_macos
// The macOS .saver bridge (libUXAppKit.m): a loopback socket serving the content to the .saver
// bundle's view (UXSaverView, built by tools/build_saver.sh) while the app runs.
i32 ux_ak_bridge_open(u8* ident);
void ux_ak_bridge_close(void);
i32 ux_ak_bridge_poll(i32* w, i32* h);
i32 ux_ak_bridge_frame(u32* px, i32 w, i32 h);
u8* ux_ak_bridge_path(void);
#endif

// How far the pointer may move after the cover opens before that counts as input: 8 px.
#define UX_SAVER_MOVE_SLOP 8

// The view shown while no content has been given: plain black.
class SaverBlankView : UXView
    {
    void drawRect(UXGraphics* g, UXRect dirty)
        {
        g.fillRectRGB(self.bounds(), (i32)0, (i32)0, (i32)0);
        }
    }

class UXScreenSaver : Object
    {
    i32 idleSecs;                       // seconds with no input before the cover opens by itself; 0: never
    block makeContent UXView*(i32 display);
    block dismissHook void(void);
    block idleClock i64(void);          // setIdleSource: the idle time in seconds, -1 unknown
    Array* covers;                      // UXWindow* for each display, while showing
    weak : UXWindow* prevKey;           // the key window before the cover opened
    UXWindow* keyCover;                 // the cover window given the keyboard
    bool showing;                       // the cover is up (isShowing)
    bool closing;                       // hide() ran; the cover windows wait for the loop to close them
    bool started;                       // start() ran and stop() has not
    bool armed;                         // the idle time has been below idleSecs since the cover last closed
    bool sawMove;                       // a pointer move has been seen since the cover opened
    i32 moveX;
    i32 moveY;
#ifdef UX_SCREENSAVER_TIMER
    Timer* timer;                       // the half-second poll while started
#endif

    void init(void)
        {
        idleSecs = (i32)0;
        makeContent = (block UXView*(i32 display))0;
        dismissHook = (block void(void))0;
        idleClock = (block i64(void))0;
        covers = new Array();
        prevKey = (UXWindow*)0;
        keyCover = (UXWindow*)0;
        showing = false;
        closing = false;
        started = false;
        armed = false;
        sawMove = false;
        moveX = (i32)0;
        moveY = (i32)0;
#ifdef UX_SCREENSAVER_TIMER
        timer = (Timer*)0;
#endif
        }

    static UXScreenSaver* make(void)
        {
        UXScreenSaver* s = new UXScreenSaver();
        return s;
        }

    // ---- settings ------------------------------------------------------------
    // Seconds with no input before the cover opens by itself.  0 (the default) means never: the cover
    // opens only on show().  Takes effect at the next poll; can be changed while started.
    void setIdleSeconds(i32 seconds)
        {
        idleSecs = seconds > (i32)0 ? seconds : (i32)0;
        }
    i32 idleSeconds(void)
        {
        return idleSecs;
        }
    // The view for display `display` (its index in UXApplication.displays()), made when the cover opens.
    // Called once per display each time the cover opens; the view fills the cover window.  Without it
    // the cover is plain black.
    void setContentView(block make UXView* (i32 display))
        {
        makeContent = make;
        }
    // Called after the cover is closed by input (not by hide() or stop()), once, with the key window
    // already restored and isShowing() false.
    void onDismiss(block cb void(void))
        {
        dismissHook = cb;
        }
    // Where the idle time comes from: seconds since the last user input, -1 unknown.  The default is the
    // system's idle time (the driver's idleSeconds); a test or an app with a clock of its own gives its
    // own here.
    void setIdleSource(block src i64(void))
        {
        idleClock = src;
        }

    // ---- starting and stopping -----------------------------------------------
    // Start watching the idle clock: a timer checks it every half second (on the main run loop, so the
    // app must be in run()) and opens the cover when the idle time reaches idleSeconds.
    void start(void)
        {
        if (started)
            {
            return;
            }
        started = true;
        armed = true;
#ifdef UX_SCREENSAVER_TIMER
        UXScreenSaver* me = self;
        timer = RunLoop.main().every((u32)500, block void(void) { me.poll(); });
#endif
        self.poll();
        }
    // Stop watching and close the cover if it is up (onDismiss is not called).
    void stop(void)
        {
        started = false;
#ifdef UX_SCREENSAVER_TIMER
        if (timer != (Timer*)0)
            {
            timer.cancel();
            timer = (Timer*)0;
            }
#endif
        self.hide();
        }
    bool isStarted(void)
        {
        return started;
        }

    // The idle time now, in seconds, or -1 where it is not known.
    i64 idleNow(void)
        {
        block src i64(void) = idleClock;
        if (src)
            {
            return src();
            }
        callback f i64(void) = &gDriver.idleSeconds;
        if (f)
            {
            return f();
            }
        return (i64)-1;
        }
    // Check the idle clock now (the timer calls this every half second while started): the cover opens
    // if the idle time has reached idleSeconds and the clock has been below it since the cover last
    // closed, so the input that dismissed it resets the wait.
    void poll(void)
        {
        self.reap();
        if (!started || showing || closing || idleSecs <= (i32)0)
            {
            return;
            }
        i64 idle = self.idleNow();
        if (idle < (i64)0)
            {
            return;
            }
        if (idle < (i64)idleSecs)
            {
            armed = true;
            return;
            }
        if (armed)
            {
            armed = false;
            self.show();
            }
        }

    // ---- showing and hiding --------------------------------------------------
    bool isShowing(void)
        {
        self.reap();
        return showing;
        }
    // Open the cover now: one borderless window per display (UXApplication.displays) with the content
    // view from setContentView, above the menu bar, Dock or taskbar, holding the keyboard and pointer.
    // false — nothing opened — where the backend cannot make cover windows.  The app must be running.
    bool show(void)
        {
        self.reap();
        if (showing)
            {
            return true;
            }
        if (closing)
            {
            return false;
            }
        UXApplication* app = UXApplication.shared();
        if (app == (UXApplication*)0)
            {
            return false;
            }
        Array* ds = app.displays();
        u16 n = ds.count();
        if (n == (u16)0)
            {
            return false;
            }
        Array* opened = new Array();
        block mk UXView*(i32 display) = makeContent;
        for (u16 i = (u16)0; i < n; i = i + (u16)1)
            {
            UXDisplay* d = (UXDisplay* ?)ds.get((u32)i);
            if (d == (UXDisplay*)0)
                {
                continue;
                }
            UXView* content = (UXView*)0;
            if (mk)
                {
                content = mk((i32)i);
                }
            if (content == (UXView*)0)
                {
                content = new SaverBlankView();
                }
            UXWindow* w = new UXWindow();
            if (!w.openCover((i32)d.x, (i32)d.y, (i32)d.w, (i32)d.h, (i32)i, content))
                {
                for (Object* o in opened)
                    {
                    UXWindow* ow = (UXWindow* ?)o;
                    if (ow != (UXWindow*)0)
                        {
                        app.closeWindow(ow);
                        }
                    }
                return false;
                }
            w.setInputFilter(&self.filterInput);
            app.addCoverWindow(w);
            opened.add(w);
            }
        if (opened.count() == (u16)0)
            {
            return false;
            }
        covers = opened;
        showing = true;
        sawMove = false;
        prevKey = app.keyWindow;
        keyCover = (UXWindow* ?)covers.get((u32)0);
        if (keyCover != (UXWindow*)0)
            {
            app.setKeyWindow(keyCover);
            }
        return true;
        }
    // Close the cover now, without calling onDismiss (the app does this itself: a quit, a lock of its
    // own).  The cover windows are closed on the next turn of the run loop, outside the native event
    // that may be on the stack — a key or click that lands before then is still consumed.
    void hide(void)
        {
        if (!showing)
            {
            return;
            }
        showing = false;
        closing = true;
        UXApplication* app = UXApplication.shared();
        if (app != (UXApplication*)0)
            {
            for (Object* o in covers)
                {
                UXWindow* w = (UXWindow* ?)o;
                if (w != (UXWindow*)0)
                    {
                    app.closeWindowLater(w);
                    }
                }
            UXWindow* pk = prevKey;
            if (pk != (UXWindow*)0 && pk.isOpen() && pk.isVisible())
                {
                app.setKeyWindow(pk);
                }
            else
                {
                app.setKeyWindow(app.firstVisibleWindow());
                }
            }
        prevKey = (UXWindow*)0;
        keyCover = (UXWindow*)0;
        armed = false; // wait for the idle clock to fall below the threshold before opening again
        }
    // Once the cover windows the loop was asked to close are gone, done: the next show() makes new ones.
    void reap(void)
        {
        if (!closing)
            {
            return;
            }
        for (Object* o in covers)
            {
            UXWindow* w = (UXWindow* ?)o;
            if (w != (UXWindow*)0 && w.isOpen())
                {
                return;
                }
            }
        covers = new Array();
        closing = false;
        }
    // Close the cover because of input, and tell the app.
    void dismiss(void)
        {
        if (!showing)
            {
            return;
            }
        self.hide();
        block cb void(void) = dismissHook;
        if (cb)
            {
            cb();
            }
        }

    // The input filter on every cover window (UXWindow.setInputFilter): true consumes the event.  Any
    // input closes the cover; a pointer move closes it only once it has gone more than 8 px from where
    // the first one since opening was seen (the jitter of a pad or a mouse settling does not).
    bool filterInput(UXEvent* e)
        {
        if (closing)
            {
            self.reap();
            return true; // a closing cover still swallows what arrives before its windows go
            }
        if (!showing)
            {
            return false;
            }
        u8 k = e.kind;
        if (k == (u8)UXEventMouseMoved)
            {
            if (!sawMove)
                {
                sawMove = true;
                moveX = (i32)e.x;
                moveY = (i32)e.y;
                return true;
                }
            i32 dx = (i32)e.x - moveX;
            i32 dy = (i32)e.y - moveY;
            if (dx > (i32)UX_SAVER_MOVE_SLOP || -dx > (i32)UX_SAVER_MOVE_SLOP || dy > (i32)UX_SAVER_MOVE_SLOP || -dy > (i32)UX_SAVER_MOVE_SLOP)
                {
                self.dismiss();
                }
            return true;
            }
        if (k == (u8)UXEventKeyDown || k == (u8)UXEventMouseDown || k == (u8)UXEventRightMouseDown ||
            k == (u8)UXEventOtherMouseDown || k == (u8)UXEventWheel || k == (u8)UXEventMagnify || k == (u8)UXEventClose)
            {
            self.dismiss();
            }
        return true; // every other event (a release, a drag) is swallowed as well, without closing
        }

    void dealloc(void)
        {
        if (started)
            {
            started = false;
#ifdef UX_SCREENSAVER_TIMER
            if (timer != (Timer*)0)
                {
                timer.cancel();
                timer = (Timer*)0;
                }
#endif
            }
        if (showing)
            {
            self.hide();
            }
        }
    }

// ---- native screensaver hosts: Windows .scr (/s, /c, /p) and the X11 xscreensaver hack ------------
//
// A program that can also be run by the desktop's screensaver host hands its arguments here:
//
//     i32 main(i32 argc, u8** argv)
//         {
//         UXApplication* app = new UXApplication();
//         UXScreenSaverHost* host = UXScreenSaverHost.parse(argc, argv);
//         if (host != (UXScreenSaverHost*)0)
//             {
//             host.setContentView(block make UXView* (i32 display) { return new ForestView(display); });
//             return host.run(app);
//             }
//         ... the ordinary app ...
//         }
//
// On Windows the host runs the program with /s (show, full screen), /c or /c:<hwnd> (configure, owned
// by that window) and /p <hwnd> (preview, an embedded child of that window).  On Linux X11 xscreensaver
// runs it with XSCREENSAVER_WINDOW set to the window it owns (or -window-id <id>): the host draws the
// content into that window through the GTK driver's X11 hooks (libUXX11.c) and ends when the window is
// destroyed or unmapped.  parse answers 0 unless the invocation is one of those; elsewhere the program
// runs normally.
//
// On macOS the system's screen saver (legacyScreenSaver, sandboxed) loads a .saver bundle instead:
// build one with tools/build_saver.sh <out.saver> <ident> [name] and keep the app running — it calls
// UXScreenSaverHost.bridge(ident).start() (macOS only; 0 elsewhere) and serves its content view to
// the bundle's view (UXSaverView.m) over a loopback socket advertised in
// ~/Library/Application Support/UXKit/ScreenSaver/<ident>.bridge.  The view asks for a frame at its
// own pixel size each time the system animates it and draws what the app sends (black while the app
// is not running or after stop()).  The bridge host is not run through run(); stop() ends it.
#define UX_HOST_NONE 0
#define UX_HOST_SHOW 1
#define UX_HOST_CONFIG 2
#define UX_HOST_PREVIEW 3
#define UX_HOST_BRIDGE 4

// A window handle written on a command line: "0x1a2b" or hex digits ("1A2B"), else decimal.  0 when
// there is no number.
pointer _uxHostParseHandle(u8* s)
    {
    if (s == (u8*)0)
        {
        return (pointer)0;
        }
    u8* p = s;
    while (p[0] == (u8)' ' || p[0] == (u8)'\t')
        {
        p = p + 1;
        }
    bool hex = p[0] == (u8)'0' && (p[1] == (u8)'x' || p[1] == (u8)'X');
    if (!hex)
        {
        for (u8* q = p; q[0] != (u8)0; q = q + 1)
            {
            u8 c = q[0];
            if ((c >= (u8)'a' && c <= (u8)'f') || (c >= (u8)'A' && c <= (u8)'F'))
                {
                hex = true;
                break;
                }
            if (c < (u8)'0' || c > (u8)'9')
                {
                break;
                }
            }
        }
    if (hex && p[0] == (u8)'0' && (p[1] == (u8)'x' || p[1] == (u8)'X'))
        {
        p = p + 2;
        }
    u64 v = (u64)0;
    bool any = false;
    for (u8* q = p; q[0] != (u8)0; q = q + 1)
        {
        u8 c = q[0];
        i32 d = (i32)-1;
        if (c >= (u8)'0' && c <= (u8)'9')
            {
            d = (i32)(c - (u8)'0');
            }
        else if (hex && c >= (u8)'a' && c <= (u8)'f')
            {
            d = (i32)(c - (u8)'a') + (i32)10;
            }
        else if (hex && c >= (u8)'A' && c <= (u8)'F')
            {
            d = (i32)(c - (u8)'A') + (i32)10;
            }
        if (d < (i32)0)
            {
            break;
            }
        v = v * (u64)(hex ? (i32)16 : (i32)10) + (u64)d;
        any = true;
        }
    if (!any)
        {
        return (pointer)0;
        }
    return (pointer)v;
    }

class UXScreenSaverHostDelegate : Object<UXApplicationDelegate>
    {
    UXScreenSaverHost* host;
    UXApplicationDelegate* client;

    i32 applicationDidStart(UXApplication* app)
        {
        if (host == (UXScreenSaverHost*)0)
            {
            return (i32)2;
            }
        return host.hostStarted(app);
        }
    }

class UXScreenSaverHost : Object
    {
    i32 hostMode;                       // UX_HOST_*
    pointer hostParent;                 // the foreign window: /p's parent, /c's owner
    block makeContent UXView*(i32 display);
    block makeConfig UXView*(void);
    UXApplicationDelegate* clientDelegate;
    weak : UXApplication* hostApp;
    UXScreenSaver* hostSaver;
    UXWindow* hostWin;
    bool hostReady;                     // hostStarted ran
#if OS_macos
    u8* bridgeIdent;                    // bridge(): the .saver's UXSaverBridge key
    UXView* bridgeView;                 // the content view rendered for the .saver's requests
    Timer* bridgeTimer;                 // polls the socket on the main run loop
    bool bridgeServing;                 // bridge start() ran and stop() has not
#endif

    void init(void)
        {
        hostMode = (i32)UX_HOST_NONE;
        hostParent = (pointer)0;
        makeContent = (block UXView*(i32 display))0;
        makeConfig = (block UXView*(void))0;
        clientDelegate = (UXApplicationDelegate*)0;
        hostApp = (UXApplication*)0;
        hostSaver = (UXScreenSaver*)0;
        hostWin = (UXWindow*)0;
        hostReady = false;
#if OS_macos
        bridgeIdent = (u8*)0;
        bridgeView = (UXView*)0;
        bridgeTimer = (Timer*)0;
        bridgeServing = false;
#endif
        }

    void dealloc(void)
        {
#if OS_macos
        self.stop();
        if (bridgeIdent != (u8*)0)
            {
            UXStr.drop(bridgeIdent);
            bridgeIdent = (u8*)0;
            }
#endif
        }

    // The host's invocation in the program's arguments, or 0 for a normal run: /s (show), /c or
    // /c:<hwnd> (configure), /p <hwnd> (preview), in either case (with / or -) on Windows, and on
    // Linux X11 the xscreensaver hack: XSCREENSAVER_WINDOW names the window to draw in, or
    // -window-id <id> (the same window, for a standalone run).  0 elsewhere.
    static UXScreenSaverHost* parse(i32 argc, u8** argv)
        {
#if OS_linux && !OS_android
        u8* xw = getenv((u8*)"XSCREENSAVER_WINDOW");
        if (xw != (u8*)0 && xw[0] != (u8)0)
            {
            pointer xwin = _uxHostParseHandle(xw);
            if (xwin != (pointer)0)
                {
                UXScreenSaverHost* h = new UXScreenSaverHost();
                h.hostMode = (i32)UX_HOST_SHOW;
                h.hostParent = xwin;
                return h;
                }
            }
        if (argc >= (i32)3 && argv[1] != (u8*)0
            && (UXStr.same(argv[1], (u8*)"-window-id") || UXStr.same(argv[1], (u8*)"--window-id")))
            {
            pointer xwin = _uxHostParseHandle(argv[2]);
            if (xwin != (pointer)0)
                {
                UXScreenSaverHost* h = new UXScreenSaverHost();
                h.hostMode = (i32)UX_HOST_SHOW;
                h.hostParent = xwin;
                return h;
                }
            }
        return (UXScreenSaverHost*)0;
#elif !OS_windows
        return (UXScreenSaverHost*)0; // the Windows invocation is below; nowhere else
#endif
        if (argc < (i32)2)
            {
            return (UXScreenSaverHost*)0;
            }
        u8* a = argv[1];
        if (a == (u8*)0 || (a[0] != (u8)'/' && a[0] != (u8)'-'))
            {
            return (UXScreenSaverHost*)0;
            }
        u8 c = a[1];
        if (c >= (u8)'A' && c <= (u8)'Z')
            {
            c = (u8)(c + (u8)32);
            }
        if (c != (u8)'s' && c != (u8)'c' && c != (u8)'p')
            {
            return (UXScreenSaverHost*)0;
            }
        UXScreenSaverHost* h = new UXScreenSaverHost();
        if (c == (u8)'s')
            {
            h.hostMode = (i32)UX_HOST_SHOW;
            return h;
            }
        u8* rest = a + 2;
        if (rest[0] == (u8)':')
            {
            rest = rest + 1;
            }
        u8* arg = rest;
        if (arg[0] == (u8)0 && argc >= (i32)3)
            {
            arg = argv[2];
            }
        pointer hwnd = _uxHostParseHandle(arg);
        if (hwnd == (pointer)0)
            {
            if (c == (u8)'c')
                {
                h.hostMode = (i32)UX_HOST_CONFIG; // /c with no handle: the plain settings window
                return h;
                }
            return (UXScreenSaverHost*)0;
            }
        h.hostParent = hwnd;
        h.hostMode = c == (u8)'p' ? (i32)UX_HOST_PREVIEW : (i32)UX_HOST_CONFIG;
        return h;
        }

    // UX_HOST_SHOW, UX_HOST_CONFIG, UX_HOST_PREVIEW or UX_HOST_NONE.
    i32 mode(void)
        {
        return hostMode;
        }
    // The foreign window the host was given: /p's parent, /c's owner; 0 without one.
    pointer parentWindow(void)
        {
        return hostParent;
        }
    // What the host draws: the same content block as UXScreenSaver (FOREST(display) for each display
    // on /s, display 0 in the /p preview).
    void setContentView(block make UXView* (i32 display))
        {
        makeContent = make;
        }
    // The settings view a /c run opens in a window owned by the handle given on the command line; without
    // it, and with a delegate passed to run(), the delegate's applicationDidStart shows whatever it likes.
    void setConfigView(block make UXView* (void))
        {
        makeConfig = make;
        }
    void setClientDelegate(UXApplicationDelegate* client)
        {
        clientDelegate = client;
        }

    // Run the host: app.run() with the host's own delegate, which starts the cover (/s), the settings
    // window (/c) or the embedded preview window (/p).
    i32 run(UXApplication* app)
        {
        if (app == (UXApplication*)0)
            {
            return (i32)2;
            }
        UXScreenSaverHostDelegate* d = new UXScreenSaverHostDelegate();
        d.host = self;
        d.client = clientDelegate;
        app.setDelegate(d);
        hostApp = app;
        return app.run();
        }

    // The delegate's start: open what the mode asks for.  0 ok, nonzero an exit code.
    i32 hostStarted(UXApplication* app)
        {
        hostApp = app;
        hostReady = true;
        if (hostMode == (i32)UX_HOST_SHOW)
            {
#if OS_linux && !OS_android
            if (hostParent != (pointer)0)
                {
                i32 hr = self.hostX11();
                if (hr != (i32)-1)
                    {
                    return hr; // the xscreensaver hack: 0 when the window went, 1 on a failure
                    }
                // -1: no X11 host on this backend; the ordinary full-screen cover below
                }
#endif
            UXScreenSaver* s = UXScreenSaver.make();
            s.setContentView(makeContent);
            UXScreenSaverHost* me = self;
            s.onDismiss(block cb void(void) { me.hostFinished(); });
            if (!s.show())
                {
                return (i32)1;
                }
            hostSaver = s;
            return (i32)0;
            }
        if (hostMode == (i32)UX_HOST_PREVIEW)
            {
            UXView* cv = (UXView*)0;
            block mk UXView*(i32 display) = makeContent;
            if (mk)
                {
                cv = mk((i32)0);
                }
            if (cv == (UXView*)0)
                {
                cv = new SaverBlankView();
                }
            UXWindow* w = new UXWindow();
            if (!w.openEmbedded(hostParent, cv))
                {
                return (i32)1;
                }
            hostWin = w;
            app.addWindow(w); // resize events reach it like any window
#ifdef UX_SCREENSAVER_TIMER
            UXScreenSaverHost* me = self;
            RunLoop.main().every((u32)150, block void(void) { me.hostSync(); });
#endif
            return (i32)0;
            }
        if (hostMode == (i32)UX_HOST_CONFIG)
            {
            UXView* cv = (UXView*)0;
            block mk UXView*(void) = makeConfig;
            if (mk)
                {
                cv = mk();
                }
            if (cv != (UXView*)0)
                {
                UXWindow* w = new UXWindow();
                bool owned = false;
                if (hostParent != (pointer)0)
                    {
                    owned = w.openOwned((u8*)"Settings", UXGeom.make((i32)80, (i32)80, (i32)420, (i32)300), cv, hostParent);
                    }
                if (!owned)
                    {
                    w.open((u8*)"Settings", UXGeom.make((i32)80, (i32)80, (i32)420, (i32)300), cv);
                    }
                hostWin = w;
                app.addWindow(w);
                return (i32)0;
                }
            if (clientDelegate != (UXApplicationDelegate*)0)
                {
                return clientDelegate.applicationDidStart(app);
                }
            return (i32)2;
            }
        return (i32)2;
        }

    // The cover was dismissed by input: the host's job is done, end the run.
    void hostFinished(void)
        {
        UXApplication* app = hostApp;
        if (app != (UXApplication*)0)
            {
            app.stop();
            }
        }

    // ---- macOS .saver bridge ----------------------------------------------------------------
    // A host that serves the content view to a .saver bundle's view (UXSaverView.m, built by
    // tools/build_saver.sh <out.saver> <ident> [name]) while the app runs: the view asks for a frame
    // at its pixel size over a loopback socket and the app answers with the content rendered at
    // that size (renderAt), so any ordinary UXView works as the saver's picture.  The bridge file
    // ~/Library/Application Support/UXKit/ScreenSaver/<ident>.bridge names the port; the .saver's
    // Info.plist must carry the same ident as its UXSaverBridge key.  0 on other platforms.
    static UXScreenSaverHost* bridge(u8* ident)
        {
#if OS_macos
        if (ident == (u8*)0 || ident[0] == (u8)0)
            {
            return (UXScreenSaverHost*)0;
            }
        UXScreenSaverHost* h = new UXScreenSaverHost();
        h.hostMode = (i32)UX_HOST_BRIDGE;
        h.bridgeIdent = UXStr.keep(ident);
        return h;
#else
        (void)ident;
        return (UXScreenSaverHost*)0;
#endif
        }
    // Start serving (mode UX_HOST_BRIDGE): open the loopback socket and write the bridge file, then
    // answer the view's frame requests from the main run loop until stop().  False when the socket
    // or bridge file could not be made, or the host is not a bridge or is already serving.
    bool start(void)
        {
#if OS_macos
        if (hostMode != (i32)UX_HOST_BRIDGE || bridgeServing)
            {
            return false;
            }
        if (ux_ak_bridge_open(bridgeIdent) == (i32)0)
            {
            return false;
            }
        bridgeServing = true;
        UXScreenSaverHost* me = self;
        bridgeTimer = RunLoop.main().every((u32)16, block void(void) { me.bridgeTick(); });
        return true;
#else
        return false;
#endif
        }
    // Stop serving: cancel the tick, close the socket and remove the bridge file (the .saver's view
    // goes black).
    void stop(void)
        {
#if OS_macos
        if (!bridgeServing)
            {
            return;
            }
        bridgeServing = false;
        if (bridgeTimer != (Timer*)0)
            {
            bridgeTimer.cancel();
            bridgeTimer = (Timer*)0;
            }
        ux_ak_bridge_close();
        bridgeView = (UXView*)0;
#endif
        }
    bool isServing(void)
        {
#if OS_macos
        return bridgeServing;
#else
        return false;
#endif
        }
    // The bridge file's path while serving ("~/Library/Application Support/UXKit/ScreenSaver/
    // <ident>.bridge"), else "".  For diagnostics and tests.
    u8* bridgePath(void)
        {
#if OS_macos
        if (!bridgeServing)
            {
            return (u8*)"";
            }
        return ux_ak_bridge_path();
#else
        return (u8*)"";
#endif
        }
#if OS_macos
    // The tick: accept the view and, when it asks for a frame, render the content at that size and
    // send it (black when there is no image).  The content view is made on the first request
    // (makeContent(0), or SaverBlankView without one) and kept until stop().
    void bridgeTick(void)
        {
        i32 w = (i32)0;
        i32 h = (i32)0;
        if (ux_ak_bridge_poll(&w, &h) <= (i32)0)
            {
            return;
            }
        if (w < (i32)1 || h < (i32)1 || w > (i32)8192 || h > (i32)8192)
            {
            ux_ak_bridge_frame((u32*)0, (i32)0, (i32)0);
            return;
            }
        UXView* v = bridgeView;
        if (v == (UXView*)0)
            {
            block mk UXView*(i32 display) = makeContent;
            if (mk)
                {
                v = mk((i32)0);
                }
            if (v == (UXView*)0)
                {
                v = new SaverBlankView();
                }
            bridgeView = v;
            }
        UXImage* im = v.renderAt(w, h);
        if (im == (UXImage*)0 || im.px == (u32*)0)
            {
            ux_ak_bridge_frame((u32*)0, (i32)0, (i32)0);
            return;
            }
        ux_ak_bridge_frame(im.px, im.w, im.h);
        }
#endif

#if OS_linux && !OS_android
    // The X11 screensaver hack: draw the content in the X11 window the host was given
    // ($XSCREENSAVER_WINDOW, or -window-id) until it is destroyed or unmapped (or, in a standalone
    // run, a key or button is pressed), running RunLoop timers for animation.  -1 when the backend
    // has no X11 host or the window cannot be opened; 1 when drawing failed; 0 when it ended as it
    // should (the app is stopped).
    i32 hostX11(void)
        {
        callback op pointer(pointer win, i32* w, i32* h) = &gDriver.x11Open;
        callback sz void(pointer hd, i32* w, i32* h) = &gDriver.x11Size;
        callback put i32(pointer hd, u32* px, i32 w, i32 h) = &gDriver.x11Put;
        callback nx i32(pointer hd, i32 ms) = &gDriver.x11Next;
        callback cl void(pointer hd) = &gDriver.x11Close;
        if (!op || !sz || !put || !nx || !cl)
            {
            return (i32)-1;
            }
        UXView* cv = (UXView*)0;
        block mk UXView*(i32 display) = makeContent;
        if (mk)
            {
            cv = mk((i32)0);
            }
        if (cv == (UXView*)0)
            {
            cv = new SaverBlankView();
            }
        i32 w = 0;
        i32 h = 0;
        pointer hd = op(hostParent, &w, &h);
        if (hd == (pointer)0)
            {
            return (i32)-1;
            }
        if (w <= 0 || h <= 0)
            {
            if (cl)
                {
                cl(hd);
                }
            return (i32)-1;
            }
        i32 rc = 0;
        bool redraw = true;
        bool done = false;
        while (!done)
            {
            if (redraw)
                {
                UXImage* im = cv.renderAt(w, h);
                if (im == (UXImage*)0)
                    {
                    rc = 1;
                    break;
                    }
                if (!put)
                    {
                    rc = 1;
                    break;
                    }
                bool shown = put(hd, im.px, w, h);
                if (!shown)
                    {
                    break; // the window has gone
                    }
                redraw = false;
                }
            i32 ev = 0;
            if (nx)
                {
                ev = nx(hd, (i32)25);
                }
            if (ev == 3 || ev == 4)
                {
                done = true; // destroyed or unmapped (a key or button: a standalone run dismissed)
                }
            else if (ev == 1)
                {
                redraw = true;
                }
            else if (ev == 2)
                {
                i32 nw = w;
                i32 nh = h;
                if (sz)
                    {
                    sz(hd, &nw, &nh);
                    }
                if (nw > 0 && nh > 0 && (nw != w || nh != h))
                    {
                    w = nw;
                    h = nh;
                    redraw = true;
                    }
                }
#ifdef UX_SCREENSAVER_TIMER
            if (RunLoop.main().runPending() > (u32)0)
                {
                redraw = true;
                }
#endif
            }
        if (cl)
            {
            cl(hd);
            }
        hostFinished(); // app.stop(): the run loop ends now, not after this returns
        return rc;
        }
#endif

    // The preview's timer: follow the parent's size; when the parent is gone, close the window and end.
    void hostSync(void)
        {
        UXWindow* w = hostWin;
        if (w == (UXWindow*)0 || !w.isEmbeddedWindow())
            {
            return;
            }
        if (w.syncEmbedded())
            {
            return;
            }
        hostWin = (UXWindow*)0;
        UXApplication* app = hostApp;
        if (app != (UXApplication*)0)
            {
            app.closeWindow(w);
            }
        else
            {
            w.close();
            }
        }
    }
