// #2180: pointers and lengths above 2 GB reach the wasm32 loader's host
// imports as signed i32 values. A program that grows its heap past 2 GB puts
// every later allocation — the strings, buffers and sync words it hands to
// the host — above 2^31; each host call below must still land in the right
// memory: console logging (_b_log), file I/O (Files), the environment
// (Platform.env), random fill, the clock, atomics, mutex, cond and semaphore.
#import "Stdio.xc"
#import "String.xc"
#import "Data.xc"
#import "Files.xc"
#import "Platform.xc"
#import "Log.xc"
#import "Atomic.xc"
#import "Mutex.xc"
#import "Cond.xc"
#import "Sem.xc"

i32 _xt_random_fill(u8* p, u32 n);
i32 clock_gettime(i32 clock, pointer ts);

i32 main(void)
    {
    i32 bad = 0;
    u32 need = (u32)$83000000;            // about 2.05 GB
    u8* big = new u8[need];
    big[0] = (u8)$5A;
    big[need - (u32)1] = (u8)$A5;
    // The block starts where the heap was (low); everything allocated after
    // it starts above 2 GB.
    String* msg = String.withCString((u8*)"high-ptr log ok");
    if (big[0] != (u8)$5A || big[need - (u32)1] != (u8)$A5 ||
        (u32)msg.cString() <= (u32)$80000000)
        {
        Stdio.printf("high-ptr: FAIL heap 0x%x msg 0x%x\n", (u32)big, (u32)msg.cString());
        return (i32)1;
        }
    Log.info(msg);                        // _b_log: the console

    // Files: the path, the contents and the read buffer are all above 2 GB.
    String* path = String.withCString((u8*)"high-ptr.tmp");
    String* text = String.withCString((u8*)"high-ptr file content\n");
    bool wrote = Files.writeText(path, text);
    String* back = Files.readText(path);
    bool same = wrote && back != (String*)0 && back.byteLength() == text.byteLength();
    if (same)
        {
        for (u32 i = (u32)0; i < text.byteLength(); i = i + (u32)1)
            if (back.cString()[i] != text.cString()[i]) same = false;
        }
    if (!same) bad = bad + 2;

    // The environment: the name and the destination are above 2 GB (run.sh
    // sets the variable to "hello-env").
    String* want = String.withCString((u8*)"hello-env");
    String* ev = Platform.env(String.withCString((u8*)"XCC_HIGH_PTR_TEST"));
    bool evok = ev != (String*)0 && ev.byteLength() == want.byteLength();
    if (evok)
        {
        for (u32 i = (u32)0; i < want.byteLength(); i = i + (u32)1)
            if (ev.cString()[i] != want.cString()[i]) evok = false;
        }
    if (!evok) bad = bad + 4;

    // Random fill and the clock into buffers above 2 GB.
    Data* d = Data.withLength((u32)64);
    u8* p = d.bytes();
    if ((u32)p <= (u32)$80000000) bad = bad + 8;
    for (u32 i = (u32)0; i < (u32)64; i = i + (u32)1) p[i] = (u8)0;
    if (_xt_random_fill(p, (u32)64) != (i32)0) bad = bad + 16;
    i32 any = 0;
    for (u32 i = (u32)0; i < (u32)64; i = i + (u32)1) if (p[i] != (u8)0) any = 1;
    if (any == 0) bad = bad + 16;
    Data* t = Data.withLength((u32)16);
    if (clock_gettime((i32)1, (pointer)t.bytes()) != (i32)0) bad = bad + 32;

    // The sync primitives, their words above 2 GB (one thread: take what does
    // not block).
    Atomic* a = new Atomic();
    a.store((i32)5);
    if (a.add((i32)3) != (i32)8 || a.load() != (i32)8) bad = bad + 64;
    if (a.exchange((i32)11) != (i32)8 || a.load() != (i32)11) bad = bad + 64;
    if (!a.compareAndSwap((i32)11, (i32)42) || a.load() != (i32)42) bad = bad + 64;
    if (a.increment() != (i32)43 || a.decrement() != (i32)42) bad = bad + 64;

    Mutex* mu = new Mutex();
    mu.lock();
    bool t1 = mu.tryLock();
    mu.unlock();
    bool t2 = mu.tryLock();
    if (t2) mu.unlock();
    if (t1 || !t2) bad = bad + 128;

    Cond* c = new Cond();
    c.signal();
    c.broadcast();

    Sem* s = Sem.withCount((i32)2);
    bool w1 = s.tryWait();
    bool w2 = s.tryWait();
    bool w3 = s.tryWait();
    s.post();
    s.wait();
    if (!w1 || !w2 || w3) bad = bad + 256;

    if (bad == 0)
        {
        Stdio.printf("high-ptr: ok\n");
        return (i32)0;
        }
    Stdio.printf("high-ptr: FAIL %d\n", bad);
    return (i32)1;
    }
