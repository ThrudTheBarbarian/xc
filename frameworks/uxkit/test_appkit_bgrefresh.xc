// test_appkit_bgrefresh.xc — UXBackgroundRefresh on macOS: a refresh asked for every 10 s is run by the
// system (NSBackgroundActivityScheduler) within its interval and tolerance; the app says it is done, and
// stopping ends it.  The app waits in its run loop for the run (a minute at most).
#import <Stdio.xc>
#import "UXAppKitDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXBackgroundRefresh.xc"

i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
UXApplication* gA;
UXBackgroundRefresh* gR;
i32 gRuns;
class Starter : Object<UXApplicationDelegate>
    {
    void fetch(UXBackgroundRefresh* r)
        {
        gRuns = gRuns + (i32)1;
        ck(r == gR && r.isRunning(), "the system runs the refresh, and it is running");
        r.done(true);
        ck(!r.isRunning(), "done ends the run");
        r.stop();
        Stdio.printf(gFails == (i32)0 ? "PASS: background refresh (AppKit)\n" : "FAIL: %d check(s)\n", gFails);
        gA.stop();
        }
    i32 applicationDidStart(UXApplication* app)
        {
        gA = app;
        UXWindow* win = new UXWindow();
        win.open((u8*)"Mail", UXGeom.make((i16)60, (i16)60, (i16)300, (i16)200), new UXView());
        app.addWindow(win);
        gR = UXBackgroundRefresh.start((u8*)"org.compile-xc.uxkit.test.fetch", (i32)10, &self.fetch);
        ck(gR != (UXBackgroundRefresh*)0 && !gR.isRunning(), "a refresh every 10 s is taken");
        return (i32)0;
        }
    }
void main(void)
    {
    UXAppKitDriver* d = new UXAppKitDriver();
    gDriver = d;
    UXApplication* app = new UXApplication();
    app.setDriver((UXViewDriver*)d);
    Starter* s = new Starter();
    app.setDelegate(s);
    app.run();
    if (gRuns == (i32)0)
        {
        Stdio.printf("FAIL: the system never ran the refresh\n");
        }
    }
