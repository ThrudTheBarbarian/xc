// windows-client.xc — tests/ipc/windows.sh's client, one case per run, as
// linux-client.xc is linux.sh's:
//
//     windows-client calls <name>            windows-client older <name>
//     windows-client events <name>           windows-client caller <name>
//     windows-client gonecount <name>        windows-client limits <name>
//     windows-client hash <name> <sha256>    windows-client at <name> <path>
//     windows-client refused <name>          windows-client none <name>
//     windows-client signed <name> <subject> windows-client status <name>
//     windows-client shm <name>
//     windows-client signerof <path> <subject> <certificate sha256>
#import "Foundation.xc"
#import "IPC.xc"
#import "calc.xc"

u32 GetCurrentProcessId(void);

string msg(Error* e)
    {
    return e == nil ? "none" : e.message().cString();
    }

// Public facts about a buffer, read where the sema sees a plain one.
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
    if (mode.equals(String.withCString("calls")))
        {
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
    if (mode.equals(String.withCString("events")))
        {
        // The worker crashes mid-call: the call fails, then onInterrupted.
        // Nothing starts it again here, so the next call says so.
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
        Stdio.printf("events: then add (%s)\n", msg(r1.error));
        return (i32)0;
        }
    if (mode.equals(String.withCString("caller")))
        {
        // The worker is this user's (sameUser, asked for), and sees this
        // process.
        auto c = Calc.connect(name, IPCRequirement.sameUser());
        auto r = c.callerWait((u32)0);
        Stdio.printf("caller: the worker sees this process: %s (%s)\n",
                     r.pid == (i32)GetCurrentProcessId() ? "yes" : "no", msg(r.error));
        return (i32)0;
        }
    if (mode.equals(String.withCString("gonecount")))
        {
        // run after a client that made a call and exited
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
    if (mode.equals(String.withCString("hash")))
        {
        auto c = Calc.connect(name, IPCRequirement.executableHash(Process.argument((u32)3)));
        auto r = c.addWait((i32)1, (i32)2, (u32)0);
        Stdio.printf("hash: add %ld (%s)\n", r.sum, msg(r.error));
        return (i32)0;
        }
    if (mode.equals(String.withCString("at")))
        {
        auto c = Calc.connect(name, IPCRequirement.installedAt(Process.argument((u32)3)));
        auto r = c.addWait((i32)1, (i32)2, (u32)0);
        Stdio.printf("at: add %ld (%s)\n", r.sum, msg(r.error));
        return (i32)0;
        }
    if (mode.equals(String.withCString("refused")))
        {
        // the worker requires an executable this is not
        auto c = Calc.connect(name, IPCRequirement.none());
        auto r = c.addWait((i32)1, (i32)2, (u32)0);
        Stdio.printf("refused: %s\n", msg(r.error));
        return (i32)0;
        }
    if (mode.equals(String.withCString("none")))
        {
        auto c = Calc.connect(name, IPCRequirement.none().and(IPCRequirement.team(String.withCString("ABCDE12345"))));
        auto r = c.addWait((i32)1, (i32)2, (u32)0);
        Stdio.printf("none: %s\n", msg(r.error));
        return (i32)0;
        }
    if (mode.equals(String.withCString("install")))
        {
        IPCService* a = IPCService.make(name, Process.argument((u32)3));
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
            }
        return (i32)0;
        }
    // W17: sysinstall NAME EXE CLIENTS ACCOUNT ARGS...: a system worker,
    // CLIENTS admins, users or unsaid; ACCOUNT own or system
    if (mode.equals(String.withCString("sysinstall")))
        {
        IPCService* a = IPCService.make(name, Process.argument((u32)3)).scope(IPCScope.system());
        String* who = Process.argument((u32)4);
        if (who.equals(String.withCString("admins")))
            a.clients(IPCRequirement.administrators());
        if (who.equals(String.withCString("users")))
            a.clients(IPCRequirement.interactiveUsers());
        if (Process.argument((u32)5).equals(String.withCString("system")))
            a.runAsLocalSystem();
        a.restartOnCrash = true;
        for (u32 k = (u32)6; k < Process.argumentCount(); k++)
            a.arguments.add((Object*)Process.argument(k));
        try
            {
            IPC.install(a);
            Stdio.printf("installed\n");
            }
        catch (IPCError e)
            {
            Stdio.printf("install: %s\n", msg((Error*)e));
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
            }
        return (i32)0;
        }
    // W18: a secret SharedBuffer each way (#1605), as linux.sh's L15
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
    if (mode.equals(String.withCString("status")))
        {
        Stdio.printf("status %s\n", IPCStatus.name(IPC.status(name)).cString());
        return (i32)0;
        }
    if (mode.equals(String.withCString("pid")))
        {
        auto c = Calc.connect(name, nil);
        auto r = c.pidWait((u32)0);
        Stdio.printf("%d %s\n", r.pid, msg(r.error));
        return (i32)0;
        }
    if (mode.equals(String.withCString("restarted")))
        {
        // systemd starts the worker again for the call after a crash
        auto c = Calc.connect(name, nil);
        auto p1 = c.pidWait((u32)0);
        auto r1 = c.crashWait((u32)0);
        Stdio.printf("crash: %s\n", msg(r1.error));
        auto r2 = c.addWait((i32)3, (i32)4, (u32)0);
        auto p2 = c.pidWait((u32)0);
        Stdio.printf("after: add %ld (%s), new process %s\n", r2.sum, msg(r2.error), p1.pid != p2.pid ? "yes" : "no");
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
        // a buffer in the reply
        auto r3 = c.makeWait((u64)300000, (u8)5, (u32)0);
        Stdio.printf("shm: reply buffer %lu bytes, ends %u %u, read-only %s (%s)\n", r3.b.length(),
                     (u32)r3.b.bytes()[0], (u32)r3.b.bytes()[r3.b.length() - (u64)1], r3.b.isReadOnly() ? "yes" : "no", msg(r3.error));
        // a buffer that came in, sent on: copied into a section of its own
        // (a received one may not be given away), and arrives whole
        auto r4 = c.keepWait(r3.b, (u32)0);
        auto q1 = c.peekWait((u64)0, (u32)0);
        Stdio.printf("shm: a received buffer sent on: kept %lu bytes, first %u (%s)\n", r4.len, q1.v, msg(r4.error));
        return (i32)0;
        }
    if (mode.equals(String.withCString("signed")))
        {
        auto c = Calc.connect(name, IPCRequirement.authenticode(Process.argument((u32)3)));
        auto r = c.addWait((i32)1, (i32)2, (u32)0);
        Stdio.printf("signed: add %ld (%s)\n", r.sum, msg(r.error));
        return (i32)0;
        }
    if (mode.equals(String.withCString("signerof")))
        {
        // The Authenticode checks on a signed file (its path in place of a
        // name): its signer's subject, its certificate's SHA-256, and
        // another subject, as the worker's image would be checked.
        IPCWinPeer* p = new IPCWinPeer();
        p.image = name;
        String* a = p.why(IPCRequirement.authenticode(Process.argument((u32)3)));
        String* b = p.why(IPCRequirement.signingCertificate(Process.argument((u32)4)));
        String* o = p.why(IPCRequirement.authenticode(String.withCString("Somebody Else")));
        Stdio.printf("signerof: subject %s; certificate %s; another subject: %s\n", a == nil ? "accepted" : a.cString(),
                     b == nil ? "accepted" : b.cString(), o == nil ? "accepted" : o.cString());
        return (i32)0;
        }
    Stdio.printf("unknown case\n");
    return (i32)1;
    }
