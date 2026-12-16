// test_web_composite_resize.xc — composite_resize_body.xc's checks on the web driver, under the node
// rig (run_composite_resize.sh).
#import "UXWebDriver.xc"
#import "composite_resize_body.xc"

void main(void)
    {
    UXWebDriver* wd = new UXWebDriver();
    gDriver = wd;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    gDriver.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    gApp = app;
    UXView* content = new UXView();
    UXWindow* win = new UXWindow();
    win.open((u8*)"Resize", UXGeom.make((i16)0, (i16)0, (i16)620, (i16)400), content);
    app.addWindow(win);
    runResizeChecks(win, content);
    Stdio.printf(gResizeFails == (i32)0 ? "PASS: composites follow their size (web)\n" : "FAIL: %d check(s)\n", gResizeFails);
    }
