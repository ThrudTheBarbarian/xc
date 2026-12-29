// web-client.xc — the client tests/ipc/web-node.sh and web-browser.sh run,
// one case per run:
//
//     web-client calls <name>              web-client older <name>
//     web-client events <name>             web-client caller <name>
//     web-client gonecount <name>          web-client limits <name>
//     web-client hash <name> <sha256>      web-client origin <name>
//     web-client refused <name>            web-client otherreq <name>
//     web-client shm <name>                web-client relay <name>
//     web-client badframe <name>           web-client add <name>
//     web-client none <name>               web-client gone <name>
//     web-client idle <name>
//     web-client status <name>
//     web-client install <name> <url> [<sri>]      web-client installonly <name> <url> [<sri>]
//     web-client refuse <name> <url>              web-client crashrestart <name> <url>
//     web-client crashstop <name> <url>
//
// "none" connects requiring nothing of the worker; "gone" closes its
// connection and asks a new one what the worker saw go; "idle" closes it
// and waits 3.5 s for the worker to exit for exitWhenIdle. The last modes
// are IPC.install on the web (tests/ipc/web-browser.sh).
#import "Foundation.xc"
#import "IPC.xc"
#import "RunLoop.xc"
#import "web-calc.xc"

string msg(Error* e)
    {
    return e == nil ? "none" : e.message().cString();
    }

// The connection the events case's blocks use (a block cannot capture a
// local declared after an outer block).
WebCalc* gEventsClient;

void eventsInterrupted(void)
    {
    Stdio.printf("events: interrupted\n");
    gEventsClient.add((i32)2, (i32)3, block void(i32 sum, Error* e) {
        Stdio.printf("events: then add %ld (%s)\n", sum, msg(e));
        RunLoop.main().stop();
    });
    }

i32 main(void)
    {
    String* mode = Process.argument((u32)1);
    String* name = Process.argument((u32)2);
    if (mode.equals(String.withCString("calls")))
        {
        auto c = WebCalc.connect(name, nil);
        auto r1 = c.addWait((i32)2, (i32)40, (u32)0);
        Stdio.printf("add %ld (%s)\n", r1.sum, msg(r1.error));
        auto r2 = c.echoWait(String.withCString("hello"), (u32)0);
        Stdio.printf("echo %s (%s)\n", r2.back == nil ? "-" : r2.back.cString(), msg(r2.error));
        auto r3 = c.echoWait(String.withCString(""), (u32)0);
        Stdio.printf("echo error: %s\n", msg(r3.error));
        WebCalc* cc = c;
        cc.note(String.withCString("a"));
        cc.note(String.withCString("b"));
        auto r4 = c.notesWait((u32)0);
        Stdio.printf("notes %ld\n", r4.n);
        Stdio.printf("peer %ld.%ld\n", c.peerVersionMajor(), c.peerVersionMinor());
        // An asynchronous call's reply runs on the host's event loop once
        // main has returned (wasm32 RunLoop), so it prints last.
        cc.add((i32)20, (i32)22, block void(i32 sum, Error* e) {
            Stdio.printf("async add %ld (%s)\n", sum, msg(e));
        });
        return (i32)0;
        }
    if (mode.equals(String.withCString("older")))
        {
        auto c = WebCalc.connect(name, nil);
        auto r1 = c.notesWait((u32)0);
        auto r2 = c.echoWait(String.withCString("x"), (u32)0);
        auto r3 = c.addWait((i32)5, (i32)6, (u32)0);
        Stdio.printf("older: %s\nolder: %s\nolder: add %ld; peer %ld.%ld\n", msg(r1.error), msg(r2.error), r3.sum,
                     c.peerVersionMajor(), c.peerVersionMinor());
        return (i32)0;
        }
    if (mode.equals(String.withCString("events")))
        {
        // The worker crashes mid-call: the call fails, then onInterrupted;
        // nothing starts it again here, so the next call says so. The
        // event loop runs after main returns, so everything is in blocks.
        auto ec = WebCalc.connect(name, nil);
        gEventsClient = ec;
        IPCConnection* conn = IPC.connection((Object*)ec);
        conn.onInterrupted(block void(void) { eventsInterrupted(); });
        auto r0 = ec.addWait((i32)1, (i32)1, (u32)0);
        Stdio.printf("events: before (%ld)\n", r0.sum);
        ec.crash(block void(bool ok, Error* e) { Stdio.printf("events: crash call: %s\n", msg(e)); });
        return (i32)0;
        }
    if (mode.equals(String.withCString("caller")))
        {
        auto c = WebCalc.connect(name, nil);
        auto r = c.callerWait((u32)0);
        Stdio.printf("caller: the worker sees origin %s, pid %ld, euid %lu (%s)\n",
                     r.origin.cString(), r.pid, r.euid, msg(r.error));
        return (i32)0;
        }
    if (mode.equals(String.withCString("gonecount")))
        {
        // run after a client that made a call and exited
        auto c = WebCalc.connect(name, nil);
        auto r = c.goneWait((u32)0);
        u32 waited = (u32)0;
        while (r.error == nil && r.n < (i32)1 && waited < (u32)10000)
            {
            Thread.sleepMs((u32)100);
            waited = waited + (u32)100;
            r = c.goneWait((u32)0);
            }
        Stdio.printf("gone: the worker saw a client go: %s (%s)\n", r.n >= (i32)1 ? "yes" : "no, not within 10 s", msg(r.error));
        return (i32)0;
        }
    if (mode.equals(String.withCString("limits")))
        {
        auto c = WebCalc.connect(name, nil);
        String* s = new String();
        for (u32 i = (u32)0; i < (u32)2000000; i++)
            s.appendByte((u8)'a' + (u8)(i % (u32)26));
        auto r1 = c.echoWait(s, (u32)0);
        Stdio.printf("limits: worker's %s: %s\n", r1.error != nil && ((IPCError*)(Object*)r1.error).code() == IPCError.tooLarge() ? "tooLarge" : "-", msg(r1.error));
        IPC.connection(c).limits().maxBytes = (u32)1000000;
        auto r2 = c.echoWait(s, (u32)0);
        Stdio.printf("limits: client's: %s\n", msg(r2.error));
        auto r3 = c.addWait((i32)1, (i32)2, (u32)0);
        Stdio.printf("limits: then add %ld (%s)\n", r3.sum, msg(r3.error));
        return (i32)0;
        }
    if (mode.equals(String.withCString("hash")))
        {
        auto c = WebCalc.connect(name, IPCRequirement.executableHash(Process.argument((u32)3)));
        auto r = c.addWait((i32)1, (i32)2, (u32)0);
        Stdio.printf("hash: add %ld (%s)\n", r.sum, msg(r.error));
        return (i32)0;
        }
    if (mode.equals(String.withCString("origin")))
        {
        auto c = WebCalc.connect(name, IPCRequirement.sameOrigin());
        auto r = c.addWait((i32)1, (i32)2, (u32)0);
        Stdio.printf("origin: add %ld (%s)\n", r.sum, msg(r.error));
        return (i32)0;
        }
    if (mode.equals(String.withCString("refused")))
        {
        // the worker requires a script hash this is not
        auto c = WebCalc.connect(name, IPCRequirement.none());
        auto r = c.addWait((i32)1, (i32)2, (u32)0);
        Stdio.printf("refused: %s\n", msg(r.error));
        return (i32)0;
        }
    if (mode.equals(String.withCString("otherreq")))
        {
        // a requirement the web cannot check
        auto c = WebCalc.connect(name, IPCRequirement.none().and(IPCRequirement.team(String.withCString("ABCDE12345"))));
        auto r = c.addWait((i32)1, (i32)2, (u32)0);
        Stdio.printf("otherreq: %s\n", msg(r.error));
        return (i32)0;
        }
    if (mode.equals(String.withCString("shm")))
        {
        // "any" as the fourth argument: connect requiring nothing of the
        // worker (a worker on another origin, tests/ipc/web-browser.sh)
        IPCRequirement* req = Process.argument((u32)3).equals(String.withCString("any"))
                            ? IPCRequirement.none() : (IPCRequirement*)nil;
        auto c = WebCalc.connect(name, req);
        u64 n = (u64)4 * (u64)1048576;
        SharedBuffer* b = SharedBuffer.withLength(n);
        u64 want = (u64)0;
        for (u64 i = (u64)0; i < n; i++)
            {
            b.bytes()[i] = (u8)(i % (u64)251);
            want = want + (u64)(i % (u64)251);
            }
        auto r1 = c.digestWait(b, (u32)0);
        Stdio.printf("shm: sum %s, %lu bytes, read-only in the worker: %s (%s); sender's now %lu bytes\n",
                     r1.sum == want ? "right" : "WRONG", r1.len, r1.readOnly ? "yes" : "no", msg(r1.error), b.length());
        auto r3 = c.makeWait((u64)300000, (u8)5, (u32)0);
        Stdio.printf("shm: reply buffer %lu bytes, ends %u %u, read-only %s (%s)\n", r3.b.length(),
                     (u32)r3.b.bytes()[0], (u32)r3.b.bytes()[r3.b.length() - (u64)1], r3.b.isReadOnly() ? "yes" : "no", msg(r3.error));
        return (i32)0;
        }
    if (mode.equals(String.withCString("relay")))
        {
        // a received read-only buffer forwarded again: the worker's digest
        // reads it whole
        auto c = WebCalc.connect(name, nil);
        auto r1 = c.makeWait((u64)200000, (u8)3, (u32)0);
        SharedBuffer* got = r1.b;
        auto r2 = c.digestWait(got, (u32)0);
        Stdio.printf("relay: %lu bytes of 3s, sum %s, read-only in the worker: %s (%s)\n",
                     r2.len, r2.sum == (u64)200000 * (u64)3 ? "right" : "WRONG", r2.readOnly ? "yes" : "no", msg(r2.error));
        return (i32)0;
        }
    if (mode.equals(String.withCString("badframe")))
        {
        auto c = WebCalc.connect(name, nil);
        auto r = c.addWait((i32)1, (i32)2, (u32)0);
        Stdio.printf("badframe: %s\n", msg(r.error));
        return (i32)0;
        }
    if (mode.equals(String.withCString("add")))
        {
        auto c = WebCalc.connect(name, nil);
        auto r = c.addWait((i32)3, (i32)4, (u32)0);
        Stdio.printf("add %ld (%s)\n", r.sum, msg(r.error));
        return (i32)0;
        }
    if (mode.equals(String.withCString("none")))
        {
        auto c = WebCalc.connect(name, IPCRequirement.none());
        auto r = c.addWait((i32)1, (i32)2, (u32)0);
        Stdio.printf("none: add %ld (%s)\n", r.sum, msg(r.error));
        return (i32)0;
        }
    if (mode.equals(String.withCString("gone")))
        {
        auto c = WebCalc.connect(name, nil);
        auto r = c.addWait((i32)3, (i32)4, (u32)0);
        Stdio.printf("add %ld (%s)\n", r.sum, msg(r.error));
        IPC.connection(c).invalidate();
        auto c2 = WebCalc.connect(name, nil);
        auto g = c2.goneWait((u32)0);
        u32 waited = (u32)0;
        while (g.error == nil && g.n < (i32)1 && waited < (u32)10000)
            {
            Thread.sleepMs((u32)100);
            waited = waited + (u32)100;
            g = c2.goneWait((u32)0);
            }
        Stdio.printf("gone: the worker saw a client go: %s (%s)\n", g.n >= (i32)1 ? "yes" : "no, not within 10 s", msg(g.error));
        return (i32)0;
        }
    if (mode.equals(String.withCString("idle")))
        {
        auto c = WebCalc.connect(name, nil);
        auto r = c.addWait((i32)3, (i32)4, (u32)0);
        Stdio.printf("add %ld (%s)\n", r.sum, msg(r.error));
        IPC.connection(c).invalidate();
        Thread.sleepMs((u32)3500);
        return (i32)0;
        }
    if (mode.equals(String.withCString("status")))
        {
        Stdio.printf("status: %s\n", IPCStatus.name(IPC.status(name)).cString());
        return (i32)0;
        }
    if (mode.equals(String.withCString("install")) || mode.equals(String.withCString("installonly")))
        {
        // "install" <name> <url> [<sri>]: the whole life of an installed
        // worker; "installonly" only installs, and says so (a later page
        // load, or the same one after the script changed, connects to it).
        bool full = mode.equals(String.withCString("install"));
        Stdio.printf("status before: %s\n", IPCStatus.name(IPC.status(name)).cString());
        IPCService* a = IPCService.make(name, Process.argument((u32)3));
        String* sri = Process.argument((u32)4);
        if (sri.byteLength() > (u32)0)
            a.withIntegrity(sri);
        try
            {
            IPC.install(a);
            Stdio.printf("install: ok\n");
            }
        catch (IPCError e)
            {
            Stdio.printf("install: %s\n", msg((Error*)e));
            Stdio.printf("status: %s\n", IPCStatus.name(IPC.status(name)).cString());
            return (i32)0;
            }
        Stdio.printf("status: %s\n", IPCStatus.name(IPC.status(name)).cString());
        if (!full)
            return (i32)0;
        auto c = WebCalc.connect(name, nil);
        auto r = c.addWait((i32)3, (i32)4, (u32)0);
        Stdio.printf("add %ld (%s)\n", r.sum, msg(r.error));
        Stdio.printf("status: %s\n", IPCStatus.name(IPC.status(name)).cString());
        try
            {
            IPC.install(a);                 // again: replaces the record and stops the worker
            Stdio.printf("install again: ok\n");
            }
        catch (IPCError e)
            {
            Stdio.printf("install again: %s\n", msg((Error*)e));
            }
        Stdio.printf("status: %s\n", IPCStatus.name(IPC.status(name)).cString());
        auto c2 = WebCalc.connect(name, nil);
        auto r2 = c2.addWait((i32)5, (i32)6, (u32)0);
        Stdio.printf("then add %ld (%s)\n", r2.sum, msg(r2.error));
        Stdio.printf("status: %s\n", IPCStatus.name(IPC.status(name)).cString());
        try
            {
            IPC.uninstall(name);
            Stdio.printf("uninstall: ok\n");
            }
        catch (IPCError e)
            {
            Stdio.printf("uninstall: %s\n", msg((Error*)e));
            }
        Stdio.printf("status: %s\n", IPCStatus.name(IPC.status(name)).cString());
        auto c3 = WebCalc.connect(name, nil);
        auto r3 = c3.addWait((i32)1, (i32)2, (u32)0);
        Stdio.printf("then add %ld (%s)\n", r3.sum, msg(r3.error));
        return (i32)0;
        }
    if (mode.equals(String.withCString("refuse")))
        {
        // What IPC.install refuses on the web, and why.
        String* url = Process.argument((u32)3);
        IPCService* a1 = IPCService.make(name, url);
        a1.arguments.add((Object*)String.withCString("x"));
        try { IPC.install(a1); Stdio.printf("arguments: ok\n"); }
        catch (IPCError e) { Stdio.printf("arguments: %s\n", msg((Error*)e)); }
        IPCService* a2 = IPCService.make(name, url);
        a2.scope(IPCScope.system());
        try { IPC.install(a2); Stdio.printf("system: ok\n"); }
        catch (IPCError e) { Stdio.printf("system: %s\n", msg((Error*)e)); }
        IPCService* a3 = IPCService.make(name, String.withCString("worker.js.js"));
        try { IPC.install(a3); Stdio.printf("relative: ok\n"); }
        catch (IPCError e) { Stdio.printf("relative: %s\n", msg((Error*)e)); }
        IPCService* a4 = IPCService.make(name, String.withCString("https://other.example/worker.js.js"));
        try { IPC.install(a4); Stdio.printf("other: ok\n"); }
        catch (IPCError e) { Stdio.printf("other: %s\n", msg((Error*)e)); }
        IPCService* a5 = IPCService.make(name, url);
        a5.withIntegrity(String.withCString("md5-abc"));
        try { IPC.install(a5); Stdio.printf("integrity: ok\n"); }
        catch (IPCError e) { Stdio.printf("integrity: %s\n", msg((Error*)e)); }
        Stdio.printf("status: %s\n", IPCStatus.name(IPC.status(name)).cString());
        return (i32)0;
        }
    if (mode.equals(String.withCString("crashrestart")) || mode.equals(String.withCString("crashstop")))
        {
        // A worker that crashes in a call: with restartOnCrash the broker
        // starts it again while the client stays connected; without, it
        // waits for the next connect.
        IPCService* a = IPCService.make(name, Process.argument((u32)3));
        a.restartOnCrash = mode.equals(String.withCString("crashrestart"));
        try { IPC.install(a); }
        catch (IPCError e) { Stdio.printf("install: %s\n", msg((Error*)e)); return (i32)0; }
        auto c = WebCalc.connect(name, nil);
        auto r = c.addWait((i32)3, (i32)4, (u32)0);
        Stdio.printf("add %ld (%s)\n", r.sum, msg(r.error));
        auto rc = c.crashWait((u32)0);
        Stdio.printf("crash call: %s\n", msg(rc.error));
        Thread.sleepMs((u32)400);
        Stdio.printf("status after crash: %s\n", IPCStatus.name(IPC.status(name)).cString());
        try { IPC.uninstall(name); } catch (IPCError e) {}
        return (i32)0;
        }
    Stdio.printf("unknown case\n");
    return (i32)1;
    }
