// android_oneapk.xc — one APK built with --ipc-service and --ipc-peer naming
// its own package (tests/ipc/android.sh installs it). The service runs in its
// own :ipc process, where main serves; the activity's main is the client and
// prints what android_binder.expected lists.
#import "Foundation.xc"
#import "IPC.xc"
#import "android_calc.xc"

i32 gNotes;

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

string msg(Error* e)
    {
    return e == nil ? "none" : e.message().cString();
    }
string str(String* s)
    {
    return s == nil ? "(nil)" : s.cString();
    }

class AndroidCalcImpl <AndroidCalc>
    {
    void add(i32 a, i32 b, block reply void(i32 sum, Error* e)) { reply(a + b, nil); }
    void echo(String* s, block reply void(String* back, Error* e))
        {
        if (s.byteLength() == (u32)0)
            {
            reply(nil, (Error*)IPCError.withC(IPCError.remote(), "nothing to echo"));
            return;
            }
        String* b = String.withString(s);
        b.appendCString("!");
        reply(b, nil);
        }
    void note(i32 v) { gNotes = gNotes + v; }
    void notes(block reply void(i32 n, Error* e)) { reply(gNotes, nil); }
    void digest(SharedBuffer* b, block reply void(u64 sum, u64 len, bool readOnly, Error* e))
        {
        u64 t = (u64)0;
        u8* p = bufBytes(b);
        u64 n = bufLen(b);
        for (u64 i = (u64)0; i < n; i++)
            t = t + (u64)p[i];
        reply(t, n, bufReadOnly(b), nil);
        }
    void make(u64 n, u8 v, block reply void(SharedBuffer* b, Error* e))
        {
        SharedBuffer* b = SharedBuffer.withLength(n);
        for (u64 i = (u64)0; i < n; i++)
            bufBytes(b)[i] = v;
        reply(b, nil);
        }
    void seal(secret: SharedBuffer* b, block reply void(secret: SharedBuffer* out, u32 wasSecret, u32 wasReadOnly, Error* e))
        {
        u32 sec = bufSecret(b);
        u32 ro = bufReadOnly(b);
        u64 n = bufLen(b);
        secret: SharedBuffer* o = SharedBuffer.withLength(n);
        u8* p = bufBytes(o);
        u8* q = bufBytes(b);
        for (u64 i = (u64)0; i < n; i++)
            p[i] = (u8)(q[i] ^ (u8)0x5A);
        reply(o, sec, ro, nil);
        }
    void plainbuf(SharedBuffer* b, block reply void(u32 wasSecret, Error* e))
        {
        reply(bufSecret(b), nil);
        }
    void crash(block reply void(bool ok, Error* e))
        {
        Process.exit((i32)3);
        }
    }

i32 main(void)
    {
    // Both the service and the activity run this: the service's process has
    // XC_IPC_SERVICE=1.
    String* pkg = String.withCString("org.compile_xc.ipcone");
    if (Platform.env(String.withCString("XC_IPC_SERVICE")).equals(String.withCString("1")))
        {
        AndroidCalc.serve(pkg, new AndroidCalcImpl(), nil);
        while (true)
            Thread.sleepMs((u32)1000);
        return 0;
        }
    Stdio.printf("client: start\n");
    auto c = AndroidCalc.connect(pkg, nil);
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
    IPCError* ke = (IPCError*)k.error;
    Stdio.printf("crash: %s (%s)\n", k.error == nil ? "no error" : "an error",
                 ke == nil ? "none" : ke.code() == IPCError.interrupted() ? "interrupted" : "other");
    auto r = c.addWait((i32)7, (i32)8, (u32)0);
    Stdio.printf("again: %d (%s)\n", r.sum, msg(r.error));
    Stdio.printf("client: done\n");
    return 0;
    }
