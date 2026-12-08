// test_gtk_auth.xc — UXAuthSession on Linux (GTK): the loopback redirect (UXAuthLoopback), the request
// opened in the browser (the test plays the browser), the browser's request to the redirect ending the
// sign-in with the code and state, a page for the browser, a cancel, and no redirect = unavailable.
#import "UXGtkDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "auth_loopback_test.xc"

extern void ux_gtk_pump(void);
void pumpGtk(void)
    {
    ux_gtk_pump();
    uxRunPosted();
    }
void main(void)
    {
    UXGtkDriver* d = new UXGtkDriver();
    gDriver = d;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    if (!d.boot(&sw, &sh))
        {
        Stdio.printf("SKIP: no GTK display\n");
        return;
        }
    UXApplication* app = new UXApplication();
    app.setDriver((UXViewDriver*)d);
    gApp = app;
    UXWindow* win = new UXWindow();
    win.open((u8*)"Accounts", UXGeom.make((i16)0, (i16)0, (i16)300, (i16)200), new UXView());
    app.addWindow(win);
    runChecks(win, &pumpGtk);
    win.close();
    Stdio.printf(gFails == (i32)0 ? "PASS: sign-in through the system browser (GTK)\n" : "FAIL: %d check(s)\n", gFails);
    }
