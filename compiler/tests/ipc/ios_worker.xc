// ios_worker.xc — the worker tests/ipc/ios.sh puts in the app's
// PlugIns/worker.appex: it serves IosCalc under org.compile_xc.ipctest.
//
//     worker [marker] [deny] [idle]
//
// As the app's app extension, serve listens on the app group's socket. The
// arguments select what the worker requires of its clients (marker: the
// signing identity only the second test app's executable has; deny: an
// entitlement no client has) and whether it exits when idle.
#import "Foundation.xc"
#import "IPC.xc"
#import "ios_calc.xc"

i32 getpid(void);

i32 gNotes;
i32 gGone;

// Public facts about a buffer, read where the sema sees a plain one.
u32 bufSecret(SharedBuffer* b)
    {
    return SharedBuffer._isSecret(b) ? (u32)1 : (u32)0;
    }
u32 bufReadOnly(SharedBuffer* b)
    {
    return b.isReadOnly() ? (u32)1 : (u32)0;
    }
u64 bufLen(SharedBuffer* b)
    {
    return b.length();
    }
u8* bufBytes(SharedBuffer* b)
    {
    return b.bytes();
    }

class IosCalcImpl <IosCalc>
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
    void note(i32 v) { gNotes = gNotes + (i32)1; }
    void notes(block reply void(i32 n, Error* e)) { reply(gNotes, nil); }
    void digest(SharedBuffer* b, block reply void(u64 sum, u64 len, bool readOnly, Error* e))
        {
        u64 t = (u64)0;
        u8* p = b.bytes();
        for (u64 i = (u64)0; i < b.length(); i++)
            t = t + (u64)p[i];
        reply(t, b.length(), b.isReadOnly(), nil);
        }
    void make(u64 n, u8 v, block reply void(SharedBuffer* b, Error* e))
        {
        SharedBuffer* b = SharedBuffer.withLength(n);
        if (b.bytes() == (u8*)0 && n != (u64)0)
            {
            reply((SharedBuffer*)0, (Error*)IPCError.withC(IPCError.remote(), "no memory for the buffer"));
            return;
            }
        for (u64 i = (u64)0; i < n; i++)
            b.bytes()[i] = v;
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
    void gone(block reply void(i32 n, Error* e)) { reply(gGone, nil); }
    void crash(block reply void(bool ok, Error* e)) { Process.exit((i32)3); }
    }

i32 main(void)
    {
    String* name = String.withCString("org.compile_xc.ipctest");
    IPCRequirement* who = nil;
    bool idle = false;
    for (u32 i = (u32)1; i < Process.argumentCount(); i = i + (u32)1)
        {
        String* a = Process.argument(i);
        if (a.equals(String.withCString("marker")))
            who = IPCRequirement.signingIdentity(String.withCString("org.compile_xc.ipcmarker"));
        if (a.equals(String.withCString("deny")))
            who = IPCRequirement.entitlement(String.withCString("com.example.xc-ipc-test-nobody-has"));
        if (a.equals(String.withCString("idle")))
            idle = true;
        }
    IosCalc.serve(name, new IosCalcImpl(), who);
    IPC.limits(name).maxBytes = (u32)1048576;       // 1 MB
    if (idle)
        IPC.exitWhenIdle((u32)2);
    IPC.onClientGone(name, block void(IPCClient* c) { gGone = gGone + (i32)1; });
    RunLoop.main().run();
    return (i32)0;
    }
