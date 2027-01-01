// ios_client.xc — the client tests/ipc/ios.sh runs in the simulator against
// the app extension worker (ios_worker.xc): one mode per run.
//
//     client                      the full call sequence, ending with the
//                                 worker exiting mid-call
//     client add                  one add, for the restarted worker
//     client gone                 connect and exit, for onClientGone
//     client gonecount            the worker's count of clients gone
//     client req <kind>           connect with a requirement (none, ent,
//                                 wrongid, team) and one add
//     client status               IPC.status(name)
//     client install              IPC.install for the app's own extension,
//                                 another name, and IPC.uninstall
//     client dir                  IPCIos.socketDir()
//     client big                  a call over the worker's size limit
#import "Foundation.xc"
#import "IPC.xc"
#import "ios_calc.xc"

string msg(Error* e)
    {
    return e == nil ? "none" : e.message().cString();
    }
string str(String* s)
    {
    return s == nil ? "(nil)" : s.cString();
    }
string codeName(Error* e)
    {
    if (e == (Error*)0)
        return "none";
    IPCError* ie = (IPCError*)e;
    if (ie.code() == IPCError.authenticationFailed())
        return "authenticationFailed";
    if (ie.code() == IPCError.notInstalled())
        return "notInstalled";
    if (ie.code() == IPCError.interrupted())
        return "interrupted";
    if (ie.code() == IPCError.tooLarge())
        return "tooLarge";
    if (ie.code() == IPCError.timedOut())
        return "timedOut";
    return "other";
    }

// Public facts about a buffer, read where the sema sees a plain one.
u32 bufSecret(SharedBuffer* b)
    {
    return SharedBuffer._isSecret(b) ? (u32)1 : (u32)0;
    }
u32 bufReadOnly(SharedBuffer* b)
    {
    return b == (SharedBuffer*)0 ? (u32)0 : (b.isReadOnly() ? (u32)1 : (u32)0);
    }
u64 bufLen(SharedBuffer* b)
    {
    return b == (SharedBuffer*)0 ? (u64)0 : b.length();
    }
u8* bufBytes(SharedBuffer* b)
    {
    return b == (SharedBuffer*)0 ? (u8*)0 : b.bytes();
    }

i32 main(void)
    {
    String* mode = Process.argument((u32)1);
    String* name = String.withCString("org.compile_xc.ipctest");
    if (mode.equals(String.withCString("status")))
        {
        Stdio.printf("status %s\n", IPCStatus.name(IPC.status(name)).cString());
        return (i32)0;
        }
    if (mode.equals(String.withCString("dir")))
        {
        String* d = IPCIos.socketDir();
        Stdio.printf("dir %s\n", d == (String*)0 ? "(none)" : d.cString());
        return (i32)0;
        }
    if (mode.equals(String.withCString("install")))
        {
        try
            {
            IPC.install(IPCService.make(name, String.withCString("")));
            Stdio.printf("install own: installed\n");
            }
        catch (IPCError e)
            {
            Stdio.printf("install own: %s\n", msg((Error*)e));
            }
        try
            {
            IPC.install(IPCService.make(String.withCString("org.example.other"), String.withCString("")));
            Stdio.printf("install other: installed\n");
            }
        catch (IPCError e)
            {
            Stdio.printf("install other: %s\n", msg((Error*)e));
            }
        try
            {
            IPC.uninstall(name);
            Stdio.printf("uninstall: uninstalled\n");
            }
        catch (IPCError e)
            {
            Stdio.printf("uninstall: %s\n", msg((Error*)e));
            }
        return (i32)0;
        }
    if (mode.equals(String.withCString("add")) || mode.equals(String.withCString("gone")) || mode.equals(String.withCString("gonecount")))
        {
        auto c = IosCalc.connect(name, nil);
        if (mode.equals(String.withCString("gonecount")))
            {
            auto g = c.goneWait((u32)0);
            Stdio.printf("gone %d (%s)\n", g.n, msg(g.error));
            return (i32)0;
            }
        auto a = c.addWait((i32)2, (i32)3, (u32)0);
        if (mode.equals(String.withCString("add")))
            {
            auto r = c.addWait((i32)7, (i32)8, (u32)0);
            Stdio.printf("add: %d (%s)\n", r.sum, msg(r.error));
            }
        return (i32)0;
        }
    if (mode.equals(String.withCString("req")))
        {
        String* kind = Process.argument((u32)2);
        IPCRequirement* q = nil;
        if (kind.equals(String.withCString("none")))
            q = IPCRequirement.none();
        else if (kind.equals(String.withCString("ent")))
            q = IPCRequirement.entitlement(String.withCString("com.apple.security.application-groups"));
        else if (kind.equals(String.withCString("wrongid")))
            q = IPCRequirement.signingIdentity(String.withCString("org.example.someone.else"));
        else if (kind.equals(String.withCString("rightid")))
            q = IPCRequirement.signingIdentity(String.withCString("org.compile_xc.ipcapp.worker"));
        else if (kind.equals(String.withCString("team")))
            q = IPCRequirement.team(String.withCString("ABCDE12345"));
        auto c = IosCalc.connect(name, q);
        auto a = c.addWait((i32)2, (i32)3, (u32)0);
        Stdio.printf("req %s: %d (%s) (%s)\n", kind.cString(), a.sum, codeName(a.error), msg(a.error));
        return (i32)0;
        }
    if (mode.equals(String.withCString("big")))
        {
        String* big = String.withCString("a");
        while (big.byteLength() < (u32)1572864)
            {
            String* d = String.withString(big);
            d.append(big);
            big = d;
            }
        auto c = IosCalc.connect(name, nil);
        auto e = c.echoWait(big, (u32)0);
        Stdio.printf("big: %s (%s) (%s)\n", str(e.back), codeName(e.error), msg(e.error));
        auto r = c.addWait((i32)1, (i32)1, (u32)0);
        Stdio.printf("after big: %d (%s)\n", r.sum, msg(r.error));
        return (i32)0;
        }
    // The full sequence.
    Stdio.printf("client: start\n");
    auto c = IosCalc.connect(name, nil);
    auto a = c.addWait((i32)2, (i32)3, (u32)0);
    Stdio.printf("add: %d (%s)\n", a.sum, msg(a.error));
    auto e = c.echoWait(String.withCString("hi"), (u32)0);
    Stdio.printf("echo: %s (%s)\n", str(e.back), msg(e.error));
    auto z = c.echoWait(String.withCString(""), (u32)0);
    Stdio.printf("empty: %s (%s)\n", str(z.back), msg(z.error));
    c.note((i32)4);
    c.note((i32)5);
    auto n = c.notesWait((u32)0);
    Stdio.printf("notes: %d (%s)\n", n.n, msg(n.error));
    SharedBuffer* b = SharedBuffer.withLength((u64)4);
    for (u32 i = (u32)0; i < (u32)4; i++)
        bufBytes(b)[i] = (u8)(i + (u32)1);
    auto d = c.digestWait(b, (u32)0);
    Stdio.printf("digest: %lu %lu ro=%u (%s)\n", d.sum, d.len, d.readOnly ? (u32)1 : (u32)0, msg(d.error));
    auto m = c.makeWait((u64)3, (u8)7, (u32)0);
    u32 mv = bufLen(m.b) > (u64)0 ? (u32)bufBytes(m.b)[0] : (u32)0;
    Stdio.printf("make: %lu %u ro=%u (%s)\n", bufLen(m.b), mv, bufReadOnly(m.b), msg(m.error));
    // A received buffer sent on: the same region, read-only at both ends.
    auto fw = c.digestWait(m.b, (u32)0);
    Stdio.printf("forward: %lu %lu ro=%u (%s)\n", fw.sum, fw.len, fw.readOnly ? (u32)1 : (u32)0, msg(fw.error));
    auto ml = c.makeWait((u64)1048576, (u8)1, (u32)0);
    Stdio.printf("big make: %lu ro=%u (%s)\n", bufLen(ml.b), bufReadOnly(ml.b), msg(ml.error));

    u8 raw[4] = { 0x1B, 0x18, 0x19, 0x7B };
    secret: SharedBuffer* sealed = SharedBuffer.withLength((u64)4);
    for (u32 i = (u32)0; i < (u32)4; i++)
        bufBytes(sealed)[i] = raw[i];
    auto s = c.sealWait(sealed, (u32)0);
    Stdio.printf("seal: worker secret=%u ro=%u; reply secret=%u ro=%u (%s)\n",
                 s.wasSecret, s.wasReadOnly, bufSecret(s.out), bufReadOnly(s.out), msg(s.error));
    u64 sn = bufLen(s.out);
    bool ok = sn == (u64)4;
    u8* q = bufBytes(s.out);
    for (u64 i = (u64)0; i < sn && i < (u64)4; i++)
        if ((u8)(q[i] ^ (u8)0x5A) != raw[i])
            ok = false;
    Stdio.printf("seal: reply %lu plain %s\n", sn, ok ? "ABC!" : "wrong");
    Stdio.printf("sealed after send: length %lu bytes %s\n", bufLen(sealed),
                 bufBytes(sealed) == (u8*)0 ? "null" : "kept");

    SharedBuffer* pb = SharedBuffer.withLength((u64)1);
    bufBytes(pb)[0] = (u8)5;
    auto p = c.plainbufWait(pb, (u32)0);
    Stdio.printf("plainbuf: secret=%u (%s)\n", p.wasSecret, msg(p.error));

    auto k = c.crashWait((u32)0);
    Stdio.printf("crash: %s (%s)\n", k.error == nil ? "no error" : "an error", codeName(k.error));
    auto r = c.addWait((i32)7, (i32)8, (u32)0);
    Stdio.printf("after crash: %d (%s)\n", r.sum, codeName(r.error));
    Stdio.printf("client: done\n");
    return (i32)0;
    }
