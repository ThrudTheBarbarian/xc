// test_appkit_rsc_relayout.xc — a JSON form changed from code and relaid out, on AppKit's native
// views: a self-drawn view hidden in the form and shown shows (the native text view below it moves
// down out of its way), and a button whose title grew is measured again, natively as wide.
#import <Stdio.xc>
#import "UXAppKitDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXRsc.xc"
#import "UXRscJson.xc"
#import "UXRscWrite.xc"
#import "UXTextView.xc"
#import "UXTextLayout.xc"
void ux_ak_set_capture(i32 on);
i32 ux_ak_control_frame(i32 handle, i32 node, i32* x, i32* y, i32* w, i32* h); // y from the bottom-left

i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
// a red strip, drawn by the toolkit (no native view)
class RedStrip : UXView
    {
    void drawRect(UXGraphics* g, UXRect dirty)
        {
        g.fillRectRGB(self.bounds(), (i32)220, (i32)30, (i32)30);
        }
    }
Object* makeStrip(u8* cls)
    {
    return String.withCString(cls).equals(String.withCString("RedStrip")) ? (Object*)new RedStrip() : (Object*)0;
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
UXView* named(UXRscInstance* ni, u8* name)
    {
    for (u32 i = (u32)0; i < ni.objs.count(); i = i + (u32)1)
        {
        UXRscObject* o = (UXRscObject* ?)ni.objs.get(i);
        if (o.name != (u8*)0 && String.withCString(o.name).equals(String.withCString(name)))
            {
            return (UXView* ?)ni.views.get(i);
            }
        }
    return (UXView*)0;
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
    UXRsc.registerViewFactory((pointer)&makeStrip);
    UXRscJson* c = new UXRscJson();
    ck(c.compile(String.withCString("{ \"uxrsc\": 1, \"forms\": [ { \"form\": \"Compose\", \"owner\": \"Owner\", \"width\": 520, \"height\": 360, \"views\": [\n"
                                    "  { \"id\": \"subject\", \"class\": \"UXTextField\", \"top\": 20, \"left\": 16, \"right\": 16 },\n"
                                    "  { \"id\": \"strip\", \"class\": \"RedStrip\", \"hidden\": true, \"height\": 46, \"below\": \"subject\", \"gap\": \"small\", \"left\": 16, \"right\": 16 },\n"
                                    "  { \"id\": \"body\", \"class\": \"UXTextView\", \"below\": \"strip\", \"gap\": \"small\", \"left\": 16, \"right\": 16, \"bottom\": { \"above\": \"send\" } },\n"
                                    "  { \"id\": \"send\", \"class\": \"UXButton\", \"text\": \"Send\", \"bottom\": 14, \"right\": 16 } ] } ] }"),
                 String.withCString("compose.rsc.json")),
       "the form compiles");
    Data* b = UXRscWriter.write(c.doc);
    UXView* content = new UXView();
    UXWindow* win = new UXWindow();
    win.open((u8*)"Compose", UXGeom.make((i16)40, (i16)40, (i16)520, (i16)360), content);
    app.addWindow(win);
    UXRscInstance* ni = UXRsc.loadDocAs(UXRscReader.read(b.bytes(), (i32)b.length()), (i32)0, (i32)UXR_V_DESKTOP, (i32)UXR_V_ORIENT_NONE,
                                        (UXDesignable*)new Owner(), content);
    win.displayAll();
    i32 h = win.handle;
    UXView* strip = named(ni, (u8*)"strip");
    UXView* body = named(ni, (u8*)"body");
    UXButton* send = (UXButton* ?)(Object*)named(ni, (u8*)"send");
    i32 x = (i32)0;
    i32 y0 = (i32)0;
    i32 w = (i32)0;
    i32 hh = (i32)0;
    ux_ak_control_frame(h, (i32)body.index, &x, &y0, &w, &hh);
    y0 = (i32)360 - y0 - hh; // top-down
    i32 bx = (i32)0;
    i32 by = (i32)0;
    i32 bw0 = (i32)0;
    i32 bh = (i32)0;
    ux_ak_control_frame(h, (i32)send.index, &bx, &by, &bw0, &bh);
    Stdio.printf("  (loaded: body top %d, send %d wide)\n", y0, bw0);

    // the warning shows, the button's title grows; the app relays the form out
    strip.setHidden(false);
    send.setTitle((u8*)"Send, dave@example.com unencrypted");
    ni.relayout();
    win.displayAll();
    i32 y1 = (i32)0;
    ux_ak_control_frame(h, (i32)body.index, &x, &y1, &w, &hh);
    y1 = (i32)360 - y1 - hh;
    i32 bw1 = (i32)0;
    ux_ak_control_frame(h, (i32)send.index, &bx, &by, &bw1, &bh);
    UXRect sf = strip.frame();
    Stdio.printf("  (relaid out: strip %d,%d %dx%d; native body top %d; native send %d wide, at x %d)\n", (i32)sf.x, (i32)sf.y, (i32)sf.w, (i32)sf.h, y1, bw1, bx);
    ck((i32)sf.h == (i32)46 && (i32)sf.w == (i32)488, "the shown strip has its size");
    ck(y1 >= y0 + (i32)46, "the native text view below it moved down out of its way");
    i32 want = gDriver.textWidth((u8*)"Send, dave@example.com unencrypted", (i32)13);
    ck(bw1 > want && bw1 > bw0 + (i32)100, "the button's grown title is measured again: the native button is as wide");
    ck(bx + bw1 <= (i32)520 - (i32)16 + (i32)1, "...and stays inside the right margin");
    UXImage* img = win.snapshot((UXRect*)0);
    u32 p = img != (UXImage*)0 ? img.pixelRaw((i32)sf.x + (i32)20, (i32)sf.y + (i32)20) : (u32)0;
    i32 r = (i32)((p >> (u32)16) & (u32)255);
    i32 g = (i32)((p >> (u32)8) & (u32)255);
    Stdio.printf("  (snapshot in the strip: %06x)\n", (i32)(p & (u32)$FFFFFF));
    ck(r > (i32)180 && g < (i32)90, "the snapshot shows the strip (red), not a native view over it");
    // wrapping at a weight: every line of semibold text, measured semibold, fits the width
    u8* warnText = (u8*)"dave@example.com will receive this unencrypted, and so will everything anyone in this conversation sends them.";
    Array<Range>* sb = UXTextLayout.wrapFontWeight(warnText, (i16)300, (i32)13, (i32)UXWEIGHT_SEMIBOLD);
    Array<Range>* rg = UXTextLayout.wrapFont(warnText, (i16)300, (i32)13);
    bool fit = true;
    i32 widest = (i32)0;
    for (u32 i = (u32)0; i < sb.count(); i = i + (u32)1)
        {
        Range* r = (Range* ?)sb.get(i);
        u8 line[256];
        i32 n = r.len < (i32)255 ? r.len : (i32)255;
        for (i32 k = (i32)0; k < n; k = k + (i32)1)
            {
            line[k] = warnText[r.loc + k];
            }
        line[n] = (u8)0;
        i32 lw = gDriver.textWidthWeight(&line[0], (u8*)"", (i32)13, (i32)UXWEIGHT_SEMIBOLD, false);
        widest = lw > widest ? lw : widest;
        fit = fit && lw <= (i32)300;
        }
    Stdio.printf("  (semibold: %d line(s), widest %d of 300; regular wrap: %d line(s))\n", (i32)sb.count(), widest, (i32)rg.count());
    ck(fit, "wrapFontWeight's semibold lines each fit the width, measured semibold");
    if (gFails == (i32)0)
        {
        Stdio.printf("PASS: a JSON form relaid out (AppKit)\n");
        }
    else
        {
        Stdio.printf("FAIL: %d check(s)\n", gFails);
        }
    }
