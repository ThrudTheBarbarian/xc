// alloc-gaps — an allocation's cost does not grow with the number of free
// blocks too small for it (#1997). 64,000 freed 8-byte blocks are left as
// gaps; 2,000 allocations of 200 bytes then take about as long as with no
// gaps at all. A freed small block is reused by the next allocation of its
// size, and Heap's figures count the blocks waiting on the lists.
#import "Data.xc"
#import "Array.xc"
#import "Stdio.xc"
#import "Heap.xc"
#import "MonotonicClock.xc"

i64 usNow(void) { return MonotonicClock.monotonicNanos() / (i64)1000; }

// m pairs of 8-byte blocks, then every second one freed: m gaps.
Array<Data>* gaps(u32 m)
    {
    Array<Data>* keep = new Array();
    Array<Data>* drop = new Array();
    for (u32 i = (u32)0; i < m; i = i + (u32)1)
        {
        keep.add(Data.withLength((u32)8));
        drop.add(Data.withLength((u32)8));
        }
    drop = nil;
    return keep;
    }

i64 twoThousand(void)
    {
    i64 t = usNow();
    Array<Data>* k = new Array();
    for (u32 i = (u32)0; i < (u32)2000; i = i + (u32)1)
        k.add(Data.withLength((u32)200));
    i64 d = usNow() - t;
    k = nil;
    return d;
    }

i32 main(void)
    {
    // A freed block comes back for the next allocation of its size. Checked
    // first: once the lists have been given back to the first-fit list, a
    // block carved from it can be a little larger than asked for, and goes
    // back on the list of its own size.
    Data* a = Data.withLength((u32)100);
    u8* first = a.bytes();
    a = nil;
    Data* b = Data.withLength((u32)100);
    bool reused = b.bytes() == first;

    // Warm up, then the time with no gaps (the best of three).
    twoThousand();
    i64 none = twoThousand();
    for (u32 r = (u32)0; r < (u32)2; r = r + (u32)1)
        {
        i64 t = twoThousand();
        if (t < none) none = t;
        }
    Array<Data>* h = gaps((u32)64000);
    i64 many = twoThousand();
    for (u32 r = (u32)0; r < (u32)2; r = r + (u32)1)
        {
        i64 t = twoThousand();
        if (t < many) many = t;
        }
    if (h.count() != (u32)64000)
        return (i32)2;
    // Allowed: four times the gap-free time, plus 20 ms for a slow machine.
    // Before #1997 it was over a hundred times.
    bool fast = many <= none * (i64)4 + (i64)20000;

    // The lists' blocks are free bytes.
    u32 before = Heap.size();
    Data* c = Data.withLength((u32)300);
    u32 taken = before - Heap.size();
    c = nil;
    bool counted = Heap.size() == before && taken > (u32)300;

    if (fast && reused && counted)
        Stdio.printf("alloc-gaps: ok\n");
    else
        Stdio.printf("alloc-gaps: FAIL (no gaps %lld us, 64000 gaps %lld us, reused %d, counted %d)\n",
                     none, many, reused ? (i32)1 : (i32)0, counted ? (i32)1 : (i32)0);
    return (i32)0;
    }
