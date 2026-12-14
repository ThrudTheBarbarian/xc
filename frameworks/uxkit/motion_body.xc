// motion_body.xc -- the reduce-motion checks every backend's appearance test runs on its live driver
// (UXAccessibility.prefersReducedMotion, UXReducedMotionDidChangeNotification).  The system's own
// setting is never changed: the platform's answer is compared with one read another way where the
// runner can (expect 0 or 1; -1 none), and the platform's change signal is shown reaching the app by
// forcing the answer underneath (gUXMotionOverride, as a change would) and then sending the signal
// the way the platform does (signal), so the notification must come through the driver's own route.
#import <Stdio.xc>
#import "UXWindow.xc"

i32 gMotionFails;
void motionCk(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gMotionFails = gMotionFails + (i32)1;
        }
    }
class MotionWatch : Object
    {
    i32 heard;
    bool last;
    void changed(Notification* n)
        {
        heard = heard + (i32)1;
        Number* r = n.userInfo != (Map*)0 ? (Number* ?)n.userInfo.get(String.withCString((u8*)"reduced")) : (Number*)0;
        last = r != (Number*)0 && r.asBool();
        }
    }
i32 motionChecks(i32 expect, callback signal void(void))
    {
    gMotionFails = (i32)0;
    Stdio.printf("-- reduce motion (UXAccessibility.prefersReducedMotion)\n");
    bool sys = UXAccessibility.prefersReducedMotion();
    Stdio.printf("  (the platform says: %s)\n", sys ? (u8*)"reduce motion" : (u8*)"motion allowed");
    if (expect >= (i32)0)
        {
        motionCk(sys == (expect != (i32)0), "the platform's answer matches the setting read another way");
        }
    MotionWatch* mw = new MotionWatch();
    NotificationCenter.shared().addObserver((Object*)mw, &mw.changed, String.withCString(UXReducedMotionDidChangeNotification), (Object*)0);
    gUXMotionOverride = sys ? (i32)1 : (i32)2; // underneath, as a change of the setting would leave it
    if (signal)
        {
        signal();
        }
    motionCk(mw.heard == (i32)1 && mw.last == !sys, "the platform's change signal reaches the app: told once, with the new answer");
    gUXMotionOverride = (i32)0;
    if (signal)
        {
        signal();
        }
    motionCk(mw.heard == (i32)2 && mw.last == sys && UXAccessibility.prefersReducedMotion() == sys, "...and back: told again, with the platform's own answer");
    if (signal)
        {
        signal();
        }
    motionCk(mw.heard == (i32)2, "a signal with nothing changed tells no one");
    NotificationCenter.shared().removeObserver((Object*)mw);
    return gMotionFails;
    }
