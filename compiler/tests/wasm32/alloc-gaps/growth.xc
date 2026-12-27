// Space freed in small blocks serves a large request again (#1997): about
// 64 MB held in small objects is freed, and a 32 MB allocation then fits in
// it instead of growing the heap by 32 MB. The small blocks' lists are given
// back to the first-fit list, merged, before the heap would grow.
#import "Stdio.xc"
#import "Array.xc"
#import "Heap.xc"

class Cell : Object
    {
    i32 a;
    i32 b;
    }

i32 main(void)
    {
    u32 n = (u32)1048576;                 // 1 Mi objects of a 64-byte block each
    Array<Cell>* keep = Array.withCapacity(n);
    for (u32 i = (u32)0; i < n; i = i + (u32)1)
        {
        Cell* c = new Cell();
        c.a = (i32)i;
        keep.add(c);
        }
    u32 before = Heap.totalSize();
    keep = nil;                           // every Cell freed: small blocks
    Array<Cell>* big = Array.withCapacity((u32)8388608);   // 32 MB of slots
    for (u32 i = (u32)0; i < (u32)8; i = i + (u32)1)
        big.add(new Cell());
    u32 grew = Heap.totalSize() - before;
    // Without the merge it grew by the whole 32 MB; allow 1 MB.
    if (grew <= (u32)1048576 && big.count() == (u32)8)
        Stdio.printf("growth: ok\n");
    else
        Stdio.printf("growth: FAIL (the heap grew %u bytes)\n", grew);
    return (i32)0;
    }
