// test_touch_map.xc -- UXMapView in a real window on iOS (simulator), Android (emulator) and GTK:
// the tiles and the pin drawn in their places, a tap on the pin reaching the delegate, and a pan
// (a finger's drag on iOS and Android, the wheel on GTK) moving the map.  run_ios_touch_map.sh,
// run_android_touch_map.sh (-D TOUCH_ANDROID), run_gtk_linux.sh test_touch_map (-D TOUCH_GTK).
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
#import "UXMapView.xc"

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
extern void ux_gtk_test_wheel(i32 handle, double x, double y, i32 px, i32 dxpx);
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
bool near(double a, double b, double tol)
    {
    double d = a - b;
    return d <= tol && d >= -tol;
    }
u32 colourOf(i32 z, i32 x, i32 y)
    {
    i32 r = ((x * (i32)97 + z * (i32)31) % (i32)200) + (i32)40;
    i32 g = ((y * (i32)61 + z * (i32)17) % (i32)200) + (i32)40;
    i32 b = (((x + y) * (i32)43 + z * (i32)7) % (i32)200) + (i32)40;
    return (u32)$FF000000 | ((u32)r << (u32)16) | ((u32)g << (u32)8) | (u32)b;
    }
class Solid : Object<UXMapTileSource>
    {
    UXImage* mapTileImage(UXMap* m, i32 z, i32 x, i32 y)
        {
        UXImage* im = UXImage.make((i32)256, (i32)256);
        u32 c = colourOf(z, x, y);
        for (i32 i = (i32)0; i < (i32)256 * (i32)256; i = i + (i32)1)
            {
            im.px[i] = c;
            }
        return im;
        }
    }
class Hears : Object<UXMapViewDelegate>
    {
    i32 taps;
    i32 moves;
    u8* lastId;
    void mapTapped(UXMapView* v, u8* ident, double lat, double lon)
        {
        taps = taps + (i32)1;
        lastId = ident;
        }
    void mapMoved(UXMapView* v)
        {
        moves = moves + (i32)1;
        }
    }
// a channel within 8 of what it should be (a window's colour handling may round)
bool like(u32 p, u32 want)
    {
    for (u32 s = (u32)0; s < (u32)24; s = s + (u32)8)
        {
        i32 a = (i32)((p >> s) & (u32)255);
        i32 b = (i32)((want >> s) & (u32)255);
        if (a - b > (i32)8 || b - a > (i32)8)
            {
            return false;
            }
        }
    return true;
    }

// the view at 20,100 (window content), 256 square: zoom 1 about 0,0 shows a corner of four tiles,
// the view's centre on their meeting point, the pin's head 23 above it
#define MV_X 20
#define MV_Y 100
UXWindow* gWin;
UXMapView* gMv;
Hears* gH;
i32 gMoves;

void finish(void)
    {
    Stdio.printf(gFails == (i32)0 ? "PASS: map under a finger\n" : "FAIL: %d check(s)\n", gFails);
    quit(gFails == (i32)0 ? (i32)0 : (i32)1);
    }
void afterPan(void)
    {
    double px = 0.0;
    double py = 0.0;
    gMv.map.pointFor(0.0, 0.0, &px, &py);
    Stdio.printf("  (0,0 now at %d,%d in the view; %d move(s))\n", (i32)px, (i32)py, gH.moves - gMoves);
#if TOUCH_GTK
    // the wheel scrolls the map by the pixels it reports: 40 right, 20 down in the content
    ck((u8*)"the wheel pans the map, and is not a tap", gH.moves > gMoves && !(near(px, 128.0, 0.5) && near(py, 128.0, 0.5)) && gH.taps == (i32)1);
#else
    ck((u8*)"a finger's drag pans the map by its movement, and is not a tap",
       near(px, 168.0, 2.0) && near(py, 148.0, 2.0) && gH.moves > gMoves && gH.taps == (i32)1);
#endif
    finish();
    }
void afterTap(void)
    {
    ck((u8*)"a tap on the pin reaches the delegate with its id", gH.taps == (i32)1 && gH.lastId != (u8*)0 && UXMap.same(gH.lastId, (u8*)"null"));
    gMoves = gH.moves;
#if TOUCH_GTK
    ux_gtk_test_wheel(gWin.handle, (double)(MV_X + 60), (double)(MV_Y + 60), (i32)-20, (i32)-40);
#else
    // 40 right and 20 down, in steps, then lifted
    touch(gWin.handle, (i32)0, MV_X + 60, MV_Y + 60);
    touch(gWin.handle, (i32)1, MV_X + 80, MV_Y + 70);
    touch(gWin.handle, (i32)1, MV_X + 100, MV_Y + 80);
    touch(gWin.handle, (i32)2, MV_X + 100, MV_Y + 80);
#endif
    later((pointer)&afterPan, (i32)500);
    }
void drawn(void)
    {
    gDriver.windowInvalidate(gWin.handle);
    UXImage* img = gWin.snapshot((UXRect*)0);
    u32 a = img != (UXImage*)0 ? img.pixelRaw(MV_X + 64, MV_Y + 64) : (u32)0;
    u32 b = img != (UXImage*)0 ? img.pixelRaw(MV_X + 192, MV_Y + 192) : (u32)0;
    u32 pin = img != (UXImage*)0 ? img.pixelRaw(MV_X + 128, MV_Y + 128 - 23) : (u32)0;
    Stdio.printf("  (pixels: %08x %08x, pin %08x)\n", a, b, pin);
    ck((u8*)"the window draws the tiles, each in its place", img != (UXImage*)0 && like(a, colourOf((i32)1, (i32)0, (i32)0)) && like(b, colourOf((i32)1, (i32)1, (i32)1)));
    ck((u8*)"...and the pin over them", like(pin, (u32)$FFD23228));
#if TOUCH_GTK
    ux_gtk_test_click_at(gWin.handle, MV_X + 128, MV_Y + 128 - 23);
#else
    touch(gWin.handle, (i32)0, MV_X + 128, MV_Y + 128 - 23);
    touch(gWin.handle, (i32)2, MV_X + 128, MV_Y + 128 - 23);
#endif
    later((pointer)&afterTap, (i32)400);
    }

void testBody(void)
    {
    gFails = (i32)0;
#if TOUCH_ANDROID
    ux_and_test_watchdog((i32)20000, (i32)2);
#elif TOUCH_GTK
    ux_gtk_test_watchdog((i32)20000, (i32)2);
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
#if TOUCH_GTK
    sw = (i32)320;
    sh = (i32)400;
#endif
    UXView* content = new UXView();
    UXWindow* win = new UXWindow();
    win.open((u8*)"map", UXGeom.make((i16)0, (i16)0, (i16)sw, (i16)sh), content);
    UXApplication* app = new UXApplication();
    app.running = true;
    gApp = app;
    gDriver.setPostedHook(&uxRunPosted);
    RunLoop.main().setWakeHook(block void(void) { gDriver.wakeForPosted(); }, true);
    app.addWindow(win);
    UXMapView* mv = new UXMapView();
    content.addSubview(mv, UXGeom.make((i16)MV_X, (i16)MV_Y, (i16)256, (i16)256));
    gH = new Hears();
    mv.delegate = (UXMapViewDelegate*)gH;
    mv.map.source = (UXMapTileSource*)new Solid();
    mv.map.setCenter(0.0, 0.0, 1.0);
    mv.map.addMarker((u8*)"null", 0.0, 0.0, (u8*)"Null Island");
    win.tree.finalise();
    win.displayAll();
    gWin = win;
    gMv = mv;
    later((pointer)&drawn, (i32)800);
    }

void main(void)
    {
#if TOUCH_ANDROID
    gDriver = new UXAndroidDriver();
    ux_and_set_entry((pointer)&testBody);
    ux_and_shell_run();
#elif TOUCH_GTK
    gDriver = new UXGtkDriver();
    testBody();
#else
    gDriver = new UXIosDriver();
    ux_ios_set_entry((pointer)&testBody);
    ux_ios_shell_run();
#endif
    }
