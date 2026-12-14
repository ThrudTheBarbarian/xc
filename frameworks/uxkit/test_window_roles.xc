// test_window_roles.xc -- one main for every desktop backend (run_window_roles.sh): UXWindow's minimize,
// zoom and restore, and the Window and application menu roles ("minimize", "zoom", "front", "hide",
// "showAll", "hideOthers") carried out by UXKit for an item with no action of its own.  An item with an
// action of its own runs that, not the role.  The checks are spread over run-loop turns, so a backend whose
// window manager changes a window's state a moment later has had time to.  On the web (the node rig),
// where a window is the page, the state is only recorded, and the steps run straight through.
#import <Stdio.xc>
#import "UXPlatform.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXView.xc"
#import "UXMenu.xc"
#import "UXShortcuts.xc"
#import "UXGeometry.xc"
#import "UXGraphics.xc"
u8* getenv(u8* name);
#if !ARCH_wasm32
// The compiler declares memcpy itself once its #1526 fix is in; until then a unit with no liftable loop
// needs it (UXControl uses it).  Not on wasm32, which has no C library.
pointer memcpy(pointer dst, pointer src, u64 n);
#endif

class Pane : UXView
    {
    void drawRect(UXGraphics* g, UXRect dirty)
        {
        g.fillRectRGB(self.bounds(), (i32)200, (i32)200, (i32)210);
        }
    }

UXApplication* gApp;
UXWindow* gW1;
UXWindow* gW2;
UXMenuItem* gMin;
UXMenuItem* gZoom;
UXMenuItem* gFront;
UXMenuItem* gHide;
UXMenuItem* gShowAll;
UXMenuItem* gHideOthers;
UXMenuItem* gOwnZoom;
i32 gOwnRan;
i32 gFails;
i32 gTurn;
i32 gStep;

void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? "ok  " : "FAIL", what);
    if (!ok)
        {
        gFails = gFails + (i32)1;
        }
    }
void ownZoom(UXMenuItem* it)
    {
    gOwnRan = gOwnRan + (i32)1;
    }
// Each step acts, and the next one (a few turns on) checks what it did.
void turn(void)
    {
    gTurn = gTurn + (i32)1;
    if (gTurn % (i32)8 != (i32)0) // about 0.8 s a step: a minimise or zoom animates
        {
        return;
        }
    gStep = gStep + (i32)1;
    if (gStep == (i32)1)
        {
        Stdio.printf("-- UXWindow: minimize, zoom, restore\n");
        ck(!gW1.isMinimized() && !gW1.isZoomed(), "a new window is neither minimised nor zoomed");
        gW1.minimize();
        }
    else if (gStep == (i32)2)
        {
        ck(gW1.isMinimized(), "minimize(): isMinimized");
        gW1.restore();
        }
    else if (gStep == (i32)3)
        {
        ck(!gW1.isMinimized(), "restore(): no longer minimised");
        gW1.zoom();
        }
    else if (gStep == (i32)4)
        {
        ck(gW1.isZoomed(), "zoom(): isZoomed");
        gW1.zoom();
        }
    else if (gStep == (i32)5)
        {
        ck(!gW1.isZoomed(), "zoom() again: back to its size");
        Stdio.printf("-- the Window menu's roles, with no action of their own\n");
        gW1.orderFront();
        gApp.setKeyWindow(gW1);
        gMin.fire();
        }
    else if (gStep == (i32)6)
        {
        ck(gW1.isMinimized() && !gW2.isMinimized(), "\"minimize\" minimises the key window, only");
        gShowAll.fire();
        }
    else if (gStep == (i32)7)
        {
        ck(!gW1.isMinimized() && !gW2.isMinimized(), "\"showAll\" brings it back");
        gApp.setKeyWindow(gW1);
        gZoom.fire();
        }
    else if (gStep == (i32)8)
        {
        ck(gW1.isZoomed() && !gW2.isZoomed(), "\"zoom\" zooms the key window, only");
        gZoom.fire();
        }
    else if (gStep == (i32)9)
        {
        ck(!gW1.isZoomed(), "\"zoom\" again puts it back");
        gHide.fire();
        }
    else if (gStep == (i32)10)
        {
        ck(gW1.isMinimized() && gW2.isMinimized(), "\"hide\" minimises every window");
        gFront.fire();
        }
    else if (gStep == (i32)11)
        {
        ck(!gW1.isMinimized() && !gW2.isMinimized(), "\"front\" brings every window back and forward");
        Stdio.printf("-- an item with an action of its own\n");
        gApp.setKeyWindow(gW1);
        gOwnZoom.fire();
        }
    else if (gStep == (i32)12)
        {
        ck(gOwnRan == (i32)1 && !gW1.isZoomed(), "a \"zoom\" item with its own action runs the action, not the role");
        bool apple = UXStr.same(UXShortcuts.family(), (u8*)"apple");
        ck(apple ? gHideOthers.enabled : !gHideOthers.enabled,
           apple ? "\"hideOthers\" is the system's item here" : "\"hideOthers\" is dimmed (only macOS can hide the other apps)");
        Stdio.printf(gFails == (i32)0 ? "PASS: window roles and states on %s\n" : "FAIL: %d window-role check(s) on %s\n", UXPlatform.name(), gFails);
        gApp.stop();
        }
    }

class Delegate : Object<UXApplicationDelegate>
    {
    i32 applicationDidStart(UXApplication* app)
        {
        gW1 = new UXWindow();
        gW1.open((u8*)"roles one", UXGeom.make((i16)80, (i16)80, (i16)260, (i16)160), new Pane());
        app.addWindow(gW1);
        gW2 = new UXWindow();
        gW2.open((u8*)"roles two", UXGeom.make((i16)380, (i16)80, (i16)260, (i16)160), new Pane());
        app.addWindow(gW2);
        gW1.displayAll();
        gW2.displayAll();
        UXMenuBar* bar = new UXMenuBar();
        UXMenu* appm = bar.addMenu((u8*)"Roles");
        gHide = appm.addItem((u8*)"Hide Roles", (callback void(UXMenuItem * sender))0).setRole((u8*)"hide");
        gHideOthers = appm.addItem((u8*)"Hide Others", (callback void(UXMenuItem * sender))0).setRole((u8*)"hideOthers");
        gShowAll = appm.addItem((u8*)"Show All", (callback void(UXMenuItem * sender))0).setRole((u8*)"showAll");
        UXMenu* win = bar.addMenu((u8*)"Window");
        win.setRole((u8*)"windows");
        gMin = win.addItem((u8*)"Minimize", (callback void(UXMenuItem * sender))0).setRole((u8*)"minimize");
        gZoom = win.addItem((u8*)"Zoom", (callback void(UXMenuItem * sender))0).setRole((u8*)"zoom");
        gFront = win.addItem((u8*)"Bring All to Front", (callback void(UXMenuItem * sender))0).setRole((u8*)"front");
        gOwnZoom = win.addItem((u8*)"Zoom (own)", &ownZoom).setRole((u8*)"zoom");
        app.setMenuBar(bar);
        app.everyTurn(&turn, (i32)100);
        return (i32)0;
        }
    }
void main(void)
    {
    UXApplication* app = new UXApplication();
    gApp = app;
#if ARCH_wasm32
    // The node rig plays the page but not its run loop: the web's windows change no state on the
    // screen (a window is the page), so the steps are taken one after another, with no turns between.
    Delegate* d = new Delegate();
    d.applicationDidStart(app);
    while (gStep < (i32)12)
        {
        turn();
        }
#else
    app.setDelegate(new Delegate());
    app.run();
#endif
    }
