// worker.xc — the worker tests/ipc/macos.sh installs as a launchd job.
//
//     worker <name> [old|idle|pub <key id>]
//     worker
//
// launchd starts it with the first message for <name>. With no arguments,
// as a service in an app built with --app-service, the name is the job's
// label, which launchd passes in XPC_SERVICE_NAME. With "old" it serves
// Calc as an earlier 1.1 would have: only `add`, and an `echo` whose
// signature was different. With "idle" it exits after 2 s with no client.
// With "pub" it serves only clients in a bundle signed with that key.
#import "Foundation.xc"
#import "IPC.xc"
#import "calc.xc"

i32 getpid(void);

i32 gNotes;
SharedBuffer* gKept;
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

class CalcImpl <Calc>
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
#if SWAPPED
        b.appendCString("?");               // other code, for macos.sh's M7
#else
        b.appendCString("!");
#endif
        reply(b, nil);
        }
    void note(String* s) { gNotes = gNotes + (i32)1; }
    void notes(block reply void(i32 n, Error* e)) { reply(gNotes, nil); }
    void crash(block reply void(bool ok, Error* e)) { Process.exit((i32)3); }
    void pid(block reply void(i32 pid, Error* e)) { reply(getpid(), nil); }
    void digest(SharedBuffer* b, block reply void(u64 sum, u64 len, bool readOnly, Error* e))
        {
        u64 t = (u64)0;
        u8* p = b.bytes();
        for (u64 i = (u64)0; i < b.length(); i++)
            t = t + (u64)p[i];
        reply(t, b.length(), b.isReadOnly(), nil);
        }
    void keep(SharedBuffer* b, block reply void(u64 len, Error* e)) { gKept = b; reply(b.length(), nil); }
    void peek(u64 at, block reply void(u32 v, Error* e)) { reply((u32)gKept.bytes()[at], nil); }
    void make(u64 n, u8 v, block reply void(SharedBuffer* b, Error* e))
        {
        SharedBuffer* b = SharedBuffer.withLength(n);
        for (u64 i = (u64)0; i < n; i++)
            b.bytes()[i] = v;
        reply(b, nil);
        }
    void gone(block reply void(i32 n, Error* e)) { reply(gGone, nil); }
    void caller(block reply void(i32 pid, u32 euid, Error* e))
        {
        IPCClient* c = IPC.currentPeer();
        reply(c == nil ? (i32)-1 : c.pid(), c == nil ? (u32)0 : c.euid(), nil);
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
    void hold(secret: SharedBuffer* b, block reply void(u64 len, Error* e))
        {
        gKept = b;
        reply(bufLen(b), nil);
        }
    void release(block reply void(u64 len, Error* e))
        {
        u64 n = gKept == (SharedBuffer*)0 ? (u64)0 : bufLen(gKept);
        gKept = (SharedBuffer*)0;
        reply(n, nil);
        }
    }

i32 main(void)
    {
    String* name = Process.argument((u32)1);
    if (name.byteLength() == (u32)0)
        name = Platform.env(String.withCString("XPC_SERVICE_NAME"));
    IPCInterface* i = Calc.ipc();
    if (Process.argument((u32)2).equals(String.withCString("old")))
        {
        i.minor = (u32)1;
        i.hashes.set((u32)1, (Object*)String.withCString("0000000000000000"));
        while (i.hashes.count() > (u32)2)
            {
            i.hashes.removeAt((u32)2);
            i.methods.removeAt((u32)2);
            }
        }
    IPCRequirement* who = nil;
    if (Process.argument((u32)2).equals(String.withCString("pub")))
        who = IPCRequirement.publisher(Process.argument((u32)3));
    // tests/ipc/linux.sh: a requirement no client meets
    if (Process.argument((u32)2).equals(String.withCString("deny")))
        who = IPCRequirement.executableHash(String.withCString("0000000000000000000000000000000000000000000000000000000000000000"));
    // tests/ipc/windows.ps1 W17: a system worker for administrators, or
    // for the users logged on here
    if (Process.argument((u32)2).equals(String.withCString("admins")))
        who = IPCRequirement.administrators();
    if (Process.argument((u32)2).equals(String.withCString("users")))
        who = IPCRequirement.interactiveUsers();
    IPC.serve(name, i, (Object*)new CalcImpl(), who);
    IPC.limits(name).maxBytes = (u32)1048576;     // M12
    if (Process.argument((u32)2).equals(String.withCString("idle")) || Process.argument((u32)3).equals(String.withCString("idle")))
        IPC.exitWhenIdle((u32)2);                   // M13
    IPC.onClientGone(name, block void(IPCClient* c) { gGone = gGone + (i32)1; });
    RunLoop.main().run();
    return (i32)0;
    }
