// protoparhost.xc — loads two plain by-protocol plugins at once, both using
// par and SharedBuffer (#1860, plugin-abi.md §3), calls them, closes both,
// and checks their threads are gone, then opens one again.
//     protoparhost <bundleA> <bundleB>
#import "Stdio.xc"
#import "Process.xc"
#import "Plugin.xc"
#import "IPC.xc"
#import "Par.xc"
#import "Files.xc"
#import "Thread.xc"

protocol Work :version(1.0) :ipc
    {
    void scale(SharedBuffer* src, u32 n, u32 k, block reply void(SharedBuffer* out, Error* e));
    }

SharedBuffer* gOut;
Error* gOutErr;

// The process's SIGSEGV handler, asked of the C library by temporarily
// setting SIG_IGN and restoring what was there: a plain plugin's runtime
// must leave it as the host had it (plugin-abi.md §3).
pointer signal(i32 sig, pointer handler);
pointer segvHandler(void)
    {
    pointer prev = signal((i32)11, (pointer)1);
    signal((i32)11, prev);
    return prev;
    }

bool answerYes(String* name, String* publisher, String* domain, String* keyId)
    {
    return true;
    }

string msg(Error* e)
    {
    return e == nil ? "none" : e.message().cString();
    }

// OS threads of this process, read through a shell (Linux /proc, macOS ps).
u32 threadCount(void)
    {
#if OS_macos
    String* cmd = String.withCString("ps -M $PPID | awk 'NR>1' | wc -l > /tmp/protopar.threads");
#else
    String* cmd = String.withCString("ls /proc/$PPID/task | wc -l > /tmp/protopar.threads");
#endif
    Array* a = new Array();
    a.add((Object*)String.withCString("-c"));
    a.add((Object*)cmd);
    Process.run(String.withCString("/bin/sh"), a);
    String* t = Files.readText(String.withCString("/tmp/protopar.threads"));
    if (t == (String*)0)
        return (u32)0;
    u32 n = (u32)0;
    for (u32 i = (u32)0; i < t.byteLength(); i++)
        {
        u8 c = t.byteAt(i);
        if (c >= (u8)'0' && c <= (u8)'9')
            n = n * (u32)10 + (u32)(c - (u8)'0');
        }
    return n;
    }

// The source buffer of a call: the regions move to the plugin, so each call
// gets a new one.
SharedBuffer* makeSource(u32 n)
    {
    SharedBuffer* s = SharedBuffer.withLength((u64)n);
    u8* p = s.bytes();
    for (u32 i = (u32)0; i < n; i++)
        p[i] = (u8)(i % (u32)251);
    return s;
    }

// n bytes of the reply, checked against the scalar loop; false when they differ.
bool check(SharedBuffer* out, u32 n, u32 k)
    {
    if (out == (SharedBuffer*)0 || out.length() != (u64)n)
        return false;
    u8* p = out.bytes();
    for (u32 i = (u32)0; i < n; i++)
        if (p[i] != (u8)((u32)(i % (u32)251) * k + (u32)1))
            return false;
    return true;
    }

// One call on a proxy; true when the reply holds what the scalar loop gives.
bool callScale(Work* w, u32 n, u32 k)
    {
    SharedBuffer* src = makeSource(n);
    gOut = nil;
    gOutErr = nil;
    w.scale(src, n, k, block void(SharedBuffer* out, Error* e) {
        gOut = out;
        gOutErr = e;
        RunLoop.main().stop();
        });
    RunLoop.main().run();
    bool ok = gOutErr == nil && check(gOut, n, k);
    if (!ok)
        Stdio.printf("call %u: bad reply (%s)\n", k, msg(gOutErr));
    return ok;
    }

void closeProxy(Work* w)
    {
    IPCConnection* c = IPC.connection((Object*)w);
    if (c != (IPCConnection*)0)
        c.invalidate();
    }

u32 main(void)
    {
    if (Process.argumentCount() < (u32)3)
        {
        Stdio.printf("usage: protoparhost <bundleA> <bundleB>\n");
        return (i32)2;
        }
    // Run the run loop once before the baseline: anything it starts lazily
    // is the host's own.
    RunLoop.main().post(block void(void) { RunLoop.main().stop(); });
    RunLoop.main().run();
    PluginConsent_t* c = &answerYes;
    Plugin* pa = Plugin.load(Process.argument((u32)1), c);
    Plugin* pb = Plugin.load(Process.argument((u32)2), c);
    if (pa == (Plugin*)0 || pb == (Plugin*)0)
        {
        Stdio.printf("refused: %s\n", Plugin.lastError().cString());
        return (i32)1;
        }
    pointer sig0 = segvHandler();
    Work* a = (Work* ?)pa.open(Work.ipc());
    Work* b = (Work* ?)pb.open(Work.ipc());
    if (a == (Work*)0 || b == (Work*)0)
        {
        Stdio.printf("no proxy\n");
        return (i32)1;
        }
    // The baseline after the host's own lazy state (its IPC timer starts with
    // the first plugin open) is in place; every thread above it belongs to a
    // plugin's runtime and should be gone once the plugin closes.
    u32 base = threadCount();
    Stdio.printf("threads base %u\n", base);
    u32 n = (u32)200000;
    bool ok = true;
    ok = callScale(a, n, (u32)2) && ok;
    Stdio.printf("A scale 2: %s\n", ok ? "ok" : "bad");
    ok = callScale(b, n, (u32)3) && ok;
    Stdio.printf("B scale 3: %s\n", ok ? "ok" : "bad");
    Stdio.printf("threads open %u\n", threadCount());
    Stdio.printf("sigsegv handler %s\n", segvHandler() == sig0 ? "same" : "changed");
    closeProxy(a);
    closeProxy(b);
    // The lanes stop once each plugin's queue has drained.
    u32 closed = (u32)0;
    for (u32 t = (u32)0; t < (u32)500; t++)
        {
        closed = threadCount();
        if (closed <= base)
            break;
        Thread.sleepMs((u32)10);
        }
    Stdio.printf("threads closed %u\n", closed);
    // Open the first again: a new session starts its own lanes.
    Work* a2 = (Work* ?)pa.open(Work.ipc());
    ok = callScale(a2, n, (u32)5) && ok;
    Stdio.printf("A again scale 5: %s\n", ok ? "ok" : "bad");
    closeProxy(a2);
    u32 closed2 = (u32)0;
    for (u32 t = (u32)0; t < (u32)500; t++)
        {
        closed2 = threadCount();
        if (closed2 <= base)
            break;
        Thread.sleepMs((u32)10);
        }
    Stdio.printf("threads closed2 %u\n", closed2);
    // The host's own par still runs, on its own lanes.
    u32 m = (u32)20000;
    u32* arr = new u32[m];
    for (u32 i = (u32)0; i < m; i++)
        arr[i] = i;
    par hostwork
        {
        for (u32 i in 0..m)
            arr[i] = arr[i] * (u32)3 + (u32)1;
        }
    bool hostOk = true;
    for (u32 i = (u32)0; i < m; i++)
        if (arr[i] != i * (u32)3 + (u32)1)
            hostOk = false;
    Stdio.printf("host par: %s\n", hostOk ? "ok" : "bad");
    return ok && hostOk ? (i32)0 : (i32)1;
    }
