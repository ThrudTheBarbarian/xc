//xtc-na: xt6502, m68k, wasm32, arm9 — the in-process transport needs threads and a monotonic clock (RunLoop)
// ipc_events.xc — connection events through the in-process transport
// (private:docs/Design/ipc.md §9).
//
//   E1  the worker's onClientGone runs when a client's connection closes,
//       after that client's calls, with a client in this process (pid 0)
//   E2  each connection is a client of its own (distinct ids)
//   E3  onInvalidated runs on the main run loop; a call afterwards fails
//   E4  IPC.currentPeer in a call is the calling client: the same for one
//       connection's calls, another for another connection, the one
//       onClientGone later names; null outside a call
#import "Foundation.xc"
#import "IPC.xc"

protocol Ping :version(1.0) :ipc
    {
    void ping(i32 n, block reply void(i32 back, Error* e));
    }

i32 gPings;
i32 gPingsAtGone;
i32 gPid;
Array* gIds;
Sem* gGone;
u64 gPeer;

class PingImpl <Ping>
    {
    void ping(i32 n, block reply void(i32 back, Error* e))
        {
        gPings = gPings + (i32)1;
        IPCClient* c = IPC.currentPeer();
        gPeer = c == nil ? (u64)0 : c.id();
        reply(n + (i32)1, nil);
        }
    }

string msg(Error* e)
    {
    return e == nil ? "none" : e.message().cString();
    }

i32 main(void)
    {
    String* name = String.withCString("org.example.ping");
    gIds = new Array();
    gGone = Sem.withCount((i32)0);
    Ping.serve(name, new PingImpl(), nil);
    IPC.onClientGone(name, block void(IPCClient* c) {
        gPingsAtGone = gPings;
        gPid = c.pid();
        gIds.add((Object*)Number.withU64(c.id()));
        gGone.post();
    });

    // E1
    auto a = Ping.connect(name, nil);
    Ping* ap = a;
    ap.ping((i32)1, block void(i32 back, Error* e) { });
    ap.ping((i32)2, block void(i32 back, Error* e) { });
    IPC.connection((Object*)a).invalidate();
    gGone.wait();
    Stdio.printf("E1 gone: pid %d, after %d pings\n", gPid, gPingsAtGone);

    // E2, E3
    auto b = Ping.connect(name, nil);
    IPCConnection* bc = IPC.connection((Object*)b);
    bc.onInvalidated(block void(void) { Stdio.printf("E3 invalidated\n"); });
    auto r = b.pingWait((i32)41, (u32)0);
    Stdio.printf("E3 before: %d (%s)\n", r.back, msg(r.error));
    bc.invalidate();
    gGone.wait();
    Stdio.printf("E2 another client: %s\n",
                 ((Number*)gIds.get((u32)0)).asU64() != ((Number*)gIds.get((u32)1)).asU64() ? "yes" : "no");
    RunLoop.main().post(block void(void) { RunLoop.main().stop(); });
    RunLoop.main().run();
    auto r2 = b.pingWait((i32)1, (u32)0);
    Stdio.printf("E3 after: %s\n", msg(r2.error));

    // E4
    auto c = Ping.connect(name, nil);
    auto d = Ping.connect(name, nil);
    c.pingWait((i32)1, (u32)0);
    u64 c1 = gPeer;
    d.pingWait((i32)1, (u32)0);
    u64 d1 = gPeer;
    c.pingWait((i32)1, (u32)0);
    u64 c2 = gPeer;
    IPC.connection((Object*)c).invalidate();
    gGone.wait();
    u64 goneId = ((Number*)gIds.get((u32)2)).asU64();
    Stdio.printf("E4 peer set: %s, same connection same peer: %s, another connection another: %s, onClientGone's: %s, outside a call: %s\n",
                 c1 != (u64)0 ? "yes" : "no", c1 == c2 ? "yes" : "no", c1 != d1 ? "yes" : "no",
                 goneId == c1 ? "yes" : "no", IPC.currentPeer() == nil ? "null" : "set");
    return (i32)0;
    }
