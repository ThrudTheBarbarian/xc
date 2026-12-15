// test_win32_scripted_drag.xc — whole drags from presses a test makes up, on Win32 (run_scripted_drag.sh:
// under Wine, then on real Windows): scripted_drag_body.xc in a real window.
#import <Stdio.xc>
#import "UXWin32Driver.xc"
#import "UXApplication.xc"
#import "scripted_drag_body.xc"

void main(void)
    {
    UXWin32Driver* d = new UXWin32Driver();
    gDriver = d;
    i32 scrW = (i32)0;
    i32 scrH = (i32)0;
    d.boot(&scrW, &scrH);
    UXApplication* app = new UXApplication();
    app.setDriver((UXViewDriver*)d);
    gApp = app;
    i32 fails = scriptedDragChecks(app, true);
    Stdio.printf(fails == (i32)0 ? "PASS: whole drags from made-up presses (Win32)\n" : "FAIL: %d check(s)\n", fails);
    }
