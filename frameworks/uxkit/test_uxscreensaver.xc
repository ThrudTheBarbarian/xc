// test_uxscreensaver.xc — the built-in screensaver cover (UXScreenSaver), one main() for every desktop
// backend: UXApplication.displays() lists the displays; the idle clock (a fake source here) opens one
// cover per display when it reaches idleSeconds; the content view draws; a small pointer move is
// swallowed without closing, a move past the threshold, a key, a mouse press, the wheel or the secondary
// button closes every cover, consumes the event (the cover view sees nothing), restores the key window
// and calls onDismiss once; the idle clock must fall below the threshold before reopening; show() and
// hide() work without onDismiss; and the timer started by start() opens the cover by itself.
//   sh run_screensaver.sh [appkit|gtk|win32|all]
#import <Stdio.xc>
#import "UXPlatform.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXView.xc"
#import "UXGeometry.xc"
#import "UXGraphics.xc"
#import "UXEvent.xc"
#import "UXScreenSaver.xc"
u8* getenv(u8* name);

i32 gDraws[8];
i32 gMade;
i32 gDismissed;
i32 gViewKeys;
i32 gViewClicks;
i32 gFails;
i32 gChecks;
i64 gIdle;
UXApplication* gApp;
UXScreenSaver* gSaver;
Delegate* gDel;
UXWindow* gMain;
i32 gCoverHandle;
i32 gPhase;
i32 gTurnMs;
i32 gWaitStart;

class CoverView : UXView
    {
    i32 display;
    void drawRect(UXGraphics* g, UXRect dirty)
        {
        g.fillRectRGB(self.bounds(), (i32)30, (i32)60, (i32)90);
        if (display >= (i32)0 && display < (i32)8)
            {
            gDraws[display] = gDraws[display] + (i32)1;
            }
        }
    void keyDown(UXEvent* e)
        {
        gViewKeys = gViewKeys + (i32)1;
        }
    void mouseDown(UXEvent* e)
        {
        gViewClicks = gViewClicks + (i32)1;
        }
    }

class Board : UXView
    {
    void drawRect(UXGraphics* g, UXRect dirty)
        {
        g.fillRectRGB(self.bounds(), (i32)40, (i32)40, (i32)40);
        }
    }

void ck(bool ok, u8* what)
    {
    gChecks = gChecks + (i32)1;
    if (!ok)
        {
        gFails = gFails + (i32)1;
        Stdio.printf("FAIL: %s\n", what);
        }
    }

void sendKind(u8 kind, i32 handle, i32 x, i32 y)
    {
    UXEvent* e = new UXEvent();
    e.kind = kind;
    e.handle = handle;
    e.x = x;
    e.y = y;
    gApp.dispatchEvent(e);
    }

// Make the idle clock read `v` and poll: open when it has reached the threshold (if armed).
void setIdleShow(i64 v)
    {
    gIdle = v;
    gSaver.poll();
    }

// Close by the pointer move, then check the cover is gone and the main window has the keyboard again.
bool visible(i32 i)
    {
    return gDraws[i] > (i32)0;
    }

bool allDrew(i32 n)
    {
    for (i32 i = (i32)0; i < n; i = i + (i32)1)
        {
        if (gDraws[i] == (i32)0)
            {
            return false;
            }
        }
    return true;
    }

class Delegate : Object<UXApplicationDelegate>
    {
    i32 applicationDidStart(UXApplication* app)
        {
        Array* ds = app.displays();
        i32 n = (i32)ds.count();
        Stdio.printf("  (%s: %d display(s))\n", UXPlatform.name(), n);
        for (u32 i = (u32)0; i < ds.count(); i = i + (u32)1)
            {
            UXDisplay* d = (UXDisplay* ?)ds.get(i);
            Stdio.printf("  (display %u: %d,%d %dx%d primary=%d)\n", i, (i32)d.x, (i32)d.y, (i32)d.w, (i32)d.h, d.primary ? (i32)1 : (i32)0);
            }
        ck(n >= (i32)1, "displays() lists at least one display");
        for (u32 i = (u32)0; i < ds.count(); i = i + (u32)1)
            {
            UXDisplay* d = (UXDisplay* ?)ds.get(i);
            ck(d.w > (i32)0 && d.h > (i32)0, "a display has a size");
            }
        gMain = new UXWindow();
        gMain.open((u8*)"main", UXGeom.make((i32)60, (i32)60, (i32)320, (i32)200), new Board());
        app.addWindow(gMain);
        gSaver = UXScreenSaver.make();
        gSaver.setIdleSeconds((i32)1);
        gSaver.setIdleSource(block src i64(void) { return gIdle; });
        gSaver.setContentView(block make UXView* (i32 display) {
            CoverView* v = new CoverView();
            v.display = display;
            gMade = gMade + (i32)1;
            return (UXView*)v;
        });
        gSaver.onDismiss(block cb void(void) { gDismissed = gDismissed + (i32)1; });
        ck(gSaver.idleSeconds() == (i32)1, "idleSeconds() reads back what was set");
        ck(!gSaver.isShowing(), "not showing before it opens");
        gIdle = (i64)0;
        gSaver.start();
        ck(gSaver.isStarted(), "start() marks it started");
        gSaver.poll();
        ck(!gSaver.isShowing(), "idle 0 does not open the cover");
        gIdle = (i64)1;
        gSaver.poll();
        ck(gSaver.isShowing(), "idle at the threshold opens the cover");
        ck(gMade == n, "the content block made one view per display");
        ck(app.keyWindow != gMain, "the cover took the keyboard from the main window");
        gCoverHandle = app.keyWindow.handle;
        ck(app.keyWindow.isCoverWindow(), "the key window is a cover window");
        ck(app.windows.count() == (u32)1, "cover windows are not added to the app's own windows");
        gDel = self;
        app.everyTurn(&turnTick, (i32)20);
        return (i32)0;
        }

    void turn(void)
        {
        gTurnMs = gTurnMs + (i32)20;
        if (gPhase == (i32)0)
            {
            i32 n = (i32)gApp.displays().count();
            if (!allDrew(n) && gTurnMs - gWaitStart < (i32)3000)
                {
                return;
                }
            ck(allDrew(n), "the content view drew on every display");
            gPhase = (i32)1;
            return;
            }
        if (gPhase == (i32)1)
            {
            // small moves: swallowed, not dismissed
            sendKind((u8)UXEventMouseMoved, gCoverHandle, (i32)100, (i32)100);
            sendKind((u8)UXEventMouseMoved, gCoverHandle, (i32)105, (i32)102);
            ck(gSaver.isShowing(), "a pointer move within 8 px does not dismiss the cover");
            ck(gDismissed == (i32)0, "onDismiss not called yet");
            // a move past the threshold closes it
            sendKind((u8)UXEventMouseMoved, gCoverHandle, (i32)130, (i32)100);
            ck(!gSaver.isShowing(), "a pointer move past the threshold dismisses the cover");
            ck(gDismissed == (i32)1, "onDismiss called once by the move");
            ck(gApp.keyWindow == gMain, "the main window has the keyboard again");
            gApp.drainPendingCloses();
            ck(gApp.windowWithHandle(gCoverHandle) == (UXWindow*)0, "every cover window was closed");
            // the idle clock must fall below the threshold before it opens again
            gIdle = (i64)5;
            gSaver.poll();
            ck(!gSaver.isShowing(), "does not reopen while the idle clock stays past the threshold");
            gIdle = (i64)0;
            gSaver.poll();
            gIdle = (i64)5;
            gSaver.poll();
            ck(gSaver.isShowing(), "reopens after the idle clock dropped below the threshold and rose again");
            gCoverHandle = gApp.keyWindow.handle;
            gPhase = (i32)2;
            return;
            }
        if (gPhase == (i32)2)
            {
            // a key closes it and is consumed (the cover view's keyDown does not run)
            sendKind((u8)UXEventKeyDown, (i32)0, (i32)0, (i32)0);
            ck(!gSaver.isShowing(), "a key down dismisses the cover");
            ck(gDismissed == (i32)2, "onDismiss called by the key");
            ck(gViewKeys == (i32)0, "the key did not reach the cover view");
            ck(gApp.keyWindow == gMain, "the main window has the keyboard after the key");
            gApp.drainPendingCloses();
            gIdle = (i64)0;
            gSaver.poll();
            gIdle = (i64)5;
            gSaver.poll();
            ck(gSaver.isShowing(), "reopened for the mouse press");
            gCoverHandle = gApp.keyWindow.handle;
            sendKind((u8)UXEventMouseDown, gCoverHandle, (i32)50, (i32)50);
            ck(!gSaver.isShowing(), "a mouse press dismisses the cover");
            ck(gDismissed == (i32)3, "onDismiss called by the mouse press");
            ck(gViewClicks == (i32)0, "the press did not reach the cover view");
            gApp.drainPendingCloses();
            gIdle = (i64)0;
            gSaver.poll();
            gIdle = (i64)5;
            gSaver.poll();
            gCoverHandle = gApp.keyWindow.handle;
            sendKind((u8)UXEventWheel, gCoverHandle, (i32)50, (i32)50);
            ck(!gSaver.isShowing() && gDismissed == (i32)4, "the wheel dismisses the cover");
            gApp.drainPendingCloses();
            gIdle = (i64)0;
            gSaver.poll();
            gIdle = (i64)5;
            gSaver.poll();
            gCoverHandle = gApp.keyWindow.handle;
            sendKind((u8)UXEventRightMouseDown, gCoverHandle, (i32)50, (i32)50);
            ck(!gSaver.isShowing() && gDismissed == (i32)5, "the secondary button dismisses the cover");
            gApp.drainPendingCloses();
            gIdle = (i64)0;
            gSaver.poll();
            gIdle = (i64)5;
            gSaver.poll();
            gCoverHandle = gApp.keyWindow.handle;
            sendKind((u8)UXEventKeyUp, (i32)0, (i32)0, (i32)0);
            ck(gSaver.isShowing() && gDismissed == (i32)5, "a key up is swallowed without dismissing");
            gSaver.hide();
            ck(!gSaver.isShowing(), "hide() closes the cover");
            ck(gDismissed == (i32)5, "hide() does not call onDismiss");
            ck(gApp.keyWindow == gMain, "hide() restores the main window");
            gApp.drainPendingCloses();
            gSaver.setIdleSeconds((i32)0);
            gSaver.poll();
            ck(!gSaver.isShowing(), "idleSeconds 0 never opens by itself");
            ck(gSaver.show(), "show() opens the cover");
            ck(gSaver.isShowing() && gDismissed == (i32)5, "show() shows without onDismiss");
            gSaver.stop();
            ck(!gSaver.isShowing() && !gSaver.isStarted(), "stop() closes the cover and stops watching");
            gApp.drainPendingCloses();
            ck(!gSaver.isShowing(), "still closed after the loop closes the windows");
            // the timer start() armed opens the cover by itself
            gSaver.setIdleSeconds((i32)1);
            gIdle = (i64)0;
            gSaver.start();
            gWaitStart = gTurnMs;
            gPhase = (i32)3;
            return;
            }
        if (gPhase == (i32)3)
            {
            gIdle = (i64)1;
            if (!gSaver.isShowing() && gTurnMs - gWaitStart < (i32)3000)
                {
                return;
                }
            ck(gSaver.isShowing(), "the timer started by start() opens the cover when the idle clock reaches the threshold");
            gSaver.stop();
            gApp.drainPendingCloses();
            Stdio.printf("%s: %d checks, %d failed on %s\n", gFails == (i32)0 ? "PASS" : "FAIL", gChecks, gFails, UXPlatform.name());
            gApp.stop();
            }
        }
    }

void turnTick(void)
    {
    gDel.turn();
    }

void main(void)
    {
    UXApplication* app = new UXApplication();
    gApp = app;
    if (getenv((u8*)"UX_HEADLESS") != (u8*)0)
        {
        app.setHeadless(true);
        }
    app.setDelegate(new Delegate());
    i32 rc = app.run();
    if (rc != (i32)0)
        {
        Stdio.printf("FAIL: run returned %d on %s\n", rc, UXPlatform.name());
        }
    }
