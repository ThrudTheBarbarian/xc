// web-worker.xc — the worker tests/ipc/web-node.sh and web-browser.sh run.
//
//     web-worker <name> [old|idle|deny|small|open]
//
// "old" serves as an earlier version would: only `add`, and `echo` with a
// different signature. "idle" (or XCC_WEB_IDLE=1 in the environment) exits
// 2 s after its last client goes.
// "deny" requires an executable hash no client has: every client is
// refused. "small" limits a call to 1 MiB. "open" accepts any client (the
// worker of another origin in tests/ipc/web-browser.sh).
#import "Foundation.xc"
#import "IPC.xc"
#import "web-calc.xc"

i32 gNotes;
SharedBuffer* gKept;
i32 gGone;

class WebCalcImpl <WebCalc>
    {
    void add(i32 a, i32 b, block reply void(i32 sum, Error* e))
        {
#if SWAPPED
        reply(a + b + (i32)1, nil);
#else
        reply(a + b, nil);
#endif
        }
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
    void note(String* s) { gNotes = gNotes + (i32)1; }
    void notes(block reply void(i32 n, Error* e)) { reply(gNotes, nil); }
    void crash(block reply void(bool ok, Error* e)) { Process.exit((i32)3); }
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
        u8* p = b.bytes();
        for (u64 i = (u64)0; i < n; i++)
            p[i] = v;
        reply(b, nil);
        }
    void gone(block reply void(i32 n, Error* e)) { reply(gGone, nil); }
    void caller(block reply void(String* origin, i32 pid, u32 euid, Error* e))
        {
        IPCClient* c = IPC.currentPeer();
        reply(c == (IPCClient*)0 || c.origin() == (String*)0 ? String.withCString("") : c.origin(),
              c == (IPCClient*)0 ? (i32)-1 : c.pid(),
              c == (IPCClient*)0 ? (u32)0 : c.euid(), nil);
        }
    }

i32 main(void)
    {
    String* name = Process.argument((u32)1);
    IPCInterface* i = WebCalc.ipc();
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
    // tests/ipc/web-node.sh: a requirement no client meets
    if (Process.argument((u32)2).equals(String.withCString("deny")))
        who = IPCRequirement.executableHash(String.withCString("0000000000000000000000000000000000000000000000000000000000000000"));
    // tests/ipc/web-browser.sh: any client, so a worker on another origin can
    // be reached
    if (Process.argument((u32)2).equals(String.withCString("open")))
        who = IPCRequirement.none();
    IPC.serve(name, i, (Object*)new WebCalcImpl(), who);
    if (Process.argument((u32)2).equals(String.withCString("small")))
        IPC.limits(name).maxBytes = (u32)1048576;
    // "idle" by argument, or by the page's environment (an installed worker
    // takes no arguments; tests/ipc/web-browser.sh)
    if (Process.argument((u32)2).equals(String.withCString("idle"))
        || Platform.env(String.withCString("XCC_WEB_IDLE")).equals(String.withCString("1")))
        IPC.exitWhenIdle((u32)2);
    IPC.onClientGone(name, block void(IPCClient* c) { gGone = gGone + (i32)1; });
    return (i32)0;
    }
