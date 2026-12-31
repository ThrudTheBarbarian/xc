// gaps — 2,000 allocations of 200 bytes after 64,000 small free gaps cost
// about what they do after 4,000 (#2166): the search does not grow with the
// number of free blocks too small for the request. A freed block over 1024
// bytes comes back for the next request of its size, and a small request is
// served from a larger small block (split, the remainder on its own list).
#import "Data.xc"
#import "Array.xc"
#import "Stdio.xc"
#import "MonotonicClock.xc"

i64 usNow(void) { return MonotonicClock.monotonicNanos() / (i64)1000; }

// The pre-sized arrays' backings stay in place; G.drop keeps the array of
// dropped blocks so only the small 8-byte blocks (and not a large backing at
// a low address) are free when the gaps are made.
class G { public static Array<Data>* drop; }

// m pairs of 8-byte blocks, then the second of each pair freed: m gaps.
Array<Data>* gaps(u32 m)
    {
    Array<Data>* keep = Array.withCapacity(m);
    Array<Data>* drop = Array.withCapacity(m);
    G.drop = drop;
    for (u32 i = (u32)0; i < m; i = i + (u32)1)
        {
        keep.add(Data.withLength((u32)8));
        drop.add(Data.withLength((u32)8));
        }
    drop.removeAll();
    return keep;
    }

// One 2 MB block asks the heap to grow once, right after the gaps are freed:
// that is when the free lists are merged (and where the search for a block
// that fits used to walk every gap too small for it).
void kick(void)
    {
    Data* k = Data.withLength((u32)2097152);
    k = nil;
    }

i64 twoThousand(void)
    {
    Array<Data>* k = Array.withCapacity((u32)2000);
    i64 t = usNow();
    for (u32 i = (u32)0; i < (u32)2000; i = i + (u32)1)
        k.add(Data.withLength((u32)200));
    i64 d = usNow() - t;
    k = nil;
    return d;
    }

i32 main(void)
    {
    // 64,000 gaps first: its freed 200-byte blocks then serve the 4,000-gap
    // run from their exact size, so that run is the quick reference.
    Array<Data>* k64 = gaps((u32)64000);
    kick();
    i64 many = twoThousand();
    k64 = nil;

    Array<Data>* k4 = gaps((u32)4000);
    kick();
    i64 few = twoThousand();
    k4 = nil;

    Data* big = Data.withLength((u32)2000);
    u8* bigAt = big.bytes();
    big = nil;
    Data* big2 = Data.withLength((u32)2000);
    bool bigReused = big2.bytes() == bigAt;
    big2 = nil;

    Data* small = Data.withLength((u32)400);
    u8* smallAt = small.bytes();
    small = nil;
    Data* up = Data.withLength((u32)300);
    bool fitted = up.bytes() == smallAt;
    up = nil;

    // Allowed: four times the 4,000-gap time, plus 20 ms for a slow machine.
    bool fast = many <= few * (i64)4 + (i64)20000;

    if (fast && bigReused && fitted)
        Stdio.printf("gaps: ok\n");
    else
        Stdio.printf("gaps: FAIL (4000 gaps %lld us, 64000 gaps %lld us, big %d, up %d)\n",
                     few, many, bigReused ? (i32)1 : (i32)0, fitted ? (i32)1 : (i32)0);
    return (i32)0;
    }
