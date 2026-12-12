// test_model_view.xc — UXModelView in a window (run_model_view.sh): its accessibility label, the
// keys and the wheel moving the camera, snapshot() being the software picture, and where the
// backend has GL, the view moving to GL and GL's frame matching the software picture within a
// tolerance (the GPU samples edges its own way; everything else is the same numbers).  A backend
// with no usable GL (Wine's GL 2.1) keeps the software renderer and says so.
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
