// test_win32_dark_frame.xc — a window's frame follows the app's appearance on Windows
// (run_win32_dark_frame.sh): dark when the app chooses dark (UXApplication.setAppearance(2)), light for
// light, and the system's again for 0; a window opened while the app is dark opens dark.  Where DWM
// has no dark frame (Windows before 10 1809, a Wine without it) the checks are skipped, and the windows still open.
#import <Stdio.xc>
#import "UXWin32Driver.xc"
#import "UXWin32.h.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"

i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
void main(void)
    {
    UXWin32Driver* d = new UXWin32Driver();
    gDriver = d;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    d.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    app.setDriver((UXViewDriver*)d);
    gApp = app;
    UXWindow* w = new UXWindow();
    w.open((u8*)"Frame", UXGeom.make((i16)40, (i16)40, (i16)240, (i16)120), new UXView());
    app.addWindow(w);
    w.displayAll();
    i32 h = w.handle;
    bool sysDark = d.appearanceIsDark();
    i32 hr = ux_w32_test_dark_frame_hr(h);
    Stdio.printf("  (the system is %s; DWM answered %x)\n", sysDark ? (u8*)"dark" : (u8*)"light", hr);
    if (hr != (i32)0)
        {
        Stdio.printf("  skip the frame follows the appearance (DWM has no dark frame here)\n");
        ck(w.handle != (i32)0, "the window opens all the same");
        Stdio.printf(gFails == (i32)0 ? "PASS: dark window frames (skipped: no dark frame)\n" : "FAIL: %d check(s)\n", gFails);
        return;
        }
    ck(ux_w32_test_dark_frame(h) == (sysDark ? (i32)1 : (i32)0), "a new window's frame is the system's appearance");
    app.setAppearance((i32)2);
    ck(ux_w32_test_dark_frame(h) == (i32)1, "setAppearance(2): the frame is dark");
    UXWindow* w2 = new UXWindow();
    w2.open((u8*)"Second", UXGeom.make((i16)80, (i16)80, (i16)200, (i16)100), new UXView());
    app.addWindow(w2);
    w2.displayAll();
    ck(ux_w32_test_dark_frame(w2.handle) == (i32)1, "a window opened while the app is dark opens dark");
    app.setAppearance((i32)1);
    ck(ux_w32_test_dark_frame(h) == (i32)0 && ux_w32_test_dark_frame(w2.handle) == (i32)0, "setAppearance(1): both frames are light");
    app.setAppearance((i32)0);
    ck(ux_w32_test_dark_frame(h) == (sysDark ? (i32)1 : (i32)0), "setAppearance(0): the system's again");
    Stdio.printf(gFails == (i32)0 ? "PASS: dark window frames\n" : "FAIL: %d check(s)\n", gFails);
    }
