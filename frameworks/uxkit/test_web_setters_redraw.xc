// test_web_setters_redraw.xc — setters_redraw_body.xc's checks on the web driver, under the node rig
// (run_setters_redraw.sh): each control setter that changes what a control shows marks it for display.
#import "UXWebDriver.xc"
#import "setters_redraw_body.xc"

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
    win.open((u8*)"Setters", UXGeom.make((i32)0, (i32)0, (i32)360, (i32)320), content);
    app.addWindow(win);
    runSetterChecks(win, content);
    Stdio.printf(gSetterFails == (i32)0 ? "PASS: control setters mark for display (web)\n" : "FAIL: %d check(s)\n", gSetterFails);
    }
