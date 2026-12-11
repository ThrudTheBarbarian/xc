// network_flip.xc — NetworkMonitor on Linux seeing connectivity come and go (run_network_flip.sh,
// inside a network namespace of its own): the first path, with only the loopback, is not satisfied;
// once the script adds an interface with an address and a default route, a satisfied path through
// a wired interface is posted; once it takes them away, an unsatisfied one again.
#import "Foundation.xc"
#import "RunLoop.xc"
#import "NotificationCenter.xc"
#import "NetworkMonitor.xc"
#import "Stdio.xc"

class Listener : Object
    {
    i32 heard;
    i32 wantSatisfied; // 1: stop the loop on a satisfied path, 0: on an unsatisfied one, -1: on any
    bool lastSatisfied;
    u32 lastInterfaces;
    void changed(Notification* n)
        {
        NetworkPath* p = (NetworkPath* ?)n.userInfo.get((Hashable*)String.withCString((u8*)"path"));
        heard = heard + (i32)1;
        lastSatisfied = p.satisfied;
        lastInterfaces = p.interfaces;
        Stdio.printf("  (path %d: satisfied %d, interfaces %u)\n", heard, p.satisfied ? (i32)1 : (i32)0, p.interfaces);
        if (wantSatisfied < (i32)0 || (wantSatisfied == (i32)1) == p.satisfied)
            {
            RunLoop.main().stop();
            }
        }
    }
i32 gFails;
void check(u8* what, bool ok)
    {
    Stdio.printf(ok ? "  ok   %s\n" : "  FAIL %s\n", what);
    if (!ok)
        gFails = gFails + (i32)1;
    }
void waitFor(Listener* l, i32 want, u32 ms)
    {
    l.wantSatisfied = want;
    RunLoop.main().after(ms, block void(void) { RunLoop.main().stop(); });
    RunLoop.main().run();
    }
void main(void)
    {
    Listener* l = new Listener();
    NotificationCenter.shared().addObserver((Object*)l, &l.changed, String.withCString((u8*)NETWORK_PATH_DID_CHANGE), (Object*)0);
    NetworkMonitor.start();
    waitFor(l, (i32)-1, (u32)5000);
    check("only the loopback (up): the first path is not satisfied", l.heard == (i32)1 && !l.lastSatisfied && l.lastInterfaces == (u32)0);
    waitFor(l, (i32)1, (u32)15000); // the script adds an interface, an address and a default route
    check("an interface and a default route added: a satisfied path through a wired interface", l.lastSatisfied && (l.lastInterfaces & (u32)NET_WIRED) != (u32)0);
    waitFor(l, (i32)0, (u32)15000); // the script takes them away
    check("taken away: not satisfied again", !l.lastSatisfied);
    NetworkMonitor.stop();
    Stdio.printf(gFails == (i32)0 ? "PASS: NetworkMonitor sees connectivity come and go\n" : "FAIL: %d\n", gFails);
    }
