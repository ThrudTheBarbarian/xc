// test_ios_appearance.xc — UXApplication.isDarkAppearance and UXAppearanceDidChangeNotification on iOS
// (run_ios_appearance.sh): the window's own style is switched (the system's is left alone), and the
// drawing view's traitCollectionDidChange: brings the notification.
#import <Stdio.xc>
#import "UXIosDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "UXPasteboard.xc"
#import "motion_body.xc"
void ux_ios_test_post_motion_change(void);
void iosMotionSignal(void)
    {
    ux_ios_test_post_motion_change();
    }
extern void ux_ios_set_entry(pointer fn);
extern void ux_ios_shell_run(void);
extern void ux_ios_quit(i32 rc);
extern void ux_ios_test_watchdog(i32 ms, i32 rc);
extern void ux_ios_test_call_later(pointer fn, i32 ms);
extern void ux_ios_test_set_appearance(i32 mode);
extern i32 ux_ios_test_window_ground(i32 handle);
extern i32 ux_ios_appearance_is_dark(void);

i32 gFails = 0;
UXWindow* gWin;
void ck(u8* what, bool ok)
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
        Number* d = n.userInfo != (Map*)0 ? (Number* ?)n.userInfo.get(String.withCString((u8*)"dark")) : (Number*)0;
        lastDark = d != (Number*)0 && d.asBool();
        }
    }
Watcher* gW;
void afterSetDark(void);
void afterLight(void)
    {
    ck((u8*)"light: isDarkAppearance is false", !gApp.isDarkAppearance());
    ck((u8*)"...and the notification said dark: false", gW.heard == (i32)2 && !gW.lastDark);
    ck((u8*)"...and the window's ground is light again, while open", ux_ios_test_window_ground(gWin.handle) > (i32)220);
    // the app's own choice (setAppearance): the window's style follows it
    gApp.setAppearance((i32)2);
    ux_ios_test_call_later((pointer)&afterSetDark, (i32)600);
    }
void afterSetDark(void)
    {
    ck((u8*)"setAppearance(2): the app is dark, and so is the window's own style", gApp.isDarkAppearance() && ux_ios_appearance_is_dark() != (i32)0);
    gApp.setAppearance((i32)0);
    ux_ios_test_set_appearance((i32)0);
    // reduce motion: UIAccessibility's setting (never changed here); its notification reaches the app
    gFails = gFails + motionChecks((i32)-1, &iosMotionSignal);
    Stdio.printf(gFails == (i32)0 ? "PASS: the appearance (iOS)\n" : "FAIL: %d\n", gFails);
    ux_ios_quit(gFails == (i32)0 ? (i32)0 : (i32)1);
    }
void afterDark(void)
    {
    ck((u8*)"dark: the trait change brought the notification, with dark: true", gW.heard == (i32)1 && gW.lastDark);
    ck((u8*)"...and isDarkAppearance says so", gApp.isDarkAppearance());
    i32 g = ux_ios_test_window_ground(gWin.handle);
    Stdio.printf("  (the window's ground in dark: %d)\n", g);
    ck((u8*)"a window's ground is dark in dark mode (the system's background)", g >= (i32)0 && g < (i32)40);
    ux_ios_test_set_appearance((i32)1);
    ux_ios_test_call_later((pointer)&afterLight, (i32)600);
    }
void start(void)
    {
    NotificationCenter.shared().addObserver((Object*)gW, &gW.changed, String.withCString(UXAppearanceDidChangeNotification), (Object*)0);
    gApp.isDarkAppearance(); // known as light now, so the switch is a change
    ux_ios_test_set_appearance((i32)2);
    ux_ios_test_call_later((pointer)&afterDark, (i32)600);
    }
void testBody(void)
    {
    ux_ios_test_watchdog((i32)30000, (i32)2);
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    gDriver.boot(&sw, &sh);
    UXApplication* app = new UXApplication();
    app.running = true;
    gApp = app;
    gWin = new UXWindow();
    gWin.open((u8*)"look", UXGeom.make((i32)0, (i32)0, (i32)sw, (i32)sh), new UXView());
    app.addWindow(gWin);
    gWin.displayAll();
    // the clipboard: UIPasteboard's, both ways
    UXPasteboard.general().writeText((u8*)"x9-Bridge-Password");
    // clipboardText is optional on UXViewDriver (#1758): through its bound method.
    callback clipFn u8*(void) = &gDriver.clipboardText;
    u8* back = (u8*)0;
    if (clipFn)
        back = clipFn();
    ck((u8*)"UXPasteboard.general() is UIPasteboard's: the text goes there and comes back",
       back != (u8*)0 && String.withCString(back).equals(String.withCString((u8*)"x9-Bridge-Password")));
    ux_ios_test_set_appearance((i32)1);
    gW = new Watcher();
    Stdio.printf("  (start: %s)\n", app.isDarkAppearance() ? (u8*)"dark" : (u8*)"light");
    ux_ios_test_call_later((pointer)&start, (i32)600);
    }
void main(void)
    {
    gDriver = new UXIosDriver();
    ux_ios_set_entry((pointer)&testBody);
    ux_ios_shell_run();
    }
