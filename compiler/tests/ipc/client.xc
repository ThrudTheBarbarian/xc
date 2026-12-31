// client.xc — tests/ipc/macos.sh's client, one case per run:
//
//     client install <name> <worker> [args]  client uninstall <name>
//     client sysinstall <name> <worker>      (the system scope)
//     client calls <name>                    client cdhash <name> <hex>
//     client crash <name>                    client major <name>
//     client older <name>                    client raw <name>
//     client shm <name>                      client events <name>
//     client gonecount <name>                client status <name>
//     client limits <name>                   client idle <name>
//     client caller <name>
//     client bundle <dir> <exe> <bundle name> <key file> [previous key file]
//                                            (prints the key's id)
//     client pubworker <name> <key id>       client later <name> <0 | sync dir>
//     client execs <name> <other program>
#import "Foundation.xc"
#import "IPC.xc"
#import "XPC.xc"
#import "calc.xc"
#import "BundleSign.xc"
#import "MonotonicClock.xc"

extern u32 mach_task_self_;
i32 getpid(void);
i32 execv(u8* path, pointer argv);
u32 geteuid(void);
i32 mach_vm_remap(u32 task, u64* target, u64 size, u64 mask, i32 flags, u32 src, u64 addr, i32 copy,
                  i32* cur, i32* max, u32 inherit);

string msg(Error* e)
    {
    return e == nil ? "none" : e.message().cString();
    }

// Public facts about a buffer, read where the sema sees a plain one.
u32 bufSecretC(SharedBuffer* b)
    {
    return SharedBuffer._isSecret(b) ? (u32)1 : (u32)0;
    }
u32 bufReadOnlyC(SharedBuffer* b)
    {
    return b.isReadOnly() ? (u32)1 : (u32)0;
    }
u64 bufLenC(SharedBuffer* b)
    {
    return b.length();
    }
u8* bufBytesC(SharedBuffer* b)
    {
    return b.bytes();
    }

i32 main(void)
    {
    String* mode = Process.argument((u32)1);
    String* name = Process.argument((u32)2);
    if (mode.equals(String.withCString("install")))
        {
        IPCService* a = IPCService.make(name, Process.argument((u32)3));
        a.arguments.add((Object*)name);
        for (u32 k = (u32)4; k < Process.argumentCount(); k++)
            a.arguments.add((Object*)Process.argument(k));
        try
            {
            IPC.install(a);
            Stdio.printf("installed\n");
            }
        catch (IPCError e)
            {
            Stdio.printf("install: %s\n", msg((Error*)e));
            return (i32)1;
            }
        return (i32)0;
        }
    if (mode.equals(String.withCString("sysinstall")))
        {
        IPCService* a = IPCService.make(name, Process.argument((u32)3)).scope(IPCScope.system());
        a.arguments.add((Object*)name);
        try
            {
            IPC.install(a);
            Stdio.printf("installed\n");
            }
        catch (IPCError e)
            {
            Stdio.printf("install: %s\n", msg((Error*)e));
            return (i32)1;
            }
        return (i32)0;
        }
    if (mode.equals(String.withCString("uninstall")))
        {
        try
            {
            IPC.uninstall(name);
            Stdio.printf("uninstalled\n");
            }
        catch (IPCError e)
            {
            Stdio.printf("uninstall: %s\n", msg((Error*)e));
            return (i32)1;
            }
        return (i32)0;
        }
    if (mode.equals(String.withCString("status")))
        {
        Stdio.printf("status %s\n", IPCStatus.name(IPC.status(name)).cString());
        return (i32)0;
        }
    if (mode.equals(String.withCString("bundle")))
        {
        Data* seed = BundleSign.publisherKey(Process.argument((u32)5));
        Data* prev = Process.argumentCount() > (u32)6 ? BundleSign.publisherKey(Process.argument((u32)6)) : (Data*)0;
        String* err = BundleSign.makeWith(name, Process.argument((u32)4), String.withCString("1.0"), String.withCString("macos-arm64"),
                                          Process.argument((u32)3), (String*)0, seed, String.withCString("Test"),
                                          String.withCString("example.org"), (Map*)0, (Map*)0, (Map*)0, (Map*)0, prev,
                                          (Array*)0, BundleSign.objectAbi(), (String*)0, (String*)0, (String*)0);
        if (err != (String*)0)
            {
            Stdio.printf("bundle: %s\n", err.cString());
            return (i32)1;
            }
        Stdio.printf("%s\n", Sha256.hex(Ed25519.publicKey(seed.bytes()).bytes(), (u32)32).cString());
        return (i32)0;
        }
    if (mode.equals(String.withCString("pubworker")))
        {
        auto c = Calc.connect(name, IPCRequirement.publisher(Process.argument((u32)3)));
        auto r = c.addWait((i32)4, (i32)5, (u32)0);
        Stdio.printf("pubworker: add %ld (%s)\n", r.sum, msg(r.error));
        return (i32)0;
        }
    if (mode.equals(String.withCString("later")))
        {
        // `later <name> <dir>`: say it is running (<dir>/ready), then wait
        // for <dir>/go, up to 60 s; `later <name> 0` connects at once
        String* dir = Process.argument((u32)3);
        if (dir.hasPrefix(String.withCString("/")))
            {
            Files.writeText(String.withFormat("%s/ready", dir.cString()), String.withCString("1\n"));
            String* go = String.withFormat("%s/go", dir.cString());
            u32 waited = (u32)0;
            while (!Files.exists(go) && waited < (u32)60000)
                {
                Thread.sleepMs((u32)100);
                waited = waited + (u32)100;
                }
            if (!Files.exists(go))
                {
                Stdio.printf("later: %s never appeared\n", go.cString());
                return (i32)1;
                }
            }
        auto c = Calc.connect(name, nil);
        auto r = c.addWait((i32)1, (i32)1, (u32)0);
        Stdio.printf("later: add %ld (%s)\n", r.sum, msg(r.error));
        return (i32)0;
        }
    if (mode.equals(String.withCString("execs")))
        {
        auto c = Calc.connect(name, nil);
        auto r = c.addWait((i32)2, (i32)2, (u32)0);
        Stdio.printf("execs: before, add %ld (%s)\n", r.sum, msg(r.error));
        String* other = Process.argument((u32)3);
        // the same process becomes `other`, which then connects afresh
        pointer[5] av;
        av[0] = (pointer)other.cString();
        av[1] = (pointer)"later";
        av[2] = (pointer)name.cString();
        av[3] = (pointer)"0";
        av[4] = (pointer)0;
        execv(other.cString(), (pointer)&av[0]);
        Stdio.printf("execs: exec failed\n");
        return (i32)1;
        }
    if (mode.equals(String.withCString("caller")))
        {
        auto c = Calc.connect(name, nil);
        auto r = c.callerWait((u32)0);
        Stdio.printf("caller: the worker sees this process: %s, this user: %s (%s)\n",
                     r.pid == getpid() ? "yes" : "no", r.euid == geteuid() ? "yes" : "no", msg(r.error));
        return (i32)0;
        }
    if (mode.equals(String.withCString("idle")))
        {
        auto c = Calc.connect(name, nil);
        auto p1 = c.pidWait((u32)0);
        Thread.sleepMs((u32)3500);
        auto p2 = c.pidWait((u32)0);
        Stdio.printf("idle: kept while a client is connected: %s (%s)\n", p1.pid == p2.pid ? "yes" : "no", msg(p2.error));
        // Wall time from here: invalidate may take a moment under load, and
        // sleep plus status calls can stretch, so the loop's count of sleeps
        // is not the time the worker had to be idle. The limit is 2 s; wait
        // for the worker to go, up to 30 s.
        i64 t0 = MonotonicClock.monotonicNanos();
        IPC.connection(c).invalidate();
        i32 st = IPC.status(name);
        while (st == IPCStatus.running())
            {
            if ((MonotonicClock.monotonicNanos() - t0) / (i64)1000000 >= (i64)30000)
                break;
            Thread.sleepMs((u32)250);
            st = IPC.status(name);
            }
        u32 elapsed = (u32)((MonotonicClock.monotonicNanos() - t0) / (i64)1000000);
        if (st == IPCStatus.running())
            Stdio.printf("idle: after the client left: still running after 30 s (pid %d)\n", p1.pid);
        else if (elapsed < (u32)1500)
            Stdio.printf("idle: after the client left: %s too soon, after %u ms\n", IPCStatus.name(st).cString(), elapsed);
        else
            Stdio.printf("idle: after the client left: %s\n", IPCStatus.name(st).cString());
        auto c2 = Calc.connect(name, nil);
        auto p3 = c2.pidWait((u32)0);
        Stdio.printf("idle: started again: %s (%s)\n", p3.pid != p1.pid && p3.pid > (i32)0 ? "yes" : "no", msg(p3.error));
        return (i32)0;
        }
    if (mode.equals(String.withCString("limits")))
        {
        auto c = Calc.connect(name, nil);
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
    if (mode.equals(String.withCString("calls")))
        {
        // the default requirement: this client is signed ad hoc, so it is
        // the worker's code directory hash that IPC.install recorded
        auto c = Calc.connect(name, nil);
        auto r1 = c.addWait((i32)2, (i32)40, (u32)0);
        Stdio.printf("add %ld (%s)\n", r1.sum, msg(r1.error));
        auto r2 = c.echoWait(String.withCString("hello"), (u32)0);
        Stdio.printf("echo %s (%s)\n", r2.back == nil ? "-" : r2.back.cString(), msg(r2.error));
        auto r3 = c.echoWait(String.withCString(""), (u32)0);
        Stdio.printf("echo error: %s\n", msg(r3.error));
        Calc* cc = c;
        cc.note(String.withCString("a"));
        cc.note(String.withCString("b"));
        auto r4 = c.notesWait((u32)0);
        Stdio.printf("notes %ld\n", r4.n);
        cc.add((i32)20, (i32)22, block void(i32 sum, Error* e) {
            Stdio.printf("async add %ld (%s)\n", sum, msg(e));
            RunLoop.main().stop();
        });
        RunLoop.main().run();
        Stdio.printf("peer %ld.%ld\n", c.peerVersionMajor(), c.peerVersionMinor());
        return (i32)0;
        }
    if (mode.equals(String.withCString("cdhash")))
        {
        auto c = Calc.connect(name, IPCRequirement.cdhash(Process.argument((u32)3)));
        auto r = c.addWait((i32)1, (i32)2, (u32)0);
        Stdio.printf("cdhash: add %ld (%s)\n", r.sum, msg(r.error));
        return (i32)0;
        }
    if (mode.equals(String.withCString("crash")))
        {
        auto c = Calc.connect(name, nil);
        auto p1 = c.pidWait((u32)0);
        auto r1 = c.crashWait((u32)0);
        Stdio.printf("crash: %s\n", msg(r1.error));
        // launchd starts the worker again for the next message
        auto r2 = c.addWait((i32)3, (i32)4, (u32)0);
        auto p2 = c.pidWait((u32)0);
        Stdio.printf("after: add %ld (%s), new process %s\n", r2.sum, msg(r2.error), p1.pid != p2.pid ? "yes" : "no");
        return (i32)0;
        }
    if (mode.equals(String.withCString("major")))
        {
        IPCInterface* i = Calc.ipc();
        i.major = (u32)2;
        Calc* c = (Calc*)IPC.connect(name, i, nil);
        auto r = ((_XtIPC_Calc_Proxy*)c).addWait((i32)1, (i32)1, (u32)0);
        Stdio.printf("major: %s\n", msg(r.error));
        return (i32)0;
        }
    if (mode.equals(String.withCString("older")))
        {
        // this client is newer than the "old" worker
        auto c = Calc.connect(name, nil);
        auto r1 = c.notesWait((u32)0);
        auto r2 = c.echoWait(String.withCString("x"), (u32)0);
        auto r3 = c.addWait((i32)5, (i32)6, (u32)0);
        Stdio.printf("older: %s\nolder: %s\nolder: add %ld; peer %ld.%ld\n", msg(r1.error), msg(r2.error), r3.sum,
                     c.peerVersionMajor(), c.peerVersionMinor());
        return (i32)0;
        }
    if (mode.equals(String.withCString("shm")))
        {
        auto c = Calc.connect(name, nil);
        // a large buffer to the worker; the sender's is empty after
        u64 n = (u64)64 * (u64)1048576;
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
        // a sender that kept a writable alias of the region before sending
        // it, and writes through it after: the worker's copy does not change
        u64 m = (u64)1048576;
        SharedBuffer* h = SharedBuffer.withLength(m);
        h.bytes()[0] = (u8)1;
        h.bytes()[m - (u64)1] = (u8)1;
        u64 alias = (u64)0;
        i32 cur = (i32)0;
        i32 max = (i32)0;
        i32 kr = mach_vm_remap(mach_task_self_, &alias, m, (u64)0, (i32)1, mach_task_self_, (u64)(pointer)h.bytes(), (i32)0,
                               &cur, &max, (u32)2);
        auto r2 = c.keepWait(h, (u32)0);
        u8* a = (u8*)(pointer)alias;
        a[0] = (u8)2;
        a[m - (u64)1] = (u8)2;
        auto p1 = c.peekWait((u64)0, (u32)0);
        auto p2 = c.peekWait(m - (u64)1, (u32)0);
        Stdio.printf("shm: alias %s; kept %lu bytes; after the sender wrote through it the worker sees %u and %u\n",
                     kr == (i32)0 ? "made" : "refused", r2.len, p1.v, p2.v);
        // a buffer in the reply
        auto r3 = c.makeWait((u64)300000, (u8)5, (u32)0);
        Stdio.printf("shm: reply buffer %lu bytes, ends %u %u, read-only %s (%s)\n", r3.b.length(),
                     (u32)r3.b.bytes()[0], (u32)r3.b.bytes()[r3.b.length() - (u64)1], r3.b.isReadOnly() ? "yes" : "no", msg(r3.error));
        return (i32)0;
        }
    if (mode.equals(String.withCString("seal")))
        {
        auto c = Calc.connect(name, nil);
        u8 raw[4] = { 0x1B, 0x18, 0x19, 0x7B };   // "ABC!" xor 0x5A
        secret: SharedBuffer* sb = SharedBuffer.withLength((u64)4);
        u8* p = bufBytesC(sb);
        for (u32 i = (u32)0; i < (u32)4; i++)
            p[i] = raw[i];
        auto r = c.sealWait(sb, (u32)0);
        Stdio.printf("seal: worker's argument secret %u, read-only %u; reply secret %u, read-only %u (%s)\n",
                     r.wasSecret, r.wasReadOnly, SharedBuffer._isSecret(r.out) ? 1 : 0, bufReadOnlyC(r.out) ? 1 : 0,
                     msg(r.error));
        u64 n = bufLenC(r.out);
        u8* q = bufBytesC(r.out);
        bool ok = n == (u64)4;
        for (u64 i = (u64)0; i < n && i < (u64)4; i++)
            if ((u8)(q[i] ^ (u8)0x5A) != raw[i])
                ok = false;
        Stdio.printf("seal: reply %lu bytes, plaintext %s\n", n, ok ? "ABC!" : "wrong");
        Stdio.printf("seal: sender's now %lu bytes, bytes %s\n", bufLenC(sb),
                     bufBytesC(sb) == (u8*)0 ? "null" : "kept");
        SharedBuffer* cp = r.out.copy();
        Stdio.printf("seal: copy secret %u, writable %u\n", SharedBuffer._isSecret(cp) ? 1 : 0,
                     bufReadOnlyC(cp) ? 0 : 1);
        SharedBuffer* pl = SharedBuffer.withLength((u64)3);
        bufBytesC(pl)[0] = (u8)'b';
        bufBytesC(pl)[1] = (u8)'o';
        bufBytesC(pl)[2] = (u8)'x';
        auto rp = c.plainbufWait(pl, (u32)0);
        Stdio.printf("seal: plain parameter stays plain: worker secret %u, sender's now %lu bytes, bytes %s (%s)\n",
                     rp.wasSecret, bufLenC(pl), bufBytesC(pl) == (u8*)0 ? "null" : "kept", msg(rp.error));
        return (i32)0;
        }
    if (mode.equals(String.withCString("sealsig")))
        {
        auto c = Calc.connect(name, nil);
        SharedBuffer* b = SharedBuffer.withLength((u64)1);
        auto r = c.sealWait(b, (u32)0);
        Stdio.printf("sealsig: %s\n", msg(r.error));
        return (i32)0;
        }
    if (mode.equals(String.withCString("lock")))
        {
        auto c = Calc.connect(name, nil);
        secret: SharedBuffer* sb = SharedBuffer.withLength((u64)2097152);
        auto r = c.holdWait(sb, (u32)0);
        Stdio.printf("lock: held %lu (%s)\n", r.len, msg(r.error));
        for (u32 i = (u32)0; i < (u32)20; i++)
            Thread.sleepMs((u32)100);
        auto r2 = c.releaseWait((u32)0);
        Stdio.printf("lock: released %lu (%s)\n", r2.len, msg(r2.error));
        return (i32)0;
        }
    if (mode.equals(String.withCString("gonecount")))
        {
        // run after a client that made a call and exited; the worker hears
        // of that in its own time, so ask until it has, up to 30 s
        auto c = Calc.connect(name, nil);
        auto r = c.goneWait((u32)0);
        u32 waited = (u32)0;
        while (r.error == nil && r.n < (i32)1 && waited < (u32)30000)
            {
            Thread.sleepMs((u32)250);
            waited = waited + (u32)250;
            r = c.goneWait((u32)0);
            }
        Stdio.printf("gone: the worker saw a client go: %s (%s)\n", r.n >= (i32)1 ? "yes" : "no, not within 30 s", msg(r.error));
        return (i32)0;
        }
    if (mode.equals(String.withCString("events")))
        {
        auto c = Calc.connect(name, nil);
        IPCConnection* conn = IPC.connection((Object*)c);
        conn.onInterrupted(block void(void) {
            Stdio.printf("events: interrupted\n");
            RunLoop.main().stop();
        });
        auto r0 = c.addWait((i32)1, (i32)1, (u32)0);
        Calc* cc = c;
        cc.crash(block void(bool ok, Error* e) { Stdio.printf("events: crash call: %s\n", msg(e)); });
        RunLoop.main().after((u32)30000, block void(void) {
            Stdio.printf("events: no onInterrupted within 30 s\n");
            RunLoop.main().stop();
        });
        RunLoop.main().run();
        auto r1 = c.addWait((i32)2, (i32)3, (u32)0);
        Stdio.printf("events: then add %d (%s)\n", r1.sum, msg(r1.error));
        return (i32)0;
        }
    if (mode.equals(String.withCString("raw")))
        {
        // a message that is not an IPC message, straight through XPC
        pointer x = xpc_connection_create_mach_service(name.cString(), (pointer)0, (u64)0);
        xpc_connection_set_event_handler(x, block void(pointer e) { });
        xpc_connection_resume(x);
        pointer m = xpc_dictionary_create((u8**)0, (pointer)0, (u64)0);
        xpc_dictionary_set_data(m, "x", (pointer)"garbage", (u64)7);
        pointer r = xpc_connection_send_message_with_reply_sync(x, m);
        u64 n = (u64)0;
        u8* b = (u8*)xpc_dictionary_get_data(r, "x", &n);
        IPCError* why = nil;
        IPCMessage* im = IPCMessage.decode(b, n, (u32)0, &why);
        if (im != nil && im.kind == IPCMessage.error())
            Stdio.printf("raw: %s\n", msg((Error*)_ipc_errorFrom(im.payload)));
        else
            Stdio.printf("raw: no error reply\n");
        // and the worker still answers properly framed calls
        auto c = Calc.connect(name, nil);
        auto r2 = c.addWait((i32)8, (i32)9, (u32)0);
        Stdio.printf("raw: then add %ld (%s)\n", r2.sum, msg(r2.error));
        return (i32)0;
        }
    if (mode.equals(String.withCString("none")))
        {
        auto c = Calc.connect(name, nil);
        auto r = c.addWait((i32)1, (i32)1, (u32)0);
        Stdio.printf("none: %s\n", msg(r.error));
        auto c2 = Calc.connect(name, IPCRequirement.none());
        auto r2 = c2.addWait((i32)1, (i32)1, (u32)0);
        Stdio.printf("none: %s\n", msg(r2.error));
        return (i32)0;
        }
    Stdio.printf("client: no mode '%s'\n", mode.cString());
    return (i32)2;
    }
