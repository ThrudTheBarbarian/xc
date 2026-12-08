// licm_guarded_load_count.xc — a loop-invariant load that the loop guards
// with something other than a nil test must not be run before the loop
// (#1139): behind a count test in the loop's condition, or in a loop that
// may run no trips at all. Each shape is called with an empty buffer (count
// 0, no storage) and a full one. The last loop's trip count is a constant,
// so its first trip certainly runs: its load may still move out of the loop.
#import "Stdio.xc"
class Buf
{
    u32* items;
    u32 count;
    u32 k;
}
u32 countGuard(Buf* b)
{
    u32 s = (u32)0;
    for (u32 i = (u32)0; b.count > (u32)0 && i < (u32)3; i = i + (u32)1)
        s = s + b.items[1];
    return s;
}
u32 zeroTrip(Buf* p, u32 n)
{
    u32 s = (u32)0;
    for (u32 i = (u32)0; i < n; i = i + (u32)1)
        s = s + p.k;
    return s;
}
u32 whileCount(Buf* b)
{
    u32 s = (u32)0;
    u32 i = (u32)0;
    while (i < b.count)
    {
        s = s + b.items[1] + i;
        i = i + (u32)1;
    }
    return s;
}
u32 constTrip(Buf* b)
{
    u32 s = (u32)0;
    for (u32 i = (u32)0; i < (u32)1000; i = i + (u32)1)
        s = s + b.k;
    return s;
}
i32 main(void)
{
    Buf* e = new Buf();
    e.items = (u32*)0;
    e.count = (u32)0;
    e.k = (u32)2;
    Stdio.printf("empty: %u %u %u %u\n", countGuard(e), zeroTrip((Buf*)0, (u32)0), whileCount(e), constTrip(e));
    Buf* f = new Buf();
    f.items = new u32[4];
    f.items[1] = (u32)7;
    f.count = (u32)4;
    f.k = (u32)3;
    Stdio.printf("full: %u %u %u %u\n", countGuard(f), zeroTrip(f, f.count), whileCount(f), constTrip(f));
    return (i32)0;
}
