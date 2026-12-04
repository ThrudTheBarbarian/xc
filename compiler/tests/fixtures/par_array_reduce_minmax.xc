// par_array_reduce_minmax.xc — `:reduce(min h[])` and `:reduce(max h[])`
// (#143): a written par block that keeps, per bin, the smallest or largest
// value seen, written `if (x < h[k]) h[k] = x;` (or `h[k] > x`, `x > h[k]`,
// `h[k] < x`). Each chunk updates a private copy filled with the operator's
// identity (an unsigned min's all ones, a signed min's largest value, a
// max's smallest), folded into the array when the block ends, so the result
// is the serial loop's whatever the thread count. Unsigned and signed
// elements of every width, arrays that start away from the identity, each
// checked against the same loop run serially.
//
//xtc-na: xt6502, m68k — par has no threads there
//xtc-warn: because its GPU version cannot express its array reduction's updates
//xtc-warn: because it has an array reduction (:reduce(op a[])), which has no GPU version yet
//xtc-warn: because its array reduction (:reduce(op a[])) is over 16-bit integers, and its GPU version takes 32-bit ones
//xtc-warn: because its array reduction (:reduce(op a[])) is over 8-bit integers, and its GPU version takes 32-bit ones
//xtc-warn: because its array reduction (:reduce(op a[])) is over 64-bit integers, and its GPU version takes 32-bit ones
#import "Stdio.xc"
#import "Par.xc"

#define N 30000
u8 keys[N];
u32 vals[N];
i32 svals[N];
i16 s16[N];
u64 v64[N];

i32 main(void)
    {
    u32 seed = (u32)12345;
    for (u32 i in 0..N) : serial
        {
        seed = seed * (u32)1103515245 + (u32)12345;
        keys[i] = (u8)(seed >> (u32)16) & (u8)63;
        vals[i] = seed ^ (seed >> (u32)7);
        svals[i] = (i32)(seed >> (u32)3) - (i32)268435456;
        s16[i] = (i16)(seed >> (u32)11);
        v64[i] = ((u64)seed << (u64)29) ^ (u64)(seed * (u32)7);
        }
    // u32 min, x < h[k]; the array starts at 1000000000.
    u32 lo[64];
    u32 loW[64];
    for (u32 b in 0..64) : serial { lo[b] = (u32)1000000000; loW[b] = (u32)1000000000; }
    par umin :reduce(min lo[])
        {
        for (u32 i in 0..N)
            if (vals[i] < lo[keys[i]]) lo[keys[i]] = vals[i];
        }
    for (u32 i in 0..N) : serial
        if (vals[i] < loW[keys[i]]) loW[keys[i]] = vals[i];
    u32 bad = (u32)0;
    for (u32 b in 0..64) : serial
        if (lo[b] != loW[b]) bad = bad + (u32)1;
    Stdio.printf("umin: bad=%u lo[5]=%u\n", bad, lo[5]);
    // i32 max, written h[k] < x; starts at -5.
    i32 hi[64];
    i32 hiW[64];
    for (u32 b in 0..64) : serial { hi[b] = (i32)-5; hiW[b] = (i32)-5; }
    par smax :reduce(max hi[])
        {
        for (u32 i in 0..N)
            if (hi[keys[i]] < svals[i]) hi[keys[i]] = svals[i];
        }
    for (u32 i in 0..N) : serial
        if (hiW[keys[i]] < svals[i]) hiW[keys[i]] = svals[i];
    bad = (u32)0;
    for (u32 b in 0..64) : serial
        if (hi[b] != hiW[b]) bad = bad + (u32)1;
    Stdio.printf("smax: bad=%u hi[9]=%d\n", bad, hi[9]);
    // i32 min, written svals[i] <= h[k]... as x <= h[k]; negative values.
    i32 smn[64];
    i32 smnW[64];
    for (u32 b in 0..64) : serial { smn[b] = (i32)7; smnW[b] = (i32)7; }
    par smin :reduce(min smn[])
        {
        for (u32 i in 0..N)
            if (svals[i] <= smn[keys[i]]) smn[keys[i]] = svals[i];
        }
    for (u32 i in 0..N) : serial
        if (svals[i] <= smnW[keys[i]]) smnW[keys[i]] = svals[i];
    bad = (u32)0;
    for (u32 b in 0..64) : serial
        if (smn[b] != smnW[b]) bad = bad + (u32)1;
    Stdio.printf("smin: bad=%u smn[3]=%d\n", bad, smn[3]);
    // u8 max, x > h[k], on narrow elements; and i16 min, h[k] > x.
    u8 m8[64];
    u8 m8W[64];
    i16 n16[64];
    i16 n16W[64];
    for (u32 b in 0..64) : serial { m8[b] = (u8)3; m8W[b] = (u8)3; n16[b] = (i16)100; n16W[b] = (i16)100; }
    par umax8 :reduce(max m8[])
        {
        for (u32 i in 0..N)
            if ((u8)vals[i] > m8[keys[i]]) m8[keys[i]] = (u8)vals[i];
        }
    par smin16 :reduce(min n16[])
        {
        for (u32 i in 0..N)
            if (n16[keys[i]] > s16[i]) n16[keys[i]] = s16[i];
        }
    for (u32 i in 0..N) : serial
        {
        if ((u8)vals[i] > m8W[keys[i]]) m8W[keys[i]] = (u8)vals[i];
        if (n16W[keys[i]] > s16[i]) n16W[keys[i]] = s16[i];
        }
    bad = (u32)0;
    for (u32 b in 0..64) : serial
        {
        if (m8[b] != m8W[b]) bad = bad + (u32)1;
        if (n16[b] != n16W[b]) bad = bad + (u32)1;
        }
    Stdio.printf("narrow: bad=%u m8[1]=%u n16[2]=%d\n", bad, (u32)m8[1], (i32)n16[2]);
    // u64 max.
    u64 w64[64];
    u64 w64W[64];
    for (u32 b in 0..64) : serial { w64[b] = (u64)0; w64W[b] = (u64)0; }
    par umax64 :reduce(max w64[])
        {
        for (u32 i in 0..N)
            if (v64[i] > w64[keys[i]]) w64[keys[i]] = v64[i];
        }
    for (u32 i in 0..N) : serial
        if (v64[i] > w64W[keys[i]]) w64W[keys[i]] = v64[i];
    bad = (u32)0;
    for (u32 b in 0..64) : serial
        if (w64[b] != w64W[b]) bad = bad + (u32)1;
    Stdio.printf("u64: bad=%u w64[0]=%lu\n", bad, w64[0]);
    return 0;
    }
