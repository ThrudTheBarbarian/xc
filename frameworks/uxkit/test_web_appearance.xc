// test_web_appearance.xc — UXApplication.isDarkAppearance and UXAppearanceDidChangeNotification on the
// web, under the node rig (run_web_appearance.sh): the page's prefers-color-scheme at start (the run
// script says dark), and its changes as the page pushes them (ring type 29).
#import <Stdio.xc>
#import "UXWebDriver.xc"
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
void push(UXWebDriver* wd, UXApplication* app, i32 dark)
    {
    i32 r[8];
    UXEvent* ev = new UXEvent();
    r[0] = (i32)29;
    r[1] = dark;
    r[2] = (i32)0;
    r[3] = (i32)0;
    wd.decodeRing(&r[(i32)0], ev);
    app.dispatchEvent(ev);
    }
#import "motion_body.xc"
UXWebDriver* gMotionWd;
UXApplication* gMotionApp;
void pushMotion(i32 reduced)
    {
    i32 r[8];
    UXEvent* ev = new UXEvent();
    r[0] = (i32)41;
    r[1] = reduced;
    r[2] = (i32)0;
    r[3] = (i32)0;
    gMotionWd.decodeRing(&r[(i32)0], ev);
    gMotionApp.dispatchEvent(ev);
    }
void webMotionSignal(void)
    {
    pushMotion(gWebMotionKnown ? gWebMotion : ux_web_reduced_motion()); // the page's change event, the setting as it is
    }
void main(void)
    {
    UXWebDriver* wd = new UXWebDriver();
    gDriver = wd;
    i32 sw = (i32)0;
    i32 sh = (i32)0;
    if (!gDriver.boot(&sw, &sh))
        {
        Stdio.printf("FAIL: boot\n");
        return;
        }
    UXApplication* app = new UXApplication();
    app.setDriver((UXViewDriver*)wd);
    gApp = app;
    UXWindow* w = new UXWindow();
    w.open((u8*)"Look", UXGeom.make((i16)40, (i16)40, (i16)200, (i16)100), new UXView());
    app.addWindow(w);
    w.displayAll();
    ck(app.isDarkAppearance(), "the page prefers dark at start: isDarkAppearance says so");
    Watcher* wt = new Watcher();
    NotificationCenter.shared().addObserver((Object*)wt, &wt.changed, String.withCString(UXAppearanceDidChangeNotification), (Object*)0);
    push(wd, app, (i32)0);
    ck(!app.isDarkAppearance() && wt.heard == (i32)1 && !wt.lastDark, "the page turns light: the notification says dark: false");
    push(wd, app, (i32)0);
    ck(wt.heard == (i32)1, "the same again tells no one");
    push(wd, app, (i32)1);
    ck(app.isDarkAppearance() && wt.heard == (i32)2 && wt.lastDark, "dark again");
    // reduce motion: the run script starts the page with prefers-reduced-motion: reduce (UX_TEST_MOTION=1)
    gMotionWd = wd;
    gMotionApp = app;
    gFails = gFails + motionChecks((i32)1, &webMotionSignal);
    MotionWatch* mw = new MotionWatch();
    NotificationCenter.shared().addObserver((Object*)mw, &mw.changed, String.withCString(UXReducedMotionDidChangeNotification), (Object*)0);
    pushMotion((i32)0);
    motionCk(!UXAccessibility.prefersReducedMotion() && mw.heard == (i32)1 && !mw.last, "the page's media query turns motion back on (ring type 41): told, reduced: false");
    gFails = gFails + gMotionFails;
    Stdio.printf(gFails == (i32)0 ? "PASS: the appearance (web)\n" : "FAIL: %d check(s)\n", gFails);
    }
