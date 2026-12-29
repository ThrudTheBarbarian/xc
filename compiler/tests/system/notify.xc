// notify.xc — SystemState's change notification, headlessly, for
// run_system_state.sh (#2113): the platform monitor posts once at start and
// nothing more for an unchanged machine; a source registered with setSource
// reports through report(), and a change posts, an identical report does
// not, idle time growing does not, idle time falling does, and the getters
// answer from the report while the source is on.
#import "Foundation.xc"
#import "RunLoop.xc"
#import "NotificationCenter.xc"
#import "SystemState.xc"
#import "Stdio.xc"

class Listener : Object
    {
    i32 heard;
    void changed(Notification* n)
        {
        heard = heard + (i32)1;
        }
    }

i32 gFails;
void check(u8* what, bool ok)
    {
    Stdio.printf(ok ? "  ok   %s\n" : "  FAIL %s\n", what);
    if (!ok)
        gFails = gFails + (i32)1;
    }

void pump(u32 ms)
    {
    RunLoop.main().after(ms, block void(void) { RunLoop.main().stop(); });
    RunLoop.main().run();
    }

void fakeSource(bool on)
    {
    if (on)
        SystemState.report((i64)10, true, true, true, false, (i32)80, (i64)-1, (i32)0, true);
    }

void main(void)
    {
    Listener* l = new Listener();
    NotificationCenter.shared().addObserver((Object*)l, &l.changed, String.withCString((u8*)SYSTEM_STATE_DID_CHANGE), (Object*)0);
    // The platform monitor: one post at start, and none for an unchanged
    // sample 2 s later (idle time growing is not a change).
    SystemState.start();
    pump(300);
    check("start posts once", l.heard == (i32)1);
    pump(2600);
    check("an unchanged sample posts nothing", l.heard == (i32)1);
    SystemState.stop();
    l.heard = (i32)0;
    // A source.
    SystemState.setSource(&fakeSource);
    SystemState.start();
    pump(300);
    check("a source's first report posts", l.heard == (i32)1);
    SystemState.report((i64)10, true, true, true, false, (i32)80, (i64)-1, (i32)0, false);
    pump(300);
    check("an identical report posts nothing", l.heard == (i32)1);
    SystemState.report((i64)15, true, true, true, false, (i32)80, (i64)-1, (i32)0, false);
    pump(300);
    check("idle time growing posts nothing", l.heard == (i32)1);
    SystemState.report((i64)15, true, true, true, false, (i32)80, (i64)-1, (i32)2, false);
    pump(300);
    check("thermal changing posts", l.heard == (i32)2);
    SystemState.report((i64)0, true, true, true, false, (i32)80, (i64)-1, (i32)2, false);
    pump(300);
    check("idle time falling posts", l.heard == (i32)3);
    check("the getters answer from the source",
          SystemState.idleSeconds() == (i64)0 && SystemState.thermal() == (i32)2 && SystemState.power().percent == (i32)80);
    SystemState.report((i64)0, true, false, true, false, (i32)50, (i64)3600, (i32)2, false);
    pump(300);
    check("power changing posts", l.heard == (i32)4);
    check("power reads the report",
          !SystemState.power().onMains && SystemState.power().percent == (i32)50 && SystemState.power().secondsLeft == (i64)3600);
    SystemState.stop();
    pump(300);
    check("stop stops", l.heard == (i32)4);
    Stdio.printf(gFails == (i32)0 ? "PASS notify\n" : "FAIL notify: %d failed\n", gFails);
    }
