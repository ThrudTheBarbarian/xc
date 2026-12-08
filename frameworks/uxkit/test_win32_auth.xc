// test_win32_auth.xc — UXAuthSession on Windows: the loopback redirect (UXAuthLoopback), the request
// opened in the browser (the test plays the browser), the browser's request to the redirect ending the
// sign-in with the code and state, a page for the browser, a cancel, and no redirect = unavailable.
#import "UXWin32Driver.xc"
#import "UXWin32.h.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "auth_loopback_test.xc"

void pumpWin(void)
    {
    UXEvent* ev = new UXEvent();
    gDriver.pumpMessages((i32)10, ev);
    uxRunPosted();
    }
class Delegate : Object<UXApplicationDelegate>
    {
    i32 applicationDidStart(UXApplication* app)
        {
        UXWindow* win = new UXWindow();
        win.open((u8*)"Accounts", UXGeom.make((i16)60, (i16)60, (i16)300, (i16)200), new UXView());
        app.addWindow(win);
        runChecks(win, &pumpWin);
        Stdio.printf(gFails == (i32)0 ? "PASS: sign-in through the system browser (Win32)\n" : "FAIL: %d check(s)\n", gFails);
        PostQuitMessage((i32)0);
        return (i32)0;
        }
    }
void main(void)
    {
    UXWin32Driver* d = new UXWin32Driver();
    gDriver = d;
    Delegate* del = new Delegate();
    UXApplication* app = new UXApplication();
    app.setDelegate(del);
    app.run();
    }
