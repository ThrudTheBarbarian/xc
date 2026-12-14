// test_toolbar_sheet.xc — UXToolbar's drawn customisation sheet in a real window on each backend
// (AppKit capture, Win32, GTK, the web; run_appkit_toolbar_customize.sh, run_toolbar_sheet.sh,
// run_gtk_linux.sh test_toolbar_sheet, run_web_toolbar_sheet.sh): the sheet opens on the toolbar's
// window, an item dragged from its grid onto the bar lands where it is dropped, one dragged along the
// bar moves, one dragged off goes, each saved; Reset to Defaults restores the default set; the
// window's toolbar follows (on Win32 its native control is made again).
#import <Stdio.xc>
#if ARCH_wasm32
#else
pointer memcpy(pointer dst, pointer src, u64 n); // until the compiler declares it for every build style (#1526)
#endif
#if OS_windows
#import "UXWin32Driver.xc"
#elif ARCH_wasm32
#import "UXWebDriver.xc"
extern void ux_test_toolbar_sheet_done(i32 fails);
extern void ux_test_toolbar_sheet_seen(void); // the page looks at the canvas with the sheet up
#elif OS_linux
#import "UXGtkDriver.xc"
#else
#import "UXAppKitDriver.xc"
#endif
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXToolbar.xc"
#import "UXKeyValueStore.xc"

i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
bool is(u8* a, u8* b)
    {
    return UXStr.same(a, b);
    }
// A press, a move and a release in the sheet's view, at points in the view (as the window delivers
// them, in window coordinates)
UXEvent* at(UXView* v, i32 x, i32 y)
    {
    UXRect a = v.absoluteFrame();
    UXEvent* e = new UXEvent();
    e.x = (i16)((i32)a.x + x);
    e.y = (i16)((i32)a.y + y);
    return e;
    }
void drag(UXToolbarSheetView* v, i32 x0, i32 y0, i32 x1, i32 y1)
    {
    v.mouseDown(at(v, x0, y0));
    v.mouseDragged(at(v, (x0 + x1) / (i32)2, (y0 + y1) / (i32)2));
    v.mouseDragged(at(v, x1, y1));
    v.mouseUp(at(v, x1, y1));
    }
// The middle of the grid's cell for an identifier, of the bar's k-th item, and a point just past
// the middle of the bar's k-th item (a drop there lands after it)
i32 cellX(UXToolbarSheetView* v, u8* id)
    {
    for (i32 i = (i32)0; i < (i32)v.palette.count(); i = i + (i32)1)
        {
        if (is(((String*)v.palette.get((u32)i)).cString(), id))
            {
            UXRect r = v.cellRect(i);
            return (i32)r.x + (i32)r.w / (i32)2;
            }
        }
    return (i32)-1;
    }
i32 cellY(UXToolbarSheetView* v, u8* id)
    {
    for (i32 i = (i32)0; i < (i32)v.palette.count(); i = i + (i32)1)
        {
        if (is(((String*)v.palette.get((u32)i)).cString(), id))
            {
            UXRect r = v.cellRect(i);
            return (i32)r.y + (i32)r.h / (i32)2;
            }
        }
    return (i32)-1;
    }
i32 barMid(UXToolbarSheetView* v, i32 k)
    {
    Array<String>* cur = v.current();
    return v.barItemX(cur, k) + UXToolbarSheetView.identWidth(((String*)cur.get((u32)k)).cString()) / (i32)2;
    }
i32 barY(UXToolbarSheetView* v)
    {
    return v.barTop() + (i32)UXTBS_BARH / (i32)2;
    }
// The native toolbar's button count where there is one (Win32), else -1
i32 nativeButtons(UXWindow* w)
    {
#if OS_windows
    pointer tbh = FindWindowExA(gW32Hwnds[w.handle], (pointer)0, (pointer) "ToolbarWindow32", (pointer)0);
    if (tbh == (pointer)0)
        {
        return (i32)-1;
        }
    return (i32)SendMessageA(tbh, (u32)TB_BUTTONCOUNT, (pointer)0, (pointer)0);
#else
    return (i32)-1;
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
    UXKeyValueStore* kv = UXKeyValueStore.forDomain((u8*)"uxkit-test-toolbar-sheet");
    kv.removeKey((u8*)"UXToolbar.sheet.main");
    UXView* content = new UXView();
    UXWindow* win = new UXWindow();
    win.open((u8*)"Mail", UXGeom.make((i16)40, (i16)40, (i16)720, (i16)360), content);
    app.addWindow(win);
    UXToolbar* tb = new UXToolbar();
    content.addSubview(tb, UXGeom.make((i16)0, (i16)0, (i16)720, (i16)44));
    tb.allowItem((u8*)"new", (u8*)"New", (u8*)"compose", (i32)1, (i16)56);
    tb.allowItem((u8*)"reply", (u8*)"Reply", (u8*)"reply", (i32)2, (i16)56);
    tb.allowItem((u8*)"delete", (u8*)"Delete", (u8*)"delete", (i32)3, (i16)56);
    tb.allowItem((u8*)"flag", (u8*)"Flag", (u8*)"flag", (i32)4, (i16)56);
    tb.allowItem((u8*)"print", (u8*)"Print", (u8*)"print", (i32)5, (i16)56);
    tb.allowSearchField((u8*)"search", (u8*)"Search", (u8*)"Search", (i32)6, (i16)160);
    tb.setAutosaveStore(kv);
    tb.setAutosaveName((u8*)"sheet.main");
    tb.setDefaultItems((u8*)"new,reply,delete,flex,search");
    tb.setShowsMoreItem(true);
    win.displayAll();
    i32 nb0 = nativeButtons(win);

#if !OS_windows && !ARCH_wasm32 && !OS_linux
    UXToolbarSheet* s = tb.runCustomizationSheet(); // AppKit: the drawn sheet, asked for by name
#else
    UXToolbarSheet* s = tb.runCustomization();
#endif
    ck(s != (UXToolbarSheet*)0 && s.window() != (UXWindow*)0 && s.window().handle != (i32)0, "the drawn sheet opens in a window of its own");
    if (s == (UXToolbarSheet*)0)
        {
        Stdio.printf("FAIL: no sheet\n");
        return;
        }
    UXToolbarSheetView* v = s.sheetView();
    s.window().displayAll();
#if ARCH_wasm32
    // the repaint the run loop would do: the window, then the sheet over it
    UXWebDriver* wd = (UXWebDriver*)gDriver;
    wd.webPresent(win.handle);
    wd.webPresent(s.window().handle);
    ux_test_toolbar_sheet_seen();
#endif

    // Flag from the grid onto the bar, after New
    drag(v, cellX(v, (u8*)"flag"), cellY(v, (u8*)"flag"), barMid(v, (i32)0) + (i32)6, barY(v));
    Stdio.printf("  (after dragging Flag in: %s)\n", tb.itemIdentifiers());
    ck(is(tb.itemIdentifiers(), (u8*)"new,flag,reply,delete,flex,search"), "Flag dragged from the grid lands after New");
    ck(is(kv.stringFor((u8*)"UXToolbar.sheet.main"), (u8*)"new,flag,reply,delete,flex,search"), "  and is saved");
    win.displayAll();
    i32 nb1 = nativeButtons(win);
    if (nb0 >= (i32)0)
        {
        Stdio.printf("  (native toolbar buttons: %d, then %d)\n", nb0, nb1);
        ck(nb1 == nb0 + (i32)1, "  the window's native toolbar is made again with it");
        }

    // Flag along the bar, to after Delete
    drag(v, barMid(v, (i32)1), barY(v), barMid(v, (i32)3) + (i32)6, barY(v));
    ck(is(tb.itemIdentifiers(), (u8*)"new,reply,delete,flag,flex,search"), "Flag dragged along the bar moves after Delete");

    // Reply off the bar, into the grid
    drag(v, barMid(v, (i32)1), barY(v), cellX(v, (u8*)"print"), cellY(v, (u8*)"print"));
    ck(is(tb.itemIdentifiers(), (u8*)"new,delete,flag,flex,search"), "Reply dragged off the bar goes");
    Array<UXToolbarItem>* miss = tb.missingItems();
    ck(miss.count() == (u32)2 && is(((UXToolbarItem*)miss.get((u32)0)).label, (u8*)"Reply"), "  and More... lists it");
    win.displayAll();
    if (nb0 >= (i32)0)
        {
        ck(nativeButtons(win) == nb0, "  the native toolbar follows");
        }

    // a gap from the grid, and Reset
    drag(v, cellX(v, (u8*)"space"), cellY(v, (u8*)"space"), (i32)UXTBS_PAD + (i32)6, barY(v));
    ck(is(tb.itemIdentifiers(), (u8*)"space,new,delete,flag,flex,search"), "a space dragged to the front of the bar");
    s.onReset((UXControl*)0);
    ck(is(tb.itemIdentifiers(), (u8*)"new,reply,delete,flex,search"), "Reset to Defaults restores the default set");
    ck(is(kv.stringFor((u8*)"UXToolbar.sheet.main"), (u8*)"new,reply,delete,flex,search"), "  and saves it");
    s.window().displayAll();
    s.onDone((UXControl*)0);
    ck(s.window() == (UXWindow*)0, "Done closes the sheet");
    kv.removeKey((u8*)"UXToolbar.sheet.main");
    Stdio.printf(gFails == (i32)0 ? "PASS: the drawn toolbar sheet\n" : "FAIL: %d check(s)\n", gFails);
#if ARCH_wasm32
    ux_test_toolbar_sheet_done(gFails);
#endif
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
