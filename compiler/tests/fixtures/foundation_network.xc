//xtc-na: xt6502, m68k, xtos, arm9, android — no network path to watch there without a source (NetworkMonitor)
// foundation_network.xc — NetworkMonitor (#1043): before start the path is unknown and reads as
// satisfied; started, the first path is posted on the main loop as NetworkPathDidChange with the
// path in its userInfo, and current() is that path; a second start posts nothing; after stop
// nothing more is posted.  Which network the host is on is not checked (it is whatever it is),
// only that the path is a coherent one.  The checks run from the loop (the listener, then a timer),
// so the fixture is the same where run() blocks until stop() (native) and where it returns at once
// and the host's event loop runs on (wasm32).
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
    Timer* giveUp;
    void changed(Notification* n)
        {
        heard = heard + (i32)1;
        if (heard > (i32)1)
            {
            return;
            }
        path = n.userInfo != (Map*)0 ? (NetworkPath* ?)n.userInfo.get((Hashable*)String.withCString((u8*)"path")) : (NetworkPath*)0;
        giveUp.cancel();
        check("started: the first path is posted on the main loop", path != (NetworkPath*)0);
        NetworkPath* now = NetworkMonitor.current();
        check("...with the path in its userInfo, and current() is that path", path == now && now.known);
        check("...a coherent path: interfaces only when satisfied, and some when it is",
              now.satisfied ? now.interfaces != (u32)0 : now.interfaces == (u32)0);
        // a second start posted nothing: give the loop a moment, the count stays at one
        Listener* me = self;
        RunLoop.main().after((u32)300, block void(void) { me.finish(); });
        }
    void finish(void)
        {
        check("a second start posts nothing more", heard == (i32)1);
        NetworkMonitor.stop();
        check("stopped", !NetworkMonitor.isRunning());
        if (gFails == (i32)0)
            Stdio.printf("PASS: NetworkMonitor\n");
        else
            Stdio.printf("FAIL: %d\n", gFails);
        RunLoop.main().stop();
        }
    }
Listener* gListener;
void main(void)
    {
    NetworkPath* before = NetworkMonitor.current();
    check("before start: unknown, which reads as satisfied", !before.known && before.satisfied && !NetworkMonitor.isRunning());
    Listener* l = new Listener();
    gListener = l;
    NotificationCenter.shared().addObserver((Object*)l, &l.changed, String.withCString((u8*)NETWORK_PATH_DID_CHANGE), (Object*)0);
    l.giveUp = RunLoop.main().after((u32)5000, block void(void) {
        check("started: the first path is posted on the main loop", false);
        l.finish();
        });
    NetworkMonitor.start();
    NetworkMonitor.start(); // a second start does nothing
    RunLoop.main().run();
    }
