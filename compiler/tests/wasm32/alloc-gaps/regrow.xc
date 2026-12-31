// regrow — growing the heap after leaving many small gaps does not sort them
// again for every megabyte (#2196). 128,000 8-byte gaps are left, then 80 MB
// is taken in 1 MB blocks, crossing the heap's 1 MB growth step many times;
// that costs about what it does after no gaps at all.
#import "Data.xc"
#import "Array.xc"
#import "Stdio.xc"
#import "MonotonicClock.xc"

i64 usNow(void) { return MonotonicClock.monotonicNanos() / (i64)1000; }

i32 main(void)
    {
    // The reference: no gaps first, keeping everything alive so the second
    // run has a fresh heap to grow and cannot reuse this run's blocks.
    Array<Data>* keep0 = Array.withCapacity((u32)1);
    i64 t0 = usNow();
    Array<Data>* big0 = Array.withCapacity((u32)80);
    for (u32 i = (u32)0; i < (u32)80; i = i + (u32)1)
        big0.add(Data.withLength((u32)1048576));
    i64 none = usNow() - t0;

    Array<Data>* keep = Array.withCapacity((u32)128000);
    Array<Data>* drop = Array.withCapacity((u32)128000);
    for (u32 i = (u32)0; i < (u32)128000; i = i + (u32)1)
        {
        keep.add(Data.withLength((u32)8));
        drop.add(Data.withLength((u32)8));
        }
    drop.removeAll();
    drop = nil;

    i64 t1 = usNow();
    Array<Data>* big = Array.withCapacity((u32)80);
    for (u32 i = (u32)0; i < (u32)80; i = i + (u32)1)
        big.add(Data.withLength((u32)1048576));
    i64 many = usNow() - t1;

    // Allowed: eight times the gap-free time, plus 150 ms for a slow machine.
    bool fast = many <= none * (i64)8 + (i64)150000;
    bool ok = big0.count() == (u32)80 && big.count() == (u32)80 && keep.count() == (u32)128000;
    if (fast && ok)
        Stdio.printf("regrow: ok\n");
    else
        Stdio.printf("regrow: FAIL (no gaps %lld us, 128000 gaps %lld us)\n", none, many);
    return (i32)0;
    }
