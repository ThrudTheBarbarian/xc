// test_gtk_appearance.xc — UXApplication.isDarkAppearance and UXAppearanceDidChangeNotification on GTK
// (run_gtk_linux.sh test_gtk_appearance): GtkSettings' prefer-dark set for this process, as a desktop
// sets it, and the change heard through its notify signal.
#import <Stdio.xc>
#import "UXGtkDriver.xc"
#import "UXApplication.xc"
#import "UXWindow.xc"
#import "motion_body.xc"
void ux_gtk_test_set_prefer_dark(i32 on);
void ux_gtk_test_set_animations(i32 on);
i32 ux_gtk_reduced_motion(void);
i32 ux_gtk_appearance_is_dark(void);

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
        Number* d = n.userInfo != (Map*)0 ? (Number* ?)n.userInfo.get(String.withCString((u8*)"dark")) : (Number*)0;
        lastDark = d != (Number*)0 && d.asBool();
        }
    }
void main(void)
    {
    UXGtkDriver* d = new UXGtkDriver();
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
    Stdio.printf("  (the desktop's appearance: %s)\n", app.isDarkAppearance() ? (u8*)"dark" : (u8*)"light");
    bool startDark = app.isDarkAppearance();
    Watcher* wt = new Watcher();
    NotificationCenter.shared().addObserver((Object*)wt, &wt.changed, String.withCString(UXAppearanceDidChangeNotification), (Object*)0);
    if (!startDark)
        {
        ux_gtk_test_set_prefer_dark((i32)1);
        ck(app.isDarkAppearance() && wt.heard == (i32)1 && wt.lastDark, "prefer-dark set: dark, heard through GTK's notify, and the notification says so");
        ux_gtk_test_set_prefer_dark((i32)1);
        ck(wt.heard == (i32)1, "set again: no one told");
        ux_gtk_test_set_prefer_dark((i32)0);
        ck(!app.isDarkAppearance() && wt.heard == (i32)2 && !wt.lastDark, "cleared: light again");
        }
    else
        {
        Stdio.printf("  (the desktop is dark already: the switch is not tested here)\n");
        }
    // the app's own choice: GTK's prefer-dark follows it, and back to the desktop's
    bool sysDark = app.isDarkAppearance();
    app.setAppearance(sysDark ? (i32)1 : (i32)2);
    ck(app.isDarkAppearance() == !sysDark && (sysDark || ux_gtk_appearance_is_dark() != (i32)0), "setAppearance: the app shows the other look, and GTK's own setting follows");
    app.setAppearance((i32)0);
    ck(app.isDarkAppearance() == sysDark && ux_gtk_appearance_is_dark() == (sysDark ? (i32)1 : (i32)0), "setAppearance(0): the desktop's own again");
    // reduce motion: GtkSettings' gtk-enable-animations switched for this process, as a desktop's
    // "Reduce animation" sets it, and the change heard through its notify signal; then put back
    Stdio.printf("-- reduce motion (UXAccessibility.prefersReducedMotion)\n");
    bool sysMotion = UXAccessibility.prefersReducedMotion();
    Stdio.printf("  (the desktop says: %s)\n", sysMotion ? (u8*)"reduce motion" : (u8*)"motion allowed");
    ck(sysMotion == (ux_gtk_reduced_motion() != (i32)0), "the answer is gtk-enable-animations, read straight from GtkSettings");
    MotionWatch* mw = new MotionWatch();
    NotificationCenter.shared().addObserver((Object*)mw, &mw.changed, String.withCString(UXReducedMotionDidChangeNotification), (Object*)0);
    ux_gtk_test_set_animations(sysMotion ? (i32)1 : (i32)0);
    ck(UXAccessibility.prefersReducedMotion() == !sysMotion && mw.heard == (i32)1 && mw.last == !sysMotion,
       "gtk-enable-animations switched: the notify reaches the app, told once with the new answer");
    ux_gtk_test_set_animations(sysMotion ? (i32)0 : (i32)1);
    ck(UXAccessibility.prefersReducedMotion() == sysMotion && mw.heard == (i32)2 && mw.last == sysMotion, "...and back to the desktop's own, told again");
    Stdio.printf(gFails == (i32)0 ? "PASS: the appearance (GTK)\n" : "FAIL: %d check(s)\n", gFails);
    }
