// test_model_view.xc — UXModelView in a window (run_model_view.sh): its accessibility label, the
// keys and the wheel moving the camera, snapshot() being the software picture, and where the
// backend has GL, the view moving to GL and GL's frame matching the software picture within a
// tolerance (the GPU samples edges its own way; everything else is the same numbers).  A backend
// with no usable GL (Wine's GL 2.1) keeps the software renderer and says so.  Then a plot: a surface
// coloured by height, both sides, z up, a corner view (GL's frame matching the software picture in
// colour too), and an axes box whose labels the view draws as text over the picture.
#import <Stdio.xc>
#import "UXPlatform.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXModelView.xc"

i32 gFails;
void ck(bool ok, u8* what)
    {
    Stdio.printf(ok ? "  ok   %s\n" : "  FAIL %s\n", what);
    if (!ok)
        {
        gFails = gFails + (i32)1;
        }
    }
bool same(u8* a, u8* b)
    {
    i32 i = (i32)0;
    while (a[i] != (u8)0 && a[i] == b[i])
        {
        i = i + (i32)1;
        }
    return a[i] == b[i];
    }
UXEvent* key(u16 k);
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
void testPlot(UXModelView* mv)
    {
    Stdio.printf("-- a plot\n");
    UXMesh* m = sheet((i32)16);
    m.colorByHeight(UXColorMap.viridis(), (i32)2, m.minZ, m.maxZ);
    mv.setWireframe(false);
    mv.setMesh(m);
    mv.setTwoSided(true);
    mv.setSmooth(true);
    mv.setUpAxis((i32)2);
    mv.setViewAngles(-135.0, 30.0);
    UXModelCamera* c = mv.currentCamera();
    ck(c.up == (i32)2 && c.yaw < -2.3 && c.yaw > -2.4 && c.pitch > 0.52 && c.pitch < 0.53, "setViewAngles(-135, 30) and z up");
    mv.keyDown(key((u16)UX_KEY_RIGHT));
    mv.resetCamera();
    ck(c.yaw < -2.3 && c.yaw > -2.4, "resetCamera returns to the start angles");
    UXImage* s = mv.snapshot();
    // viridis's ends: some dark violet and some yellow-green in the picture
    i32 violet = (i32)0;
    i32 yellow = (i32)0;
    for (i32 i = (i32)0; i < s.w * s.h; i = i + (i32)1)
        {
        u32 p = s.px[i];
        i32 r = (i32)((p >> (u32)16) & (u32)255);
        i32 g = (i32)((p >> (u32)8) & (u32)255);
        i32 b = (i32)(p & (u32)255);
        violet = b > g + (i32)20 && r > g ? violet + (i32)1 : violet;
        yellow = r > b + (i32)60 && g > b + (i32)60 ? yellow + (i32)1 : yellow;
        }
    Stdio.printf("  (surface: %d violet pixels, %d yellow)\n", violet, yellow);
    ck(violet > (i32)20 && yellow > (i32)20, "the surface is coloured by height, viridis end to end");
    if (mv.drawsWithGL())
        {
        UXImage* g = mv.glFrame();
        ck(g != (UXImage*)0, "GL's frame of the coloured surface reads back");
        if (g != (UXImage*)0)
            {
            i32 model[1];
            i32 off = offBy(g, mv.snapshotAt(g.w, g.h), mv.currentStyle().background, (i32)40, &model[0]);
            Stdio.printf("  (GL surface %d x %d: %d pixels off of the model's %d)\n", g.w, g.h, off, model[0]);
            ck(model[0] > (i32)500 && off * (i32)100 < model[0] * (i32)8, "GL draws the corner colours as the software renderer does");
            }
        }
    UXAxes3D* ax = new UXAxes3D();
    ax.setBounds(0.0, 1.0, 0.0, 1.0, -0.25, 0.25);
    ax.setLabel((i32)0, (u8*)"x");
    ax.setLabel((i32)1, (u8*)"y");
    ax.setLabel((i32)2, (u8*)"z");
    ax.addTick((i32)0, 0.0, (u8*)"0");
    ax.addTick((i32)0, 1.0, (u8*)"10");
    ax.addTick((i32)1, 0.0, (u8*)"0");
    ax.addTick((i32)1, 1.0, (u8*)"10");
    ax.addTick((i32)2, -0.25, (u8*)"-5");
    ax.addTick((i32)2, 0.25, (u8*)"5");
    ax.setColors((u32)$FF606060, (u32)$FFD0D0D0, (u32)$FF000000);
    ax.setTextSize((i32)12);
    mv.setAxes(ax);
    ck(!mv.drawsWithGL(), "with axes the software renderer draws the view (the labels lie over it)");
    UXImage* sb = mv.snapshot();
    i32 edge = (i32)0;
    for (i32 i = (i32)0; i < sb.w * sb.h; i = i + (i32)1)
        {
        edge = sb.px[i] == (u32)$FF606060 ? edge + (i32)1 : edge;
        }
    ck(edge > (i32)50, "snapshot() has the box's far edges");
    Array<UXAxisLabel>* ls = mv.axisLabels();
    ck(ls.count() == (u32)9, "six tick labels and three names placed");
    UXImage* full = mv.renderAt((i32)200, (i32)160);
    if (full == (UXImage*)0)
        {
        Stdio.printf("  (renderAt: no picture on this backend; the labels' places are checked headless)\n");
        }
    else
        {
        i32 inFull = (i32)0;
        i32 inSnap = (i32)0;
        i32 seen = (i32)0;
        for (u32 i = (u32)0; i < ls.count(); i = i + (u32)1)
            {
            UXRect r = mv.labelRect(ls.get(i));
            i32 a = darkIn(full, r);
            inFull = inFull + a;
            inSnap = inSnap + darkIn(sb, r);
            seen = a > (i32)0 ? seen + (i32)1 : seen;
            }
        Stdio.printf("  (labels: %d of %d drawn; dark pixels in their boxes %d drawn, %d in the bare picture)\n", seen, (i32)ls.count(), inFull, inSnap);
        ck(seen * (i32)10 >= (i32)ls.count() * (i32)8 && inFull > inSnap + (i32)20, "the view draws the tick labels and axis names as text where they are placed");
        }
    mv.setAxes((UXAxes3D*)0);
    ck(mv.currentAxes() == (UXAxes3D*)0, "setAxes(nil) takes the box away");
    }
UXEvent* key(u16 k)
    {
    UXEvent* e = new UXEvent();
    e.kind = (u8)UXEventKeyDown;
    e.key = k;
    return e;
    }
UXApplication* gApp4;
UXModelView* gView;
i32 gTurn;
void finish(void);
void turn(void)
    {
    if (gTurn >= (i32)100)
        {
        return;
        }
    gTurn = gTurn + (i32)1;
    // GL starts a turn or two after the view is first drawn; give it until turn 8
    if (gTurn == (i32)8 || (gView.drawsWithGL() && gTurn >= (i32)4))
        {
        gTurn = (i32)100;
        finish();
        gApp4.stop();
        }
    }
class Delegate : Object<UXApplicationDelegate>
    {
    i32 applicationDidStart(UXApplication* app)
        {
        UXWindow* win = new UXWindow();
        UXView* canvas = new UXView();
        UXModelView* mv = new UXModelView();
        win.open((u8*)"model", UXGeom.make((i16)60, (i16)60, (i16)200, (i16)160), canvas);
        canvas.addSubview(mv, UXGeom.make((i16)0, (i16)0, (i16)200, (i16)160));
        app.addWindow(win);
        mv.setMesh(UXMesh.box(0.0, 0.0, 0.0, 40.0, 12.5, 8.0, (u8*)"bracket.stl"));
        win.displayAll();
        gView = mv;
        app.everyTurn(&turn, (i32)30);
        return (i32)0;
        }
    }
void finish(void)
    {
    UXModelView* mv = gView;
    Stdio.printf("  (%s: GL kind %d, draws with GL %d; label: %s)\n", UXPlatform.name(), mv.glKind(), mv.drawsWithGL() ? 1 : 0, mv.accessibilityLabel());
    ck(same(mv.accessibilityLabel(), (u8*)"bracket.stl, 12 triangles, 40 × 12.5 × 8"), "the label: its name, triangles and size");
    UXImage* s0 = mv.snapshot();
    ck(s0 != (UXImage*)0 && s0.w == (i32)200 && s0.h == (i32)160, "snapshot(): the software picture at the view's size");
    ck(UXModelRenderer.hash(s0) == UXModelRenderer.hash(UXModelRenderer.render(mv.currentMesh(), mv.currentCamera(), mv.currentStyle(), (i32)200, (i32)160)),
       "...the same as the renderer's");
    if (mv.drawsWithGL())
        {
        UXImage* g = mv.glFrame();
        ck(g != (UXImage*)0, "GL's frame reads back");
        if (g != (UXImage*)0)
            {
            UXImage* r = mv.snapshotAt(g.w, g.h);
            i32 off = (i32)0;
            i32 model = (i32)0;
            for (i32 i = (i32)0; i < g.w * g.h; i = i + (i32)1)
                {
                u32 a = g.px[i];
                u32 b = r.px[i];
                if (b != mv.currentStyle().background)
                    {
                    model = model + (i32)1;
                    }
                for (i32 k = (i32)0; k < (i32)3; k = k + (i32)1)
                    {
                    i32 ca = (i32)((a >> (u32)(k * (i32)8)) & (u32)255);
                    i32 cb = (i32)((b >> (u32)(k * (i32)8)) & (u32)255);
                    if (ca - cb > (i32)40 || cb - ca > (i32)40)
                        {
                        off = off + (i32)1;
                        break;
                        }
                    }
                }
            Stdio.printf("  (GL frame %d x %d: %d of %d pixels differ from the software picture; the model covers %d)\n", g.w, g.h, off, g.w * g.h, model);
            ck(model > (g.w * g.h) / (i32)10 && off * (i32)100 < model * (i32)6,
               "GL draws what the software renderer draws (under 6% of the model's pixels off, at its edges)");
            }
        }
    else
        {
        Stdio.printf("  (no GL here: the software renderer draws the view)\n");
        }
    // the keys and the wheel move the camera; 0 puts it back
    UXModelCamera* c = mv.currentCamera();
    double y0 = c.yaw;
    mv.keyDown(key((u16)UX_KEY_RIGHT));
    ck(c.yaw > y0, "Right turns the model");
    double p0 = c.pitch;
    mv.keyDown(key((u16)UX_KEY_DOWN));
    ck(c.pitch > p0, "Down tips it");
    double z0 = c.zoom;
    mv.keyDown(key((u16)43));
    ck(c.zoom > z0, "+ zooms in");
    UXEvent* w = new UXEvent();
    w.a = (i32)-2;
    double z1 = c.zoom;
    mv.scrollWheel(w);
    ck(c.zoom < z1, "the wheel zooms out");
    ck(UXModelRenderer.hash(mv.snapshot()) != UXModelRenderer.hash(s0), "...and the picture follows");
    mv.keyDown(key((u16)48));
    ck(UXModelRenderer.hash(mv.snapshot()) == UXModelRenderer.hash(s0), "0 puts the camera back");
    mv.setWireframe(true);
    ck(UXModelRenderer.hash(mv.snapshot()) != UXModelRenderer.hash(s0), "the wireframe draws differently");
    testPlot(mv);
    if (gFails == (i32)0)
        {
        Stdio.printf("PASS: the model view on %s\n", UXPlatform.name());
        }
    else
        {
        Stdio.printf("FAIL: %d check(s)\n", gFails);
        }
    }
void main(void)
    {
    gFails = (i32)0;
    UXApplication* app = new UXApplication();
    gApp4 = app;
    app.setHeadless(true);
    app.setDelegate(new Delegate());
    app.run();
    if (gTurn < (i32)100)
        {
        Stdio.printf("FAIL: the frame clock never came round\n");
        }
    }
