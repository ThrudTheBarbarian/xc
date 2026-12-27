// Two threads allocate and free small blocks of several sizes at once, so the
// small blocks' lists are shared between them (#1997): each thread's blocks
// must stay its own, with the contents it wrote.
#import "Stdio.xc"
#import "Data.xc"
#import "Array.xc"
#import "Thread.xc"
class W : Object
    {
    u8 tag;
    i32 bad;
    void run(void)
        {
        for (u32 round = (u32)0; round < (u32)200; round = round + (u32)1)
            {
            Array<Data>* held = new Array();
            for (u32 i = (u32)0; i < (u32)100; i = i + (u32)1)
                {
                Data* d = Data.withLength((u32)8 + (i % (u32)24) * (u32)8);
                u8* p = d.bytes();
                for (u32 k = (u32)0; k < d.length(); k = k + (u32)1)
                    p[k] = tag;
                held.add(d);
                }
            for (u32 i = (u32)0; i < held.count(); i = i + (u32)1)
                {
                Data* d = held.get(i);
                u8* p = d.bytes();
                for (u32 k = (u32)0; k < d.length(); k = k + (u32)1)
                    if (p[k] != tag) bad = bad + (i32)1;
                }
            held = nil;
            }
        }
    }
i32 main(void)
    {
    W* a = new W(); a.tag = (u8)$A5;
    W* b = new W(); b.tag = (u8)$5A;
    Thread* ta = Thread.spawn(&a.run);
    Thread* tb = Thread.spawn(&b.run);
    ta.join(); tb.join();
    Stdio.printf("bad %d %d\n", a.bad, b.bad);
    return 0;
    }
