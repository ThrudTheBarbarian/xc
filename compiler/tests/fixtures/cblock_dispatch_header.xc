//xtc-na: x86_64, win64, wasm32, arm9, m68k, xt6502, arm64-linux — Grand Central Dispatch and the Blocks runtime are macOS's
// cblock_dispatch_header.xc — Dispatch through the declarations generated
// from the SDK's header (Dispatch.xc, by c2xc --header), not hand-written
// ones: the header's block parameters arrive as cblock, so a program passes
// ordinary xc blocks and the conversion happens by itself.
#import "Foundation.xc"
#import "Dispatch.xc"
#import "Atomic.xc"

i32 gFreed;

class Probe
    {
    i32 v;
    void dealloc(void)
        {
        gFreed = gFreed + (i32)1;
        }
    }

i32 main(void)
    {
    pointer q = dispatch_get_global_queue((i64)DISPATCH_QUEUE_PRIORITY_DEFAULT, (u64)0);
    pointer sem = dispatch_semaphore_create((i64)0);
    Probe* p = new Probe();
    p.v = (i32)7;

    dispatch_sync(q, block void(void) { p.v = p.v * (i32)6; });
    Stdio.printf("sync %ld\n", p.v);

    Atomic* sum = Atomic.withValue((i32)0);
    dispatch_apply((u64)100, q, block void(u64 i) { sum.add((i32)i); });
    Stdio.printf("apply %ld\n", sum.load());

    pointer g = dispatch_group_create();
    for (i32 k = (i32)0; k < (i32)4; k = k + (i32)1)
        dispatch_group_async(g, q, block void(void) { sum.add((i32)1000); });
    dispatch_group_notify(g, q, block void(void) {
        Stdio.printf("group %ld, p %ld\n", sum.load(), p.v);
        dispatch_semaphore_signal(sem);
    });
    dispatch_semaphore_wait(sem, (u64)DISPATCH_TIME_FOREVER);

    pointer cq = dispatch_queue_create("org.example.c", DISPATCH_QUEUE_CONCURRENT);
    dispatch_barrier_sync(cq, block void(void) { Stdio.printf("barrier\n"); });

    p = (Probe*)0;
    usleep((u32)200000);
    Stdio.printf("freed %ld\n", gFreed);
    return (i32)0;
    }
i32 usleep(u32 us);
