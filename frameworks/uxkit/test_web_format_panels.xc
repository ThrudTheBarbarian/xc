// test_web_format_panels.xc -- a Format menu's Show Fonts and Show Colours in a browser's worker run
// loop (UXFormatPanels).  The browser has no font or colour panel a page can use, so UXKit draws its
// own: each in a window of its own, composited on the page's canvas above the document window, and
// not a sheet (the document stays usable).  The shared checks (format_panels_body.xc) open them from
// the menu, move the selection between two text views (contenteditable editors on the page), drive
// the panels' controls, and close and reopen a panel.  run_web_format_panels.sh runs it in Chrome.
#import <Stdio.xc>
#import "UXWebDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXView.xc"
#import "UXTextView.xc"
#import "UXFormatPanels.xc"
#import "format_panels_body.xc"

// The panel is a live window of its own, drawn above, and not a sheet of the document window.
bool webUtility(UXWindow* panel, UXWindow* owner)
    {
    if (panel == (UXWindow*)0 || panel.handle <= (i32)0 || panel.handle >= (i32)UXWEB_MAXW || panel.handle == owner.handle)
        {
        return false;
        }
    return gWebLive[panel.handle] != (i32)0 && gWebSheetOf[panel.handle] == (i32)0;
    }

void main(void)
    {
    UXWebDriver* d = new UXWebDriver();
    gDriver = d;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    d.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    gApp = app;
    UXWindow* win = new UXWindow();
    win.open((u8*)"Format", UXGeom.make((i16)0, (i16)0, (i16)420, (i16)260), new UXView());
    app.addWindow(win);
    win.tree.finalise();
    win.displayAll();
    i32 fails = formatPanelsChecks(win, &webUtility);
    Stdio.printf(fails == (i32)0 ? "PASS: web modeless format panels follow the selection and apply live\n" : "FAIL: %d check(s)\n", fails);
    }
