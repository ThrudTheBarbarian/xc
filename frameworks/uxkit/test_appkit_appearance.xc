// test_appkit_appearance.xc — UXApplication.isDarkAppearance and UXAppearanceDidChangeNotification on
// AppKit (run_appkit_appearance.sh).  The test switches only its own app's appearance (NSApp.appearance),
// never the system's.
#import <Stdio.xc>
#import "UXAppKitDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
void ux_ak_set_capture(i32 on);
void ux_ak_test_set_appearance(i32 mode);

i32 gFails = 0;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + 1;
        }
    }
class Watcher : Object
    {
    i32 heard;
    bool lastDark;
    void changed(Notification* n)
        {
        heard = heard + (i32)1;
        Map* info = n.userInfo;
        Number* d = info != (Map*)0 ? (Number* ?)info.get(String.withCString((u8*)"dark")) : (Number*)0;
        lastDark = d != (Number*)0 && d.asBool();
        }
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
    UXWindow* w = new UXWindow();
    w.open((u8*)"Look", UXGeom.make((i16)40, (i16)40, (i16)200, (i16)100), new UXView());
    app.addWindow(w);
    w.displayAll();
    Watcher* wt = new Watcher();
    NotificationCenter.shared().addObserver((Object*)wt, &wt.changed, String.withCString(UXAppearanceDidChangeNotification), (Object*)0);
    Stdio.printf("  (the system's appearance: %s)\n", app.isDarkAppearance() ? (u8*)"dark" : (u8*)"light");
    ux_ak_test_set_appearance((i32)2);
    ck(app.isDarkAppearance(), "dark: isDarkAppearance says so");
    ck(wt.heard >= (i32)1 && wt.lastDark, "...and the notification came, with dark: true");
    i32 before = wt.heard;
    ux_ak_test_set_appearance((i32)2);
    ck(wt.heard == before, "setting the same appearance again tells no one");
    ux_ak_test_set_appearance((i32)1);
    ck(!app.isDarkAppearance() && wt.heard == before + (i32)1 && !wt.lastDark, "light: isDarkAppearance is false, and the notification says dark: false");
    ux_ak_test_set_appearance((i32)0);
    Stdio.printf(gFails == (i32)0 ? "PASS: the appearance (AppKit)\n" : "FAIL: %d check(s)\n", gFails);
    }
