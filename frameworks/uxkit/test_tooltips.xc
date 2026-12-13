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
#import "UXToolbar.xc"
#import "UXFormatBar.xc"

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

// The words of the region over window point (x, y) in the window's list now, or "".
u8* tipAt(UXWindow* win, i32 x, i32 y)
    {
    Array* rs = win.toolTipRegions();
    u8* found = (u8*)"";
    for (u32 i = (u32)0; i < rs.count(); i = i + (u32)1)
        {
        UXToolTipRegion* r = (UXToolTipRegion*)rs.get(i);
        if (x >= r.x && x < r.x + r.w && y >= r.y && y < r.y + r.h)
            {
            found = r.text;
            }
        }
    return found;
    }
bool tipIs(UXWindow* win, i32 x, i32 y, u8* want)
    {
    u8* got = tipAt(win, x, y);
    if (!UXStr.same(got, want))
        {
        Stdio.printf("    (at %d,%d: '%s', not '%s')\n", x, y, got, want);
        }
    return UXStr.same(got, want);
    }
// Bar items: an inline toolbar's items (their own tips, a picture-only item's label, More...'s words),
// following an overflow and a rearrangement; the format bar's buttons with their shortcuts; a native
// window toolbar's items where the backend makes one.
void barChecks(UXApplication* app)
    {
    Stdio.printf("-- tooltips on bar items\n");
    bool apple = gUXCommandModifier == (u16)UX_MOD_CMD;
    ck(UXStr.same(UXMenuKey.shortcutText((u8)'b', (i32)UX_MOD_CMD, true), (u8*)"⌘B") &&
       UXStr.same(UXMenuKey.shortcutText((u8)'z', (i32)(UX_MOD_CMD | UX_MOD_SHIFT), true), (u8*)"⇧⌘Z") &&
       UXStr.same(UXMenuKey.shortcutText((u8)'b', (i32)UX_MOD_CTRL, false), (u8*)"Ctrl+B") &&
       UXStr.same(UXMenuKey.shortcutText((u8)'z', (i32)(UX_MOD_CTRL | UX_MOD_SHIFT), false), (u8*)"Ctrl+Shift+Z"),
       "a shortcut spelled for people: ⌘B, ⇧⌘Z on Apple's platforms; Ctrl+B, Ctrl+Shift+Z elsewhere");
    UXView* content = new UXView();
    UXWindow* win = new UXWindow();
    win.open((u8*)"Bars", UXGeom.make((i16)60, (i16)60, (i16)640, (i16)200), content);
    app.addWindow(win);
    UXToolbar* tb = new UXToolbar();
    tb.setInline(true);
    tb.allowItem((u8*)"table", (u8*)"Spreadsheet", (u8*)"table", (i32)1, (i16)0);
    tb.allowItem((u8*)"chart", (u8*)"Plot", (u8*)"chart", (i32)2, (i16)0);
    tb.allowItem((u8*)"notes", (u8*)"Notes", (u8*)"", (i32)3, (i16)0);
    tb.allowItem((u8*)"cube", (u8*)"Model", (u8*)"cube", (i32)4, (i16)0);
    tb.setDefaultItems((u8*)"table,chart,notes,cube");
    tb.setShowsMoreItem(true);
    tb.setItemToolTip((u8*)"table", (u8*)"Insert a spreadsheet");
    content.addSubview(tb, UXGeom.make((i16)10, (i16)10, (i16)400, (i16)26));
    UXFormatBar* fb = new UXFormatBar();
    content.addSubview(fb, UXGeom.make((i16)10, (i16)60, (i16)600, (i16)26));
    win.tree.finalise();
    win.displayAll();
    tb.layout((i16)400);
    UXToolbarItem* t0 = tb.itemAt((i32)0);
    UXToolbarItem* t1 = tb.itemAt((i32)1);
    UXToolbarItem* t2 = tb.itemAt((i32)2);
    UXToolbarItem* tm = tb.itemAt(tb.count() - (i32)1);
    i32 y = (i32)20;
    ck(tipIs(win, (i32)10 + (i32)t0.x + (i32)t0.w / (i32)2, y, (u8*)"Insert a spreadsheet"), "an item's own tooltip, over it");
    ck(tipIs(win, (i32)10 + (i32)t1.x + (i32)t1.w / (i32)2, y, (u8*)"Plot"), "a picture-only item with no tooltip says its label");
    ck(tipIs(win, (i32)10 + (i32)t2.x + (i32)t2.w / (i32)2, y, (u8*)""), "an item showing its label says nothing more");
    ck(tipIs(win, (i32)10 + (i32)tm.x + (i32)tm.w / (i32)2, y, (u8*)"More items, and Customize Toolbar…"), "More... says what it does");
    String* nat = nativeRegions(win);
    ck(nat.contains(String.withCString((u8*)"|Insert a spreadsheet")) && nat.contains(String.withCString((u8*)"|More items, and Customize Toolbar…")) &&
       nat.contains(String.withCString((u8*)"|Bold (")), "the bars' regions reach the backend");
    // a rearrangement: the tooltip goes with its item
    tb.setItemIdentifiers((u8*)"cube,table");
    win.display();
    tb.layout((i16)400);
    UXToolbarItem* m0 = tb.itemAt((i32)1);
    ck(UXStr.same(m0.ident, (u8*)"table") && tipIs(win, (i32)10 + (i32)m0.x + (i32)m0.w / (i32)2, y, (u8*)"Insert a spreadsheet"),
       "rearranged: the tooltip follows its item to its new place");
    // an overflow: a bar too narrow for its last items has no regions for them
    tb.setItemIdentifiers((u8*)"table,chart,notes,cube");
    tb.setFrame(UXGeom.make((i16)10, (i16)10, (i16)70, (i16)26));
    win.display();
    tb.layout((i16)70);
    bool cut = false;
    bool clean = true;
    for (i32 i = (i32)0; i < tb.count(); i = i + (i32)1)
        {
        UXToolbarItem* it = tb.itemAt(i);
        if (!it.visible)
            {
            cut = true;
            u8* t = tb.tipFor(it, false);
            Array* rs = win.toolTipRegions();
            for (u32 k = (u32)0; t != (u8*)0 && k < rs.count(); k = k + (u32)1)
                {
                if (UXStr.same(((UXToolTipRegion*)rs.get(k)).text, t))
                    {
                    clean = false;
                    }
                }
            }
        }
    ck(cut && clean, "overflowed items have no regions");
    // the format bar: names, with the shortcut where the text view gives one
    UXFormatButton* bold = fb.buttonFor((i32)UX_FMT_CMD_BOLD);
    UXFormatButton* strike = fb.buttonFor((i32)UX_FMT_CMD_STRIKE);
    u8* boldWant = apple ? (u8*)"Bold (⌘B)" : (u8*)"Bold (Ctrl+B)";
    ck(bold != (UXFormatButton*)0 && tipIs(win, (i32)10 + bold.x + bold.w / (i32)2, (i32)70, boldWant),
       apple ? (u8*)"the format bar's Bold says Bold (⌘B)" : (u8*)"the format bar's Bold says Bold (Ctrl+B)");
    ck(strike == (UXFormatButton*)0 || tipIs(win, (i32)10 + strike.x + strike.w / (i32)2, (i32)70, strike.name),
       "a button without a shortcut says its name");
    UXFormatButton* font = fb.buttonFor((i32)UX_FMT_CMD_FONT);
    ck(font == (UXFormatButton*)0 || (font.popup != (UXPopUpButton*)0 && font.popup.toolTip() != (u8*)0),
       "a pop-up has a tooltip of its own");
    win.close();
#if OS_windows
    // a native window toolbar: each button's tooltip in the toolbar's own tooltip control
    UXView* c2 = new UXView();
    UXWindow* w2 = new UXWindow();
    w2.open((u8*)"Native", UXGeom.make((i16)60, (i16)60, (i16)640, (i16)200), c2);
    app.addWindow(w2);
    UXToolbar* nt = new UXToolbar();
    nt.allowItem((u8*)"new", (u8*)"New", (u8*)"new", (i32)1, (i16)60);
    nt.allowItem((u8*)"reply", (u8*)"Reply", (u8*)"reply", (i32)2, (i16)60);
    nt.setDefaultItems((u8*)"new,reply");
    nt.setShowsMoreItem(true);
    nt.setItemToolTip((u8*)"reply", (u8*)"Reply to the sender");
    c2.addSubview(nt, UXGeom.make((i16)0, (i16)0, (i16)640, (i16)40));
    w2.tree.finalise();
    w2.displayAll();
    String* rt = w32TestToolbarTip(w2.handle, (i32)nt.index, (i32)2);
    String* mt = w32TestToolbarTip(w2.handle, (i32)nt.index, (i32)UXTB_MORE_TAG);
    Stdio.printf("    (native toolbar tips: reply '%s', more '%s')\n", rt != (String*)0 ? rt.cString() : (u8*)"-", mt != (String*)0 ? mt.cString() : (u8*)"-");
    ck(rt != (String*)0 && rt.equals(String.withCString((u8*)"Reply to the sender")), "a native toolbar button's own tooltip, in the toolbar's tooltip control");
    ck(mt != (String*)0 && mt.equals(String.withCString((u8*)"More items, and Customize Toolbar…")), "  and More...'s");
    w2.close();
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
        barChecks(app);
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
