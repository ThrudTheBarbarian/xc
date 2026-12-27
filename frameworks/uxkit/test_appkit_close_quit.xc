// test_appkit_close_quit.xc — closing a window on AppKit (run_appkit_close_quit.sh): the close box closes
// that window and no other, the app goes on while others are open, the last one ends it unless the
// app said setQuitsWhenLastWindowCloses(false), and a click on the Dock icon is told to the app.
#import <Stdio.xc>
#import "UXAppKitDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
void ux_ak_set_capture(i32 on);
i32 ux_ak_test_should_close(i32 handle);
i32 ux_ak_test_reopen(i32 visible);
void ux_ak_run_for(i32 ms);

i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
class Watch : Object
    {
    i32 reopens;
    bool visible;
    void reopen(Notification* n)
        {
        reopens = reopens + (i32)1;
        Number* v = (Number* ?)n.userInfo.get(String.withCString((u8*)"hasVisibleWindows"));
        visible = v != (Number*)0 && v.asBool();
        }
    }
UXWindow* openWin(UXApplication* app, u8* title, i32 x)
    {
    UXWindow* w = new UXWindow();
    w.open(title, UXGeom.make((i32)x, (i32)40, (i32)200, (i32)120), new UXView());
    app.addWindow(w);
    w.displayAll();
    return w;
    }
// the close box, as AppKit asks: the toolkit takes it (AppKit is told no) on the next pass of the loop
bool closeBox(UXWindow* w)
    {
    bool appkitCloses = ux_ak_test_should_close(w.handle) == (i32)1;
    ux_ak_run_for((i32)50);
    return !appkitCloses;
    }
void main(void)
    {
    ux_ak_set_capture((i32)1);
    UXAppKitDriver* d = new UXAppKitDriver();
    gDriver = d;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    d.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    app.setDriver((UXViewDriver*)d);
    gApp = app;
    d.attachApp(app);
    app.running = true;
    UXWindow* mainW = openWin(app, (u8*)"Inbox", (i32)40);
    UXWindow* compose = openWin(app, (u8*)"New Message", (i32)300);
    UXWindow* trust = openWin(app, (u8*)"Trust", (i32)560);
    ck(closeBox(compose), "the close box goes to the toolkit, not AppKit");
    ck(!compose.isOpen() && mainW.isOpen() && trust.isOpen(), "...which closes that window and no other");
    ck(app.isRunning(), "...and the app goes on (it quit on any close)");
    closeBox(trust);
    ck(!trust.isOpen() && mainW.isOpen() && app.isRunning(), "another window closed: the app still goes on");
    // the last window, with the default: the app ends, as on every platform
    closeBox(mainW);
    ck(!mainW.isOpen() && !app.isRunning(), "the last window closed: the app ends (the default)");
    // a Mac app that stays with no window open, until Quit
    app.running = true;
    app.setQuitsWhenLastWindowCloses(false);
    UXWindow* again = openWin(app, (u8*)"Inbox", (i32)40);
    closeBox(again);
    ck(!again.isOpen() && app.isRunning(), "setQuitsWhenLastWindowCloses(false): the last window closes, the app goes on");
    // the Dock icon clicked: the app hears it, and shows its window again
    Watch* wt = new Watch();
    NotificationCenter.shared().addObserver((Object*)wt, &wt.reopen, String.withCString(UXApplicationShouldReopenNotification), (Object*)0);
    ck(ux_ak_test_reopen((i32)0) == (i32)1 && wt.reopens == (i32)1 && !wt.visible, "the Dock icon clicked: the app is told, with no window showing");
    Stdio.printf(gFails == (i32)0 ? "PASS: closing windows (AppKit)\n" : "FAIL: %d check(s)\n", gFails);
    }
