// test_touch_model.xc -- UXModelView in a real window on iOS (simulator), Android (emulator) and GTK: the
// mesh drawn (through GL where the platform has it, else the software renderer) over its background,
// and a finger's drag orbiting it (the wheel zooming it on GTK); then a plot: a surface coloured by
// height (GL's frame matching the software picture in colour) and an axes box whose labels the window
// shows as text.  run_ios_touch_model.sh,
// run_android_touch_model.sh (-D TOUCH_ANDROID), run_gtk_linux.sh test_touch_model (-D TOUCH_GTK).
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
#import "UXModelView.xc"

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
bool differs(u32 a, u32 b)
    {
    for (u32 s = (u32)0; s < (u32)24; s = s + (u32)8)
        {
        i32 ca = (i32)((a >> s) & (u32)255);
        i32 cb = (i32)((b >> s) & (u32)255);
        if (ca - cb > (i32)24 || cb - ca > (i32)24)
            {
            return true;
            }
        }
    return false;
    }

#define MD_X 20
#define MD_Y 100
#define MD_W 240
#define MD_H 200
UXWindow* gWin;
UXModelView* gMv;
double gYaw;
double gZoom;

void finish(void)
    {
    Stdio.printf(gFails == (i32)0 ? "PASS: model under a finger\n" : "FAIL: %d check(s)\n", gFails);
    quit(gFails == (i32)0 ? (i32)0 : (i32)1);
    }
// A sheet z = f(x, y) on [0, 1] x [0, 1], two triangles a cell.
UXMesh* sheet(i32 n)
    {
    UXMesh* m = UXMesh.withCapacity(n * n * (i32)2, (u8*)"surface");
    double d = 1.0 / (double)n;
    for (i32 j = (i32)0; j < n; j = j + (i32)1)
        {
        for (i32 i = (i32)0; i < n; i = i + (i32)1)
            {
            double x0 = (double)i * d;
            double y0 = (double)j * d;
            double x1 = x0 + d;
            double y1 = y0 + d;
            m.addTriangle(x0, y0, 0.25 * (x0 * x0 - y0 * y0), x1, y0, 0.25 * (x1 * x1 - y0 * y0), x1, y1, 0.25 * (x1 * x1 - y1 * y1));
            m.addTriangle(x0, y0, 0.25 * (x0 * x0 - y0 * y0), x1, y1, 0.25 * (x1 * x1 - y1 * y1), x0, y1, 0.25 * (x0 * x0 - y1 * y1));
            }
        }
    return m;
    }
// Pixels of `g` more than `tol` from `r` in a channel, over the pixels `r` has the model in.
i32 offBy(UXImage* g, UXImage* r, u32 bg, i32 tol, i32* model)
    {
    i32 off = (i32)0;
    model[0] = (i32)0;
    for (i32 i = (i32)0; i < g.w * g.h; i = i + (i32)1)
        {
        if (r.px[i] != bg)
            {
            model[0] = model[0] + (i32)1;
            }
        for (i32 k = (i32)0; k < (i32)3; k = k + (i32)1)
            {
            i32 ca = (i32)((g.px[i] >> (u32)(k * (i32)8)) & (u32)255);
            i32 cb = (i32)((r.px[i] >> (u32)(k * (i32)8)) & (u32)255);
            if (ca - cb > tol || cb - ca > tol)
                {
                off = off + (i32)1;
                break;
                }
            }
        }
    return off;
    }
// Dark pixels (text) inside a box of `im`.
i32 darkIn(UXImage* im, UXRect r)
    {
    i32 n = (i32)0;
    for (i32 y = (i32)r.y; y < (i32)r.y + (i32)r.h; y = y + (i32)1)
        {
        for (i32 x = (i32)r.x; x < (i32)r.x + (i32)r.w; x = x + (i32)1)
            {
            if (x >= (i32)0 && y >= (i32)0 && x < im.w && y < im.h)
                {
                u32 p = im.px[y * im.w + x];
                if (((p >> (u32)16) & (u32)255) < (u32)110 && ((p >> (u32)8) & (u32)255) < (u32)110 && (p & (u32)255) < (u32)110)
                    {
                    n = n + (i32)1;
                    }
                }
            }
        }
    return n;
    }

void finishPlot(void)
    {
    // the labels the view drew over the picture, in the window
    UXImage* pic = gWin.snapshot((UXRect*)0);
    Array<UXAxisLabel>* ls = gMv.axisLabels();
    i32 seen = (i32)0;
    for (u32 i = (u32)0; i < ls.count(); i = i + (u32)1)
        {
        UXRect r = gMv.labelRect(ls.get(i));
        r.x = (i16)((i32)r.x + (i32)MD_X);
        r.y = (i16)((i32)r.y + (i32)MD_Y);
        seen = pic != (UXImage*)0 && darkIn(pic, r) > (i32)0 ? seen + (i32)1 : seen;
        }
    Stdio.printf("  (axes: %d labels placed, %d seen drawn in the window)\n", (i32)ls.count(), seen);
    ck((u8*)"with axes the software renderer draws the view", !gMv.drawsWithGL());
    ck((u8*)"the window shows the axis labels as text", ls.count() == (u32)7 && seen * (i32)10 >= (i32)ls.count() * (i32)8);
    finish();
    }
void plotDrawn(void)
    {
    if (gMv.drawsWithGL())
        {
        UXImage* g = gMv.glFrame();
        i32 model[1];
        i32 off = g != (UXImage*)0 ? offBy(g, gMv.snapshotAt(g.w, g.h), gMv.currentStyle().background, (i32)40, &model[0]) : (i32)-1;
        Stdio.printf("  (GL surface %d x %d: %d pixels off of the model's %d)\n", g != (UXImage*)0 ? g.w : (i32)0, g != (UXImage*)0 ? g.h : (i32)0,
                     off, g != (UXImage*)0 ? model[0] : (i32)0);
        ck((u8*)"GL draws the surface's corner colours as the software renderer does",
           g != (UXImage*)0 && model[0] > (i32)500 && off >= (i32)0 && off * (i32)100 < model[0] * (i32)8);
        }
    else
        {
        Stdio.printf("  (no GL: the software renderer draws the surface)\n");
        }
    UXAxes3D* ax = new UXAxes3D();
    ax.setBounds(0.0, 1.0, 0.0, 1.0, -0.25, 0.25);
    ax.setLabel((i32)0, (u8*)"x");
    ax.setLabel((i32)2, (u8*)"z");
    ax.addTick((i32)0, 0.0, (u8*)"0");
    ax.addTick((i32)0, 1.0, (u8*)"10");
    ax.addTick((i32)1, 0.0, (u8*)"0");
    ax.addTick((i32)1, 1.0, (u8*)"10");
    ax.addTick((i32)2, 0.25, (u8*)"5");
    ax.setColors((u32)$FF606060, (u32)$FFD0D0D0, (u32)$FF000000);
    ax.setTextSize((i32)12);
    gMv.setAxes(ax);
    gDriver.windowInvalidate(gWin.handle);
    later((pointer)&finishPlot, (i32)800);
    }
void plotStage(void)
    {
    UXMesh* m = sheet((i32)16);
    m.colorByHeight(UXColorMap.viridis(), (i32)2, m.minZ, m.maxZ);
    gMv.setMesh(m);
    gMv.setTwoSided(true);
    gMv.setSmooth(true);
    gMv.setUpAxis((i32)2);
    gMv.setViewAngles(-135.0, 30.0);
    gDriver.windowInvalidate(gWin.handle);
    later((pointer)&plotDrawn, (i32)800);
    }
void afterMove(void)
    {
    UXModelCamera* c = gMv.currentCamera();
    Stdio.printf("  (yaw %d -> %d milliradians, zoom %d -> %d thousandths)\n", (i32)(gYaw * 1000.0), (i32)(c.yaw * 1000.0),
                 (i32)(gZoom * 1000.0), (i32)(c.zoom * 1000.0));
#if TOUCH_GTK
    ck((u8*)"the wheel zooms the model", c.zoom != gZoom);
#else
    ck((u8*)"a finger's drag across the view orbits the model", c.yaw != gYaw);
#endif
    plotStage();
    }
void drawn(void)
    {
    gDriver.windowInvalidate(gWin.handle);
    u32 bg = gMv.currentStyle().background;
    UXImage* pic = (UXImage*)0;
    i32 ox = (i32)0;
    i32 oy = (i32)0;
    if (gMv.drawsWithGL())
        {
        pic = gMv.glFrame();
        }
    else
        {
        pic = gWin.snapshot((UXRect*)0);
        ox = (i32)MD_X;
        oy = (i32)MD_Y;
        }
    // GL's frame may be at the screen's scale: sample by fractions of its size
    i32 pw = gMv.drawsWithGL() && pic != (UXImage*)0 ? pic.w : (i32)MD_W;
    i32 ph = gMv.drawsWithGL() && pic != (UXImage*)0 ? pic.h : (i32)MD_H;
    u32 centre = pic != (UXImage*)0 ? pic.pixelRaw(ox + pw / (i32)2, oy + ph / (i32)2) : (u32)0;
    u32 corner = pic != (UXImage*)0 ? pic.pixelRaw(ox + (i32)3, oy + (i32)3) : (u32)0;
    Stdio.printf("  (%s; picture %d x %d; centre %08x, corner %08x, background %08x)\n", gMv.drawsWithGL() ? (u8*)"GL" : (u8*)"software",
                 pic != (UXImage*)0 ? pic.w : (i32)0, pic != (UXImage*)0 ? pic.h : (i32)0, centre, corner, bg);
    ck((u8*)"the window shows the model over its background", pic != (UXImage*)0 && differs(centre, bg) && !differs(corner, bg));
    UXModelCamera* c = gMv.currentCamera();
    gYaw = c.yaw;
    gZoom = c.zoom;
#if TOUCH_GTK
    ux_gtk_test_wheel(gWin.handle, (double)(MD_X + MD_W / 2), (double)(MD_Y + MD_H / 2), (i32)-120, (i32)0);
#else
    touch(gWin.handle, (i32)0, MD_X + 60, MD_Y + 100);
    touch(gWin.handle, (i32)1, MD_X + 100, MD_Y + 100);
    touch(gWin.handle, (i32)1, MD_X + 140, MD_Y + 100);
    touch(gWin.handle, (i32)2, MD_X + 140, MD_Y + 100);
#endif
    later((pointer)&afterMove, (i32)500);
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
    sw = (i32)300;
    sh = (i32)360;
#endif
    UXView* content = new UXView();
    UXWindow* win = new UXWindow();
    win.open((u8*)"model", UXGeom.make((i16)0, (i16)0, (i16)sw, (i16)sh), content);
    UXApplication* app = new UXApplication();
    app.running = true;
    gApp = app;
    gDriver.setPostedHook(&uxRunPosted);
    RunLoop.main().setWakeHook(block void(void) { gDriver.wakeForPosted(); }, true);
    app.addWindow(win);
    UXModelView* mv = new UXModelView();
    content.addSubview(mv, UXGeom.make((i16)MD_X, (i16)MD_Y, (i16)MD_W, (i16)MD_H));
    mv.setMesh(UXMesh.box(0.0, 0.0, 0.0, 40.0, 12.5, 8.0, (u8*)"bracket.stl"));
    win.tree.finalise();
    win.displayAll();
    gWin = win;
    gMv = mv;
    later((pointer)&drawn, (i32)1000);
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
