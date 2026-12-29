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
