// android_worker.xc — the worker APK tests/ipc/android.sh installs with
// --ipc-service org.compile_xc.ipcworker. It prints nothing, so the client's
// xcapp lines are the whole expected output.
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
    return b.isReadOnly() ? (u32)1 : (u32)0;
    }
u64 bufLen(SharedBuffer* b)
    {
    return b == (SharedBuffer*)0 ? (u64)0 : b.length();
    }
u8* bufBytes(SharedBuffer* b)
    {
    return b == (SharedBuffer*)0 ? (u8*)0 : b.bytes();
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
    // On Android a client connects with the worker's package as the name.
    AndroidCalc.serve(String.withCString("org.compile_xc.ipcworker"), new AndroidCalcImpl(), nil);
    while (true)
        Thread.sleepMs((u32)1000);
    return 0;
    }
