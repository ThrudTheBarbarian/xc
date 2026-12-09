// Two threads format numbers at once: each variadic call's arguments must
// be its own thread's (wasm32 packs them into a buffer, one per thread).
#import "Stdio.xc"
#import "Thread.xc"
class W : Object
    {
    i32 base;
    i32 bad;
    void run(void)
        {
        for (i32 i = (i32)0; i < (i32)20000; i = i + (i32)1)
            {
            String* s = String.withFormat("%d", base + i);
            u8* c = s.cString();
            i32 n = (i32)0;
            for (u32 k = (u32)0; c[k] != (u8)0; k = k + (u32)1) n = n * (i32)10 + (i32)(c[k] - (u8)48);
            if (n != base + i) bad = bad + (i32)1;
            }
        }
    }
i32 main(void)
    {
    W* a = new W(); a.base = (i32)0;
    W* b = new W(); b.base = (i32)1000000;
    Thread* ta = Thread.spawn(&a.run);
    Thread* tb = Thread.spawn(&b.run);
    ta.join(); tb.join();
    Stdio.printf("bad %d %d\n", a.bad, b.bad);
    return 0;
    }
