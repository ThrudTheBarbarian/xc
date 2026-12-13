// test_tooltips.xc — tooltips (UXView.setToolTip): the window's tooltip regions, and each backend's own
// tooltips read back from the platform.  A native control (a button, its tooltip set before it is in
// the window) gets its own tooltip; a drawn view gets a region of the window's drawing surface; a hidden
// view, a cleared tip and a view scrolled out of its scroll view get none, and a view in a scroll view is
// clipped to it.  Then a tip changes, and all are cleared.  The same source on every desktop backend: the
// driver comes from the target, and only the read-back differs.
#import <Stdio.xc>
#if OS_windows
#import "UXWin32Driver.xc"
#elif ARCH_wasm32
#import "UXWebDriver.xc"
#elif OS_linux
#import "UXGtkDriver.xc"
#else
#import "UXAppKitDriver.xc"
#endif
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXControl.xc"
#import "UXScrollView.xc"

#if ARCH_wasm32
extern i32 ux_test_tip_rects(i32 handle, u8* out, i32 cap);
#endif
i32 gFails;
void ck(bool ok, u8* what)
    {
    Stdio.printf(ok ? "  ok   %s\n" : "  FAIL %s\n", what);
    if (!ok)
        {
        gFails = gFails + (i32)1;
        }
    }
bool has(u8* s, u8* sub)
    {
    return s != (u8*)0 && String.withCString(s).contains(String.withCString(sub));
    }

// "x,y,w,h|words" for each region, one per line, as the backends' read-backs give them
String* regionsText(Array* a, bool withControls, UXButton* btn)
    {
    String* s = String.withCString((u8*)"");
    for (u32 i = (u32)0; i < a.count(); i = i + (u32)1)
        {
        UXToolTipRegion* r = (UXToolTipRegion*)a.get(i);
        if (!withControls && r.node == (i32)btn.index)
            {
            continue;
            }
        s = String.withFormat("%s%d,%d,%d,%d|%s\n", s.cString(), r.x, r.y, r.w, r.h, r.text);
        }
    return s;
    }

// The backend's own tooltips now: the drawn regions it installed ("x,y,w,h|words" per line) and the
// button's own tooltip.  nil where this backend has no read-back.
String* nativeRegions(UXWindow* win)
    {
#if OS_windows
    String* s = String.withCString((u8*)"");
    i32 n = w32TestTipCount(win.handle);
    for (i32 k = (i32)0; k < n; k = k + (i32)1)
        {
        String* t = w32TestTip(win.handle, k);
        if (t != (String*)0 && !t.hasPrefix(String.withCString((u8*)"hwnd|")))
            {
            s = String.withFormat("%s%s\n", s.cString(), t.cString());
            }
        }
    return s;
#elif ARCH_wasm32
    u8 buf[4096];
    ux_test_tip_rects(win.handle, &buf[0], (i32)4096);
    return String.withCString(&buf[0]);
#elif OS_linux
    return String.withCString(ux_gtk_test_tip_rects(win.handle));
#else
    u8 buf[4096];
    ux_ak_test_tip_rects(win.handle, &buf[0], (i32)4096);
    String* s = String.withCString(&buf[0]);
    return s.byteLength() > (u32)0 ? String.withFormat("%s\n", s.cString()) : s;
#endif
    }
String* nativeControlTip(UXWindow* win, UXButton* b)
    {
#if OS_windows
    i32 n = w32TestTipCount(win.handle);
    for (i32 k = (i32)0; k < n; k = k + (i32)1)
        {
        String* t = w32TestTip(win.handle, k);
        if (t != (String*)0 && t.hasPrefix(String.withCString((u8*)"hwnd|")))
            {
            return t.substringFromByte((u32)5);
            }
        }
    return String.withCString((u8*)"");
#elif ARCH_wasm32
    return String.withCString((u8*)""); // nothing is native on the web: the button's tip is a region
#elif OS_linux
    return String.withCString(ux_gtk_test_control_tip(win.handle, (i32)b.index));
#else
    u8 buf[512];
    buf[0] = (u8)0;
    ux_ak_test_control_tip(win.handle, (i32)b.index, &buf[0], (i32)512);
    return String.withCString(&buf[0]);
#endif
    }

void body(void)
        {
        i32 sw = (i32)0;
        i32 sh = (i32)0;
        gDriver.boot(&sw, &sh);
        UXApplication* app = new UXApplication();
        app.setDriver(gDriver);
        app.running = true;
        gApp = app;
        Stdio.printf("-- tooltips (setToolTip)\n");
        UXView* content = new UXView();
        UXWindow* win = new UXWindow();
        win.open((u8*)"Tips", UXGeom.make((i16)60, (i16)60, (i16)400, (i16)300), content);
        app.addWindow(win);
        // a native control, its tooltip set before it is in the window
        UXButton* btn = new UXButton();
        btn.setTitle((u8*)"Go");
        btn.setToolTip((u8*)"Go now");
        ck(UXStr.same(btn.toolTip(), (u8*)"Go now"), "a tooltip set before the view is in a tree reads back");
        content.addSubview(btn, UXGeom.make((i16)10, (i16)10, (i16)80, (i16)24));
        // a drawn view
        UXView* drawn = new UXView();
        content.addSubview(drawn, UXGeom.make((i16)10, (i16)60, (i16)100, (i16)40));
        drawn.setToolTip((u8*)"A drawn view");
        // hidden, and cleared: none
        UXView* hid = new UXView();
        content.addSubview(hid, UXGeom.make((i16)10, (i16)120, (i16)100, (i16)40));
        hid.setToolTip((u8*)"Hidden");
        hid.setHidden(true);
        UXView* cleared = new UXView();
        content.addSubview(cleared, UXGeom.make((i16)10, (i16)180, (i16)100, (i16)40));
        cleared.setToolTip((u8*)"Cleared");
        cleared.setToolTip((u8*)0);
        ck(cleared.toolTip() == (u8*)0, "a cleared tooltip reads back as none");
        // in a scroll view: one straddling its bottom edge (clipped), one scrolled out of sight (none)
        UXScrollView* sv = new UXScrollView();
        content.addSubview(sv, UXGeom.make((i16)150, (i16)60, (i16)200, (i16)100));
        UXView* inside = new UXView();
        sv.document().addSubview(inside, UXGeom.make((i16)10, (i16)70, (i16)120, (i16)60));
        inside.setToolTip((u8*)"Straddling");
        UXView* below = new UXView();
        sv.document().addSubview(below, UXGeom.make((i16)10, (i16)300, (i16)120, (i16)40));
        below.setToolTip((u8*)"Below");
        sv.setDocumentHeight((i32)400);
        win.tree.finalise();
        win.displayAll();

        Array* rs = win.toolTipRegions();
        String* all = regionsText(rs, true, btn);
        Stdio.printf("    (regions:\n%s    )\n", all.cString());
        ck(rs.count() == (u32)3, "three regions: the button, the drawn view, the one in the scroll view");
        ck(has(all.cString(), (u8*)"10,10,80,24|Go now"), "the button's, where it is");
        ck(has(all.cString(), (u8*)"10,60,100,40|A drawn view"), "the drawn view's, in window coordinates");
        UXRect sf = sv.absoluteFrame();
        UXRect inf = inside.absoluteFrame();
        i32 bottom = (i32)sf.y + (i32)sf.h;
        String* clipped = String.withFormat("%d,%d,%d,%d|Straddling", (i32)inf.x, (i32)inf.y, (i32)inf.w, bottom - (i32)inf.y);
        ck(has(all.cString(), clipped.cString()), "the view in the scroll view: clipped at the scroll view's bottom edge");
        ck(!has(all.cString(), (u8*)"Hidden") && !has(all.cString(), (u8*)"Cleared") && !has(all.cString(), (u8*)"Below"),
           "none for a hidden view, a cleared tip, or a view scrolled out of sight");

#if ARCH_wasm32
        String* want = regionsText(rs, true, btn); // nothing native on the web: the button's is a region too
#else
        String* want = regionsText(rs, false, btn);
#endif
        String* got = nativeRegions(win);
        Stdio.printf("    (the backend's regions:\n%s    )\n", got.cString());
        ck(got.equals(want), "the backend installed exactly the drawn views' regions");
#if !ARCH_wasm32
        ck(nativeControlTip(win, btn).equals(String.withCString((u8*)"Go now")), "the button's native control has its own tooltip");
#endif
#if OS_linux
        ck(UXStr.same(ux_gtk_test_tip_at(win.handle, (i32)60, (i32)80), (u8*)"A drawn view"),
           "query-tooltip answers the drawn view's words over it");
#endif

        drawn.setToolTip((u8*)"Changed");
        win.display();
        ck(has(nativeRegions(win).cString(), (u8*)"10,60,100,40|Changed"), "a changed tip reaches the backend on the next display");
        btn.setToolTip((u8*)0);
        drawn.setToolTip((u8*)0);
        inside.setToolTip((u8*)0);
        win.display();
        ck(nativeRegions(win).byteLength() == (u32)0 && win.toolTipRegions().count() == (u32)0, "all cleared: the backend has none");
#if !ARCH_wasm32
        ck(nativeControlTip(win, btn).byteLength() == (u32)0, "...and the button's own tooltip is gone");
#endif

        win.close();
        Stdio.printf(gFails == (i32)0 ? "PASS: tooltips\n" : "FAIL: %d check(s)\n", gFails);
        }

void main(void)
    {
#if OS_windows
    gDriver = new UXWin32Driver();
#elif ARCH_wasm32
    gDriver = new UXWebDriver();
#elif OS_linux
    gDriver = new UXGtkDriver();
#else
    ux_ak_set_capture((i32)1);
    gDriver = new UXAppKitDriver();
#endif
    body();
    }
