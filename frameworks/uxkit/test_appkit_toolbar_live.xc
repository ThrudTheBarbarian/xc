// test_appkit_toolbar_live.xc — an inline UXToolbar in a live AppKit window, driven by real clicks (the
// appkit-toolbar-live gate).  Each click is a real NSEvent posted to the queue, so AppKit tracks the
// press as a person's is: the release reaches the toolbar only through trackMouse.
//
// The scene is a compose window's: the toolbar inside a plain row view inside a form view, its top at
// window y 172.  Checked: a click on the first item (tag 0) and on a later one each fire the action
// once, with that item's tag; a real click on an item greyed out with setItemEnabled fires nothing;
// then the customisation sheet, opened as More...'s "Customize Toolbar..."
// opens it (the caller keeps nothing), answers real clicks on Reset to Defaults and on Done: Reset
// puts the default set back, Done closes the sheet.  Build with -D TB_SHEET=0 for the clicks alone.
#import <Stdio.xc>
#if ARCH_wasm32
#else
pointer memcpy(pointer dst, pointer src, u64 n); // until the compiler declares it for every build style (#1526)
#endif
#import "UXAppKitDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXView.xc"
#import "UXControl.xc"
#import "UXToolbar.xc"
#import "UXGeometry.xc"
#import "UXGraphics.xc"
void ux_ak_post_click(i32 handle, i32 x, i32 y);
#ifndef TB_SHEET
#define TB_SHEET 1
#endif

i32 gFails;
void ck(u8* what, bool ok)
    {
    if (ok)
        {
        Stdio.printf("  ok   %s\n", what);
        }
    else
        {
        Stdio.printf("  FAIL %s\n", what);
        gFails = gFails + (i32)1;
        }
    }

class Back : UXView
    {
    void drawRect(UXGraphics* g, UXRect dirty)
        {
        g.fillRectRGB(self.bounds(), (i32)255, (i32)255, (i32)255);
        }
    }

UXWindow* gWin;
UXToolbar* gTb;
i32 gFired;
i32 gLastTag;
i32 gTurn;

class Target : Object
    {
    void onTool(UXControl* c)
        {
        gFired = gFired + (i32)1;
        gLastTag = gTb.clickedTag();
        }
    }

// the centre of item i, in window coordinates
void clickItem(i32 i)
    {
    UXRect a = gTb.absoluteFrame();
    UXToolbarItem* it = gTb.itemAt(i);
    ux_ak_post_click(gWin.handle, (i32)a.x + (i32)it.x + (i32)it.w / (i32)2, (i32)a.y + (i32)a.h / (i32)2);
    }
#if TB_SHEET
// the centre of a button in the sheet's window, in that window's coordinates
void clickInSheet(UXView* b)
    {
    UXRect r = b.absoluteFrame();
    UXToolbarSheet* sh = gTb.customizationSheet();
    ux_ak_post_click(sh.window().handle, (i32)r.x + (i32)r.w / (i32)2, (i32)r.y + (i32)r.h / (i32)2);
    }
#endif

void step(void)
    {
    gTurn = gTurn + (i32)1;
    if (gTurn == (i32)8)
        {
        UXRect a = gTb.absoluteFrame();
        Stdio.printf("  (toolbar at window %d,%d %dx%d; fired %d, tag %d)\n", (i32)a.x, (i32)a.y, (i32)a.w, (i32)a.h, gFired, gLastTag);
        ck((u8*)"a real click on the first item (tag 0) fires the action once, with tag 0", gFired == (i32)1 && gLastTag == (i32)0);
        clickItem((i32)2);
        }
    if (gTurn == (i32)16)
        {
        Stdio.printf("  (fired %d, tag %d)\n", gFired, gLastTag);
        ck((u8*)"...a real click on a later item fires it once more, with its tag", gFired == (i32)2 && gLastTag == (i32)7);
        gTb.setItemEnabled((i32)3, false); // Table, item 1: greyed out
        gWin.displayAll();
        clickItem((i32)1);
        }
    if (gTurn == (i32)20)
        {
        Stdio.printf("  (after a click on the greyed-out item: fired %d, tag %d)\n", gFired, gLastTag);
        ck((u8*)"a real click on an item greyed out with setItemEnabled fires nothing", gFired == (i32)2 && gLastTag == (i32)7);
        gTb.setItemEnabled((i32)3, true);
#if TB_SHEET
        gTb.setItemIdentifiers((u8*)"chart");
        gTb.customizePicked((UXMenuItem*)0); // as More...'s item does: the result is not kept
        UXToolbarSheet* sh = gTb.customizationSheet();
        ck((u8*)"Customize Toolbar... opens the sheet, and the toolbar holds it", sh != (UXToolbarSheet*)0 && sh.window() != (UXWindow*)0);
        // a callback never owns its receiver: had nothing held the sheet, its buttons' actions would be null now
        bool live = sh != (UXToolbarSheet*)0 && sh.doneButton.action && sh.resetButton.action;
        ck((u8*)"...after the call that opened it returns, Done's and Reset's actions are still set", live);
        if (sh == (UXToolbarSheet*)0)
            {
            gTurn = (i32)40;
            return;
            }
        sh.window().displayAll();
        clickInSheet((UXView*)sh.resetButton);
#else
        gTurn = (i32)40;
#endif
        }
#if TB_SHEET
    if (gTurn == (i32)28)
        {
        Stdio.printf("  (after Reset: %s)\n", gTb.itemIdentifiers());
        ck((u8*)"a real click on Reset to Defaults puts the default set back", UXStr.same(gTb.itemIdentifiers(), (u8*)"sheet,table,chart,flex"));
        UXToolbarSheet* sh = gTb.customizationSheet();
        if (sh != (UXToolbarSheet*)0)
            {
            clickInSheet((UXView*)sh.doneButton);
            }
        }
    if (gTurn == (i32)36)
        {
        ck((u8*)"a real click on Done closes the sheet, and the toolbar lets it go", gTb.customizationSheet() == (UXToolbarSheet*)0);
        gTurn = (i32)40;
        }
#endif
    if (gTurn == (i32)40)
        {
        Stdio.printf(gFails == (i32)0 ? "PASS: an inline toolbar answers real clicks\n" : "FAIL: %d\n", gFails);
        gApp.everyTurn((turnHook_t*)0, (i32)0);
        gApp.stop();
        }
    }

class Delegate : Object<UXApplicationDelegate>
    {
    Target* target;
    i32 applicationDidStart(UXApplication* app)
        {
        target = new Target();
        gWin = new UXWindow();
        gWin.open((u8*)"toolbar", UXGeom.make((i16)60, (i16)60, (i16)420, (i16)300), new Back());
        app.addWindow(gWin);
        UXView* form = new UXView();
        gWin.contentView.addSubview(form, UXGeom.make((i16)10, (i16)100, (i16)400, (i16)180));
        UXView* row = new UXView();
        form.addSubview(row, UXGeom.make((i16)8, (i16)72, (i16)384, (i16)26)); // the toolbar's top: window y 172
        gTb = new UXToolbar();
        gTb.setInline(true);
        gTb.allowItem((u8*)"sheet", (u8*)"Spreadsheet", (u8*)"table", (i32)0, (i16)0);
        gTb.allowItem((u8*)"table", (u8*)"Table", (u8*)"table", (i32)3, (i16)0);
        gTb.allowItem((u8*)"chart", (u8*)"Chart", (u8*)"chart", (i32)7, (i16)0);
        gTb.setDefaultItems((u8*)"sheet,table,chart,flex");
        gTb.setShowsMoreItem(true);
        gTb.setAction(&target.onTool);
        row.addSubview(gTb, UXGeom.make((i16)0, (i16)0, (i16)384, (i16)26));
        gWin.displayAll();
        ux_ak_post_click(gWin.handle, (i32)400, (i32)20); // the backdrop: the click that activates the window
        clickItem((i32)0);
        app.everyTurn(&step, (i32)16);
        return (i32)0;
        }
    }

void main(void)
    {
    gFails = (i32)0;
    gFired = (i32)0;
    gLastTag = (i32)-1;
    UXAppKitDriver* d = new UXAppKitDriver();
    gDriver = d;
    d.setInteractive(true);
    UXApplication* app = new UXApplication();
    d.attachApp(app);
    gApp = app;
    app.setDelegate(new Delegate());
    app.run();
    }
