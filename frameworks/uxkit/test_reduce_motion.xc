// test_reduce_motion.xc -- UXAccessibility.prefersReducedMotion with no platform underneath: the
// override (setReducedMotionOverride) answers in place of the system's, UXReducedMotionDidChange is
// posted once per real change with the new answer in its info, and a driver's uxReducedMotionChanged
// re-asks through the hook UXApplication sets.  Runs headless everywhere (run_reduce_motion.sh).
#import <Stdio.xc>
#import "UXWindow.xc"

i32 gFails;
void ck(bool ok, u8* what)
    {
    Stdio.printf("  %s %s\n", ok ? (u8*)"ok  " : (u8*)"FAIL", what);
    if (!ok)
        {
        gFails = gFails + (i32)1;
        }
    }

class Listener : Object
    {
    i32 count;
    bool last;
    void heard(Notification* n)
        {
        count = count + (i32)1;
        Map* info = n.userInfo;
        Number* r = info != (Map*)0 ? (Number* ?)info.get(String.withCString((u8*)"reduced")) : (Number*)0;
        last = r != (Number*)0 && r.asBool();
        }
    }

i32 main(void)
    {
    Stdio.printf("-- reduce motion (UXAccessibility.prefersReducedMotion)\n");
    Listener* l = new Listener();
    NotificationCenter.shared().addObserver((Object*)l, &l.heard, String.withCString(UXReducedMotionDidChangeNotification), (Object*)0);
    ck(!UXAccessibility.prefersReducedMotion(), "no platform and no override: motion allowed");
    ck(UXAccessibility.reducedMotionOverride() == (i32)0, "...the override starts at the system's");
    UXAccessibility.setReducedMotionOverride((i32)2);
    ck(UXAccessibility.prefersReducedMotion(), "override 2: reduced");
    ck(l.count == (i32)1 && l.last, "...told once, with reduced = true in the info");
    UXAccessibility.setReducedMotionOverride((i32)2);
    ck(l.count == (i32)1, "the same override again: not told again");
    gUXMotionHook = &uxReducedMotionRecheck;
    uxReducedMotionChanged();
    ck(l.count == (i32)1 && UXAccessibility.prefersReducedMotion(), "a driver's change signal with nothing changed: not told");
    UXAccessibility.setReducedMotionOverride((i32)1);
    ck(!UXAccessibility.prefersReducedMotion() && l.count == (i32)2 && !l.last, "override 1: motion allowed, told with reduced = false");
    UXAccessibility.setReducedMotionOverride((i32)0);
    ck(!UXAccessibility.prefersReducedMotion() && l.count == (i32)2, "back to the system's (none here: allowed), unchanged, not told");
    UXAccessibility.setReducedMotionOverride((i32)7);
    ck(UXAccessibility.reducedMotionOverride() == (i32)0, "an unknown override reads as the system's");
    Stdio.printf(gFails == (i32)0 ? (u8*)"PASS: reduce motion\n" : (u8*)"FAIL: reduce motion\n");
    return gFails;
    }
