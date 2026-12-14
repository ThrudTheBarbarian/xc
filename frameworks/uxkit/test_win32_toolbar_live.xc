// test_win32_toolbar_live.xc — an inline UXToolbar and a UXFormatBar on Win32, driven by real clicks
// (run_win32_toolbar_live.sh: under Wine, then on real Windows in its desktop session).  Each click is a
// WM_LBUTTONDOWN and WM_LBUTTONUP posted to the window and dispatched as the run loop does, so the
// driver follows the press as a person's: the release reaches the bar only through trackMouse.
// Checked: a click on the toolbar's first item (tag 0) and on a later one each fire the action once
// with that item's tag, inside a plain view inside a form view; a click on the format bar's Bold
// performs it once; then the customisation sheet, opened as More...'s item opens it (the caller keeps
// nothing), answers real clicks on Reset to Defaults and Done.
#import <Stdio.xc>
#import "UXWin32Driver.xc"
#import "UXWin32.h.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXView.xc"
#import "UXControl.xc"
#import "UXToolbar.xc"
#import "UXTextView.xc"
#import "UXFormatBar.xc"
#import "UXGeometry.xc"

i32 gFails;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + (i32)1;
        }
    }

UXWin32Driver* gDrv;
UXApplication* gAppT;
// a real click: the button pressed and let go at (x, y) in hwnd, each event dispatched as the run loop does
void realClick(pointer hwnd, i32 x, i32 y)
    {
    u32 lp = ((u32)y << (u32)16) | ((u32)x & (u32)$FFFF);
    PostMessageA(hwnd, (u32)WM_LBUTTONDOWN, (pointer)1, (pointer)(u64)lp);
    PostMessageA(hwnd, (u32)WM_LBUTTONUP, (pointer)0, (pointer)(u64)lp);
    MSG pm;
    for (i32 k = (i32)0; k < (i32)200 && PeekMessageA((pointer)&pm, (pointer)0, (u32)0, (u32)0, (u32)0) != (i32)0; k = k + (i32)1)
        {
        UXEvent* e = new UXEvent();
        gDrv.nextEvent((i32)0, e);
        gAppT.dispatchEvent(e);
        }
    }
// the centre of a view, in its window's coordinates
void clickView(UXWindow* w, UXView* v)
    {
    UXRect r = v.absoluteFrame();
    realClick(gW32Hwnds[w.handle], (i32)r.x + (i32)r.w / (i32)2, (i32)r.y + (i32)r.h / (i32)2);
    }

class CountingBar : UXFormatBar
    {
    i32 performed;
    i32 lastCmd;
    void perform(i32 cmd)
        {
        performed = performed + (i32)1;
        lastCmd = cmd;
        super.perform(cmd);
        }
    }

class Target : Object
    {
    UXToolbar* tb;
    i32 fired;
    i32 lastTag;
    void onTool(UXControl* c)
        {
        fired = fired + (i32)1;
        lastTag = tb.clickedTag();
        }
    }

void main(void)
    {
    gFails = (i32)0;
    UXWin32Driver* d = new UXWin32Driver();
    gDrv = d;
    gDriver = d;
    i32 scrW = (i32)0;
    i32 scrH = (i32)0;
    d.boot(&scrW, &scrH);
    UXApplication* app = new UXApplication();
    app.setDriver((UXViewDriver*)d);
    gApp = app;
    gAppT = app;
    UXWindow* win = new UXWindow();
    win.open((u8*)"Toolbar", UXGeom.make((i16)40, (i16)40, (i16)640, (i16)320), new UXView());
    app.addWindow(win);
    Target* t = new Target();
    UXView* form = new UXView();
    win.contentView.addSubview(form, UXGeom.make((i16)10, (i16)100, (i16)610, (i16)200));
    UXView* row = new UXView();
    form.addSubview(row, UXGeom.make((i16)8, (i16)72, (i16)400, (i16)26)); // the toolbar's top: window y 172
    UXToolbar* tb = new UXToolbar();
    t.tb = tb;
    tb.setInline(true);
    tb.allowItem((u8*)"sheet", (u8*)"Spreadsheet", (u8*)"table", (i32)0, (i16)0);
    tb.allowItem((u8*)"table", (u8*)"Table", (u8*)"table", (i32)3, (i16)0);
    tb.allowItem((u8*)"chart", (u8*)"Chart", (u8*)"chart", (i32)7, (i16)0);
    tb.setDefaultItems((u8*)"sheet,table,chart,flex");
    tb.setShowsMoreItem(true);
    tb.setAction(&t.onTool);
    row.addSubview(tb, UXGeom.make((i16)0, (i16)0, (i16)400, (i16)26));
    UXTextView* tv = new UXTextView();
    form.addSubview(tv, UXGeom.make((i16)8, (i16)140, (i16)400, (i16)50));
    tv.setText((u8*)"hello world");
    CountingBar* fb = new CountingBar();
    form.addSubview(fb, UXGeom.make((i16)8, (i16)104, (i16)590, (i16)UX_FMT_HEIGHT));
    fb.setTarget(tv);
    win.tree.finalise();
    win.displayAll();

    Stdio.printf("-- real clicks on an inline toolbar in a form\n");
    UXRect a = tb.absoluteFrame();
    pointer hwnd = gW32Hwnds[win.handle];
    realClick(hwnd, (i32)a.x + (i32)tb.itemAt((i32)0).x + (i32)tb.itemAt((i32)0).w / (i32)2, (i32)a.y + (i32)a.h / (i32)2);
    ck(t.fired == (i32)1 && t.lastTag == (i32)0, "a real click on the first item (tag 0) fires it once, with tag 0");
    realClick(hwnd, (i32)a.x + (i32)tb.itemAt((i32)2).x + (i32)tb.itemAt((i32)2).w / (i32)2, (i32)a.y + (i32)a.h / (i32)2);
    ck(t.fired == (i32)2 && t.lastTag == (i32)7, "...a real click on a later item fires it once more, with its tag");
    tb.setItemEnabled((i32)3, false); // Table, item 1: greyed out
    win.displayAll();
    realClick(hwnd, (i32)a.x + (i32)tb.itemAt((i32)1).x + (i32)tb.itemAt((i32)1).w / (i32)2, (i32)a.y + (i32)a.h / (i32)2);
    ck(t.fired == (i32)2 && t.lastTag == (i32)7, "a real click on an item greyed out with setItemEnabled fires nothing");
    tb.setItemEnabled((i32)3, true);
    Stdio.printf("-- a real click on the format bar\n");
    UXRect fa = fb.absoluteFrame();
    UXFormatButton* bold = fb.buttonFor((i32)UX_FMT_CMD_BOLD);
    realClick(hwnd, (i32)fa.x + (i32)bold.x + (i32)bold.w / (i32)2, (i32)fa.y + (i32)fa.h / (i32)2);
    ck(fb.performed == (i32)1 && fb.lastCmd == (i32)UX_FMT_CMD_BOLD, "a real click on Bold performs it once");

    Stdio.printf("-- the customisation sheet, opened as More...'s item opens it\n");
    tb.setItemIdentifiers((u8*)"chart");
    tb.customizePicked((UXMenuItem*)0); // the result is not kept
    UXToolbarSheet* sh = tb.customizationSheet();
    ck(sh != (UXToolbarSheet*)0 && sh.window() != (UXWindow*)0, "Customize Toolbar... opens the sheet, and the toolbar holds it");
    if (sh != (UXToolbarSheet*)0)
        {
        bool live = sh.doneButton.action && sh.resetButton.action;
        ck(live, "...after the call that opened it returns, Done's and Reset's actions are still set");
        UXWindow* sw2 = sh.window();
        sw2.displayAll();
        clickView(sw2, (UXView*)sh.resetButton);
        Stdio.printf("  (after Reset: %s)\n", tb.itemIdentifiers());
        ck(UXStr.same(tb.itemIdentifiers(), (u8*)"sheet,table,chart,flex"), "a real click on Reset to Defaults puts the default set back");
        clickView(sw2, (UXView*)sh.doneButton);
        }
    sh = (UXToolbarSheet*)0;
    ck(tb.customizationSheet() == (UXToolbarSheet*)0, "a real click on Done closes the sheet, and the toolbar lets it go");
    Stdio.printf(gFails == (i32)0 ? "PASS: an inline toolbar answers real clicks (Win32)\n" : "FAIL: %d check(s)\n", gFails);
    }
