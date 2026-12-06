// vec_sum_affine — a sum of an affine function of the index, `w = w + (44 + i)`,
// vectorised with four accumulators (#1038): every copy kept copy 0's running
// sum plus its lane offset, so the totals came out short at -O2. Run-time trip
// counts, so nothing folds; small and large, with and without a remainder.
#import "Stdio.xc"
#import "Par.xc"
u32 sum1(u32 n)
{
    u32 w = (u32)0;
    for (u32 i in 0..n) : serial w = w + ((u32)44 + i);
    return w;
}
u32 sum2(u32 n, u32 c)
{
    u32 w = (u32)7;
    for (u32 i in 0..n) w = w + (i + c);
    return w;
}
u64 sum3(u32 n)
{
    u64 w = (u64)0;
    for (u32 i in 0..n) w = w + ((u64)i * (u64)3 + (u64)5);
    return w;
}
// The same through narrowing casts of a constant, which the vectoriser read
// through without applying them (#1038): (u32)(u8)300 is 44, (u32)(i8)172 is
// 0xffffffac, (u32)(u16)70000 is 4464.
u32 sum4(u32 n)
{
    u32 w = (u32)0;
    for (u32 i in 0..n) w = w + ((u32)((u8)((u32)300)) + i) + ((u32)((i8)((u32)172)) + i) + ((u32)((u16)((u32)70000)) + i);
    return w;
}
// The fuzzer's form (seed 1196077): the same sum as a par reduction, which
// came out wrong on CPU threads.
u32 sum5(u32 n)
{
    u32 w = (u32)0;
    par vsa_red :reduce(+ w) {
        for (u32 i in 0..n) w = w + (u32)(((u32)((i8)((u32)1825385516)) + i));
    }
    return w;
}
i32 main(void)
{
    u32 ns[7] = { 0, 1, 15, 16, 100, 1000, 5003 };
    for (u32 k in 0..7)
        Stdio.printf("%u %u %u %llu %u %u\n", ns[k], sum1(ns[k]), sum2(ns[k], (u32)9), sum3(ns[k]), sum4(ns[k]), sum5(ns[k]));
    return 0;
}
