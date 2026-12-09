// test_appkit_form_fill.xc — a JSON form fills the window it is loaded into, and follows it when the
// window is resized, laid out again by its rules (run_appkit_form_fill.sh).
#import <Stdio.xc>
#import "UXAppKitDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXRsc.xc"
#import "UXRscJson.xc"
#import "UXRscWrite.xc"
void ux_ak_set_capture(i32 on);
i32 ux_ak_test_control_frame(i32 handle, i32 node, i32* x, i32* y, i32* w, i32* h);

i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
class Owner : Object<UXDesignable>
    {
    bool setOutlet(u8* name, Object* value)
        {
        return false;
        }
    bool wireAction(u8* name, UXControl* control)
        {
        return false;
        }
    }
UXView* named(UXRscInstance* ni, u8* id)
    {
    for (u32 i = (u32)0; i < ni.objs.count(); i = i + (u32)1)
        {
        UXRscObject* o = (UXRscObject* ?)ni.objs.get(i);
        if (o.name != (u8*)0 && UXRscDoc.seq(o.name, id))
            {
            return (UXView* ?)ni.views.get(i);
            }
        }
    return (UXView*)0;
    }
UXRscInstance* load(UXView* into)
    {
    UXRscJson* cj = new UXRscJson();
    String* src = String.withCString("{ \"uxrsc\": 1, \"forms\": [ { \"form\": \"Main\", \"owner\": \"Owner\", \"width\": 400, \"height\": 300, ");
    src.append(String.withCString("\"views\": [\n"
        "  { \"id\": \"side\", \"class\": \"UXView\", \"left\": 0, \"top\": 0, \"bottom\": 0, \"width\": 120 },\n"
        "  { \"id\": \"list\", \"class\": \"UXView\", \"rightOf\": \"side\", \"gap\": 0, \"top\": 0, \"right\": 0, \"bottom\": 40 },\n"
        "  { \"id\": \"go\", \"class\": \"UXButton\", \"text\": \"Get Mail\", \"width\": 100, \"centreX\": true, \"bottom\": 8 } ] } ] }"));
    if (!cj.compile(src, String.withCString("main.rsc.json")))
        {
        Stdio.printf("  (the form did not compile)\n");
        return (UXRscInstance*)0;
        }
    Data* b = UXRscWriter.write(cj.doc);
    return UXRsc.loadDocAs(UXRscReader.read(b.bytes(), (i32)b.length()), (i32)0, (i32)UXR_V_DESKTOP, (i32)UXR_V_ORIENT_NONE,
                           (UXDesignable*)new Owner(), into);
    }
void main(void)
    {
    ux_ak_set_capture((i32)1);
    UXAppKitDriver* d = new UXAppKitDriver();
    gDriver = d;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    d.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    app.setDriver((UXViewDriver*)d);
    gApp = app;

    // a JSON form loaded into a window bigger than it was drawn
    UXView* c = new UXView();
    UXWindow* w = new UXWindow();
    w.open((u8*)"Mail", UXGeom.make((i16)40, (i16)40, (i16)500, (i16)320), c);
    app.addWindow(w);
    UXRscInstance* ni = load(c);
    w.displayAll();
    UXRect r = ni.root.frame();
    Stdio.printf("  (root %d x %d)\n", (i32)r.w, (i32)r.h);
    ck(r.w == (i16)500 && r.h == (i16)320, "a JSON form takes its window's size");
    UXView* list = named(ni, (u8*)"list");
    UXView* go = named(ni, (u8*)"go");
    ck(list.frame().w == (i16)380 && go.frame().x == (i16)200, "...and is laid out by its rules for it");
    // the window resized: the springs give the root its size, and the rules lay the form out again
    w.setFrame((i32)40, (i32)40, (i32)700, (i32)400);
    r = ni.root.frame();
    UXRect gf = go.frame();
    Stdio.printf("  (after resizing to 700 x 400: root %d x %d, list %d wide, button at %d,%d)\n", (i32)r.w, (i32)r.h,
                 (i32)list.frame().w, (i32)gf.x, (i32)gf.y);
    ck(r.w == (i16)700 && r.h == (i16)400, "resizing the window resizes the form");
    ck(list.frame().w == (i16)580 && list.frame().h == (i16)360, "...a view pinned to both edges stretches");
    ck(gf.x == (i16)300 && (i32)gf.y + (i32)gf.h == (i32)392, "...and a centred button is centred again (springs alone leave it)");
    i32 nx = (i32)0;
    i32 ny = (i32)0;
    i32 nw = (i32)0;
    i32 nh = (i32)0;
    ck(ux_ak_test_control_frame(w.handle, (i32)go.index, &nx, &ny, &nw, &nh) == (i32)1 && nx == (i32)300, "...where AppKit shows it");
    Stdio.printf("  (native button at %d,%d, %d x %d)\n", nx, ny, nw, nh);

    // a filling form the app resizes itself, with no window resize (a split view's pane, say)
    ni.root.setFrame(UXGeom.make((i16)0, (i16)0, (i16)300, (i16)400));
    ni.relayout();
    ck(go.frame().x == (i16)100, "relayout() after the app sizes the root itself");
    Stdio.printf(gFails == (i32)0 ? "PASS: a form that fills its window follows it (AppKit)\n" : "FAIL: %d check(s)\n", gFails);
    }
