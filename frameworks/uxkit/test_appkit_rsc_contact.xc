// test_appkit_rsc_contact.xc — a JSON form whose title label is empty in the form and set from code,
// and a column stack of buttons with one hidden, changed and relaid out (a mail client's contact
// sheet), run_appkit_rsc_contact.sh: every shown view's native control is where the layout put it, and
// the snapshot draws it.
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
    ck(c.compile(String.withCString("{ \"uxrsc\": 1, \"forms\": [ { \"form\": \"Contact\", \"owner\": \"Owner\", \"width\": 460, \"height\": 600, \"views\": [\n"
        "  { \"id\": \"name\", \"class\": \"UXLabel\", \"style\": \"title\", \"text\": \"\", \"top\": 20, \"left\": 24, \"right\": 24 },\n"
        "  { \"id\": \"summary\", \"class\": \"UXLabel\", \"text\": \"\", \"wrap\": true, \"below\": \"name\", \"gap\": \"small\", \"left\": 24, \"right\": 24 },\n"
        "  { \"id\": \"code\", \"class\": \"UXLabel\", \"text\": \"\", \"wrap\": true, \"align\": \"centre\", \"below\": \"summary\", \"gap\": \"large\", \"left\": 24, \"right\": 24 },\n"
        "  { \"id\": \"qr\", \"class\": \"RedStrip\", \"below\": \"code\", \"gap\": \"standard\", \"centreX\": true, \"width\": 200, \"height\": 200 },\n"
        "  { \"id\": \"problem\", \"class\": \"UXLabel\", \"text\": \"\", \"height\": 46, \"below\": \"qr\", \"gap\": \"standard\", \"left\": 24, \"right\": 24 },\n"
        "  { \"id\": \"actions\", \"class\": \"UXStack\", \"axis\": \"column\", \"spacing\": \"small\", \"below\": \"problem\", \"gap\": \"standard\", \"left\": 24, \"right\": 24, \"views\": [\n"
        "    { \"id\": \"scan\", \"class\": \"UXButton\", \"text\": \"Scan their code\" },\n"
        "    { \"id\": \"verify\", \"class\": \"UXButton\", \"text\": \"Mark as verified\" },\n"
        "    { \"id\": \"accept\", \"class\": \"UXButton\", \"text\": \"Accept\", \"hidden\": true },\n"
        "    { \"id\": \"forget\", \"class\": \"UXButton\", \"text\": \"Forget contact\" } ] },\n"
        "  { \"id\": \"close\", \"class\": \"UXButton\", \"text\": \"Done\", \"bottom\": 16, \"right\": 24 },\n"
        "  { \"id\": \"neverLegacy\", \"class\": \"UXCheckbox\", \"text\": \"Never legacy\", \"bottom\": 16, \"left\": 24, \"width\": 200 } ] } ] }"),
                 String.withCString("contact.rsc.json")),
       "the form compiles");
    Data* b = UXRscWriter.write(c.doc);
    UXView* content = new UXView();
    UXWindow* win = new UXWindow();
    win.open((u8*)"Security", UXGeom.make((i16)40, (i16)40, (i16)460, (i16)600), content);
    app.addWindow(win);
    UXRscInstance* ni = UXRsc.loadDocAs(UXRscReader.read(b.bytes(), (i32)b.length()), (i32)0, (i32)UXR_V_DESKTOP, (i32)UXR_V_ORIENT_NONE,
                                        (UXDesignable*)new Owner(), content);
    // a first refresh hides the checkbox, and the window draws without it
    named(ni, (u8*)"neverLegacy").setHidden(true);
    ni.relayout();
    win.displayAll();
    // as the app does: the title set, then a refresh that sets texts and shown flags and relays out
    UXLabel* name = (UXLabel* ?)(Object*)named(ni, (u8*)"name");
    name.setText((u8*)"Bob");
    ((UXLabel* ?)(Object*)named(ni, (u8*)"summary")).setText((u8*)"Their key has arrived. Yours goes to them with your first message; then you can compare safety codes.");
    named(ni, (u8*)"qr").setHidden(true);
    named(ni, (u8*)"scan").setHidden(false);
    named(ni, (u8*)"verify").setHidden(false);
    named(ni, (u8*)"accept").setHidden(true);
    named(ni, (u8*)"neverLegacy").setHidden(false); // shown again at the second refresh
    ni.relayout();
    win.displayAll();
    // and as its snapshot helper does
    win.tree.finalise();
    win.displayAll();
    gDriver.windowInvalidate(win.handle);
    i32 h = win.handle;
    UXImage* img = win.snapshot((UXRect*)0);
    u8* ids[6];
    ids[0] = (u8*)"name"; ids[1] = (u8*)"scan"; ids[2] = (u8*)"verify"; ids[3] = (u8*)"forget"; ids[4] = (u8*)"close"; ids[5] = (u8*)"neverLegacy";
    for (i32 k = (i32)0; k < (i32)6; k = k + (i32)1)
        {
        UXView* v = named(ni, ids[k]);
        UXRect f = v.frame();
        i32 ox = (i32)0;
        i32 oy = (i32)0;
        for (UXView* u = v; u != (UXView*)0; u = u.superview)
            {
            UXRect uf = u.frame();
            ox = ox + (i32)uf.x;
            oy = oy + (i32)uf.y;
            }
        i32 x = (i32)0;
        i32 y = (i32)0;
        i32 w = (i32)0;
        i32 hh = (i32)0;
        i32 has = ux_ak_control_frame(h, (i32)v.index, &x, &y, &w, &hh);
        i32 top = (i32)600 - y - hh;
        // dark pixels (text) inside the view's window rect
        i32 dark = (i32)0;
        for (i32 yy = oy; img != (UXImage*)0 && yy < oy + (i32)f.h && yy < img.h; yy = yy + (i32)1)
            {
            for (i32 xx = ox; xx < ox + (i32)f.w && xx < img.w; xx = xx + (i32)1)
                {
                u32 p = img.pixelRaw(xx, yy);
                if (((p >> (u32)8) & (u32)255) < (u32)90)
                    {
                    dark = dark + (i32)1;
                    }
                }
            }
        Stdio.printf("  (%s: layout %d,%d %dx%d in window %d,%d; native %d: %d,%d %dx%d; hidden %d; dark px %d)\n", ids[k], (i32)f.x, (i32)f.y, (i32)f.w, (i32)f.h,
                     ox, oy, has, x, top, w, hh, v.isHidden() ? 1 : 0, dark);
        // A push button keeps its native height, centred in the layout's frame (its native frame takes in
        // the bezel's shadow and focus ring): the same x and width, the same centre to a pixel.  Anything
        // else fills its frame exactly.
        bool placed = has != (i32)0 && x == ox && w == (i32)f.w;
        if ((UXButton* ?)v != (UXButton*)0 || (UXCheckbox* ?)v != (UXCheckbox*)0)
            {
            i32 dc = (top * (i32)2 + hh) - (oy * (i32)2 + (i32)f.h); // twice the centres' difference
            placed = placed && dc >= (i32)-2 && dc <= (i32)2;
            }
        else
            {
            placed = placed && top == oy && hh == (i32)f.h;
            }
        ck(placed, "the native control is where the layout put it");
        ck(dark > (i32)20, "...and the snapshot draws it");
        }
    // the hidden Accept takes no room in the stack: Forget follows Verify by the same step as Verify follows Scan
    i32 ys = (i32)named(ni, (u8*)"scan").frame().y;
    i32 yv = (i32)named(ni, (u8*)"verify").frame().y;
    i32 yf = (i32)named(ni, (u8*)"forget").frame().y;
    ck(yv > ys && yf - yv == yv - ys, "the hidden button takes no room: the next follows on at one step");
    Stdio.printf(gFails == (i32)0 ? "PASS: contact sheet (AppKit)\n" : "FAIL: %d check(s)\n", gFails);
    }
