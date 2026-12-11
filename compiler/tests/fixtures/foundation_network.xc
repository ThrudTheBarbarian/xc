//xtc-na: xt6502, m68k, xtos, arm9, wasm32, android — no network path to watch there yet (NetworkMonitor)
// foundation_network.xc — NetworkMonitor (#1043): before start the path is unknown and reads as
// satisfied; started, the first path is posted on the main loop as NetworkPathDidChange with the
// path in its userInfo, and current() is that path; a second start posts nothing; after stop
// nothing more is posted.  Which network the host is on is not checked (it is whatever it is),
// only that the path is a coherent one.
#import "Foundation.xc"
#import "RunLoop.xc"
#import "NotificationCenter.xc"
#import "NetworkMonitor.xc"
#import "Stdio.xc"

i32 gFails;
void check(u8* what, bool ok)
    {
    if (ok)
        Stdio.printf("  ok   %s\n", what);
    else
        {
        Stdio.printf("  FAIL %s\n", what);
        gFails = gFails + (i32)1;
        }
    }
class Listener : Object
    {
    i32 heard;
    NetworkPath* path;
    void changed(Notification* n)
        {
        heard = heard + (i32)1;
        path = n.userInfo != (Map*)0 ? (NetworkPath* ?)n.userInfo.get((Hashable*)String.withCString((u8*)"path")) : (NetworkPath*)0;
        RunLoop.main().stop();
        }
    }
void main(void)
    {
    NetworkPath* before = NetworkMonitor.current();
    check("before start: unknown, which reads as satisfied", !before.known && before.satisfied && !NetworkMonitor.isRunning());
    Listener* l = new Listener();
    NotificationCenter.shared().addObserver((Object*)l, &l.changed, String.withCString((u8*)NETWORK_PATH_DID_CHANGE), (Object*)0);
    NetworkMonitor.start();
    NetworkMonitor.start(); // a second start does nothing
    RunLoop.main().after((u32)5000, block void(void) { RunLoop.main().stop(); });
    RunLoop.main().run();
    check("started: the first path is posted on the main loop", l.heard == (i32)1 && l.path != (NetworkPath*)0);
    NetworkPath* now = NetworkMonitor.current();
    check("...with the path in its userInfo, and current() is that path", l.path == now && now.known);
    check("...a coherent path: interfaces only when satisfied, and some when it is",
          now.satisfied ? now.interfaces != (u32)0 : now.interfaces == (u32)0);
    // a second start posted nothing: give the loop a moment, the count stays at one
    RunLoop.main().after((u32)300, block void(void) { RunLoop.main().stop(); });
    RunLoop.main().run();
    check("a second start posts nothing more", l.heard == (i32)1);
    NetworkMonitor.stop();
    check("stopped", !NetworkMonitor.isRunning());
    if (gFails == (i32)0)
        Stdio.printf("PASS: NetworkMonitor\n");
    else
        Stdio.printf("FAIL: %d\n", gFails);
    }
