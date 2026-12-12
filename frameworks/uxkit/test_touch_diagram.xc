// test_touch_diagram.xc -- UXDiagramView in a real window on iOS (simulator) and Android (emulator): each
// shape's fill where it should be, a line along its route, the words drawn, and a tap on a shape selecting
// it through the delegate.  run_ios_touch_diagram.sh, run_android_touch_diagram.sh (-D TOUCH_ANDROID).
// (GTK has its own leg: run_gtk_diagram.sh.)
#import <Stdio.xc>
#if TOUCH_ANDROID
#import "UXAndroidDriver.xc"
#elif TOUCH_GTK
#import "UXGtkDriver.xc"
#else
#import "UXIosDriver.xc"
#endif
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXDiagramView.xc"

#if TOUCH_ANDROID
extern void ux_and_set_entry(pointer fn);
extern void ux_and_shell_run(void);
extern void ux_and_quit(i32 rc);
extern void ux_and_test_watchdog(i32 ms, i32 rc);
extern void ux_and_test_touch(i32 handle, i32 phase, i32 x, i32 y);
extern void ux_and_test_call_later(pointer fn, i32 ms);
#elif TOUCH_GTK
extern void ux_gtk_pump();
extern void ux_gtk_test_click_at(i32 handle, i32 x, i32 y);
extern void ux_gtk_test_watchdog(i32 ms, i32 rc);
i32 usleep(u32 us);
void exit(i32 rc);
#else
extern void ux_ios_set_entry(pointer fn);
extern void ux_ios_shell_run(void);
extern void ux_ios_quit(i32 rc);
extern void ux_ios_test_watchdog(i32 ms, i32 rc);
extern void ux_ios_test_touch(i32 handle, i32 phase, i32 x, i32 y);
extern void ux_ios_test_call_later(pointer fn, i32 ms);
#endif

void quit(i32 rc)
    {
#if TOUCH_ANDROID
    ux_and_quit(rc);
#elif TOUCH_GTK
    exit(rc);
#else
    ux_ios_quit(rc);
#endif
    }
#if TOUCH_GTK
void settle(i32 ms)
    {
    for (i32 i = (i32)0; i < ms / (i32)20 + (i32)1; i = i + (i32)1)
        {
        ux_gtk_pump();
        usleep((u32)20000);
        }
    }
#endif
// run fn after ms (on GTK: pump the main loop that long, then run it)
void later(pointer fn, i32 ms)
    {
#if TOUCH_ANDROID
    ux_and_test_call_later(fn, ms);
#elif TOUCH_GTK
    settle(ms);
    callback f void(void) = (callback void(void))fn;
    f();
#else
    ux_ios_test_call_later(fn, ms);
#endif
    }
#if !TOUCH_GTK
void touch(i32 h, i32 phase, i32 x, i32 y)
    {
#if TOUCH_ANDROID
    ux_and_test_touch(h, phase, x, y);
#else
    ux_ios_test_touch(h, phase, x, y);
#endif
    }
#endif

i32 gFails;
void ck(u8* what, bool ok)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + (i32)1;
        }
    }
class Hears : Object<UXDiagramViewDelegate>
    {
    i32 selections;
    String* last;
    void diagramSelectionChanged(UXDiagramView* v, String* ident)
        {
        selections = selections + (i32)1;
        last = ident;
        }
    }

#define DV_X 10
#define DV_Y 80
UXWindow* gWin;
UXDiagramView* gView;
Hears* gHears;

// the colour at (x, y) in the view, as 0xRRGGBB
u32 at(UXImage* im, i32 x, i32 y)
    {
    return im.pixelRaw((i32)DV_X + x, (i32)DV_Y + y) & (u32)$FFFFFF;
    }
bool near(u32 got, i32 want, i32 tol)
    {
    i32 dr = (i32)((got >> (u32)16) & (u32)255) - ((want >> 16) & 255);
    i32 dg = (i32)((got >> (u32)8) & (u32)255) - ((want >> 8) & 255);
    i32 db = (i32)(got & (u32)255) - (want & 255);
    return dr <= tol && dr >= -tol && dg <= tol && dg >= -tol && db <= tol && db >= -tol;
    }
i32 darkIn(UXImage* im, i32 x, i32 y, i32 w, i32 h)
    {
    i32 n = (i32)0;
    for (i32 yy = y; yy < y + h; yy = yy + (i32)1)
        {
        for (i32 xx = x; xx < x + w; xx = xx + (i32)1)
            {
            u32 p = at(im, xx, yy);
            i32 lum = (i32)((p >> (u32)16) & (u32)255) + (i32)((p >> (u32)8) & (u32)255) + (i32)(p & (u32)255);
            if (lum < (i32)240)
                {
                n = n + (i32)1;
                }
            }
        }
    return n;
    }

void finish(void)
    {
    Stdio.printf(gFails == (i32)0 ? "PASS: diagram under a finger\n" : "FAIL: %d check(s)\n", gFails);
    quit(gFails == (i32)0 ? (i32)0 : (i32)1);
    }
void afterTap(void)
    {
    ck((u8*)"a tap on a shape selects it, through the delegate with its id",
       gHears.selections >= (i32)1 && gHears.last != (String*)0 && gHears.last.equals(String.withCString((u8*)"silo")));
    finish();
    }
void drawn(void)
    {
    gDriver.windowInvalidate(gWin.handle);
    UXImage* im = gWin.snapshot((UXRect*)0);
    ck((u8*)"the window snapshots", im != (UXImage*)0);
    if (im == (UXImage*)0)
        {
        finish();
        return;
        }
    Stdio.printf("  (rect %06x, ellipse %06x, diamond %06x, line %06x, background %06x)\n", at(im, (i32)30, (i32)30), at(im, (i32)240, (i32)55),
                 at(im, (i32)260, (i32)205), at(im, (i32)100, (i32)250), at(im, (i32)170, (i32)140));
    ck((u8*)"a rectangle's fill, inside its corners", near(at(im, (i32)30, (i32)30), $D03030, (i32)40) && near(at(im, (i32)130, (i32)80), $D03030, (i32)40));
    ck((u8*)"an ellipse's fill inside it, not at its box's corner", near(at(im, (i32)235, (i32)55), $3050D0, (i32)40) && !near(at(im, (i32)203, (i32)23), $3050D0, (i32)40));
    ck((u8*)"a diamond's fill at its middle, not at its box's corner", near(at(im, (i32)260, (i32)205), $30A050, (i32)40) && !near(at(im, (i32)205, (i32)165), $30A050, (i32)40));
    ck((u8*)"a 3 px line drawn along its route", near(at(im, (i32)100, (i32)250), $E08000, (i32)50));
    ck((u8*)"the background where nothing is", near(at(im, (i32)170, (i32)140), $FFFFFF, (i32)10));
    ck((u8*)"the shape's words are drawn in it", darkIn(im, (i32)50, (i32)40, (i32)60, (i32)30) > (i32)15);
    // a tap on the ellipse (the view's 260,55)
    touch(gWin.handle, (i32)0, (i32)DV_X + (i32)260, (i32)DV_Y + (i32)55);
    touch(gWin.handle, (i32)2, (i32)DV_X + (i32)260, (i32)DV_Y + (i32)55);
    later((pointer)&afterTap, (i32)400);
    }

void testBody(void)
    {
    gFails = (i32)0;
#if TOUCH_ANDROID
    ux_and_test_watchdog((i32)20000, (i32)2);
#else
    ux_ios_test_watchdog((i32)20000, (i32)2);
#endif
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    if (!gDriver.boot(&sw, &sh))
        {
        Stdio.printf("FAIL: boot\n");
        quit((i32)1);
        return;
        }
    UXView* content = new UXView();
    UXWindow* win = new UXWindow();
    win.open((u8*)"diagram", UXGeom.make((i16)0, (i16)0, (i16)sw, (i16)sh), content);
    UXApplication* app = new UXApplication();
    app.running = true;
    gApp = app;
    gDriver.setPostedHook(&uxRunPosted);
    RunLoop.main().setWakeHook(block void(void) { gDriver.wakeForPosted(); }, true);
    app.addWindow(win);
    gHears = new Hears();
    gView = new UXDiagramView();
    content.addSubview(gView, UXGeom.make((i16)DV_X, (i16)DV_Y, (i16)340, (i16)300));
    gView.delegate = (UXDiagramViewDelegate*)gHears;
    UXDiagram* d = new UXDiagram();
    UXDiagramShape* kiln = d.addShape((u8*)"kiln", UX_DIAGRAM_RECT, 20, 20, 120, 70, (u8*)"Kiln");
    kiln.fill = $D03030;
    kiln.textColour = $000000;
    UXDiagramShape* silo = d.addShape((u8*)"silo", UX_DIAGRAM_ELLIPSE, 200, 20, 120, 70, (u8*)"Silo");
    silo.fill = $3050D0;
    UXDiagramShape* gate = d.addShape((u8*)"gate", UX_DIAGRAM_DIAMOND, 200, 160, 120, 90, (u8*)"");
    gate.fill = $30A050;
    UXDiagramConnector* c = d.addConnector((u8*)"feed", (u8*)"kiln", (u8*)"silo");
    d.connectStraight(c);
    c.stroke = $202020;
    c.strokeWidth = 3;
    c.headEnd = UX_DIAGRAM_HEAD_FILLED;
    UXDiagramConnector* low = d.addConnector((u8*)"drop", (u8*)"", (u8*)"");
    low.points.add(30); low.points.add(250); low.points.add(180); low.points.add(250);
    low.stroke = $E08000;
    low.strokeWidth = 3;
    low.headEnd = UX_DIAGRAM_HEAD_NONE;
    gView.setDiagram(d);
    win.tree.finalise();
    win.displayAll();
    gWin = win;
    later((pointer)&drawn, (i32)800);
    }
void main(void)
    {
#if TOUCH_ANDROID
    gDriver = new UXAndroidDriver();
    ux_and_set_entry((pointer)&testBody);
    ux_and_shell_run();
#else
    gDriver = new UXIosDriver();
    ux_ios_set_entry((pointer)&testBody);
    ux_ios_shell_run();
#endif
    }
