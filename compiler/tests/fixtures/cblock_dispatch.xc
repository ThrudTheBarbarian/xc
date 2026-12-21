//xtc-na: x86_64, win64, wasm32, arm9, m68k, xt6502, arm64-linux — Grand Central Dispatch and the Blocks runtime are macOS's
// cblock_dispatch.xc — xc blocks passed where C takes a Blocks-ABI block
// (private:docs/Design/c-blocks.md), through declarations written by hand.
//
// dispatch_sync runs the block before it returns; dispatch_async keeps a copy
// and runs it on a queue thread; dispatch_after keeps it longer still. Each
// block captures a Probe, and the Probe must be freed exactly once, after the
// last C reference to the last block that captured it is gone. A block with
// arguments goes through dispatch_apply. A null block passes as null.
#import "Foundation.xc"
#import "CBlock.xc"
#import "Atomic.xc"

pointer dispatch_get_global_queue(i64 identifier, u64 flags);
void dispatch_sync(pointer queue, cblock work void(void));
void dispatch_async(pointer queue, cblock work void(void));
void dispatch_apply(u64 iterations, pointer queue, cblock work void(u64));
u64 dispatch_time(u64 when, i64 delta);
void dispatch_after(u64 when, pointer queue, cblock work void(void));
pointer dispatch_semaphore_create(i64 value);
i64 dispatch_semaphore_signal(pointer sem);
i64 dispatch_semaphore_wait(pointer sem, u64 timeout);
pointer dispatch_source_create(pointer type, u64 handle, u64 mask, pointer queue);
void dispatch_source_set_cancel_handler(pointer source, cblock handler void(void));
extern u8 _dispatch_source_type_data_add;
i32 usleep(u32 us);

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
    pointer q = dispatch_get_global_queue((i64)0, (u64)0);
    pointer sem = dispatch_semaphore_create((i64)0);
    Probe* p = new Probe();
    p.v = (i32)40;

    dispatch_sync(q, block void(void) { p.v = p.v + (i32)1; });
    Stdio.printf("sync %ld\n", p.v);

    block named void(void) = block void(void) {
        Stdio.printf("async sees %ld\n", p.v);
        dispatch_semaphore_signal(sem);
    };
    dispatch_async(q, named);
    dispatch_semaphore_wait(sem, (u64)0 - (u64)1);

    Atomic* sum = Atomic.withValue((i32)0);
    dispatch_apply((u64)10, q, block void(u64 i) { sum.add((i32)i); });
    Stdio.printf("apply %ld\n", sum.load());

    dispatch_after(dispatch_time((u64)0, (i64)10000000), q, block void(void) {
        Stdio.printf("after %ld\n", p.v);
        dispatch_semaphore_signal(sem);
    });
    dispatch_semaphore_wait(sem, (u64)0 - (u64)1);

    // A null block is passed as null (the cancel handler is optional).
    dispatch_source_set_cancel_handler(dispatch_source_create((pointer)&_dispatch_source_type_data_add, (u64)0, (u64)0, q), 0);

    named = (block void(void))(Object*)0;
    p = (Probe*)0;
    usleep((u32)200000);
    Stdio.printf("freed %ld\n", gFreed);
    return (i32)0;
    }
