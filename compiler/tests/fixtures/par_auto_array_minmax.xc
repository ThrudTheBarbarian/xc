// par_auto_array_minmax — with --par-style=auto (the default), a plain loop
// that keeps an outer array's per-element smallest or largest value, written
// `if (x < h[k]) h[k] = x;` (or `h[k] > x`, `x > h[k]`, `h[k] < x`), and
// uses the array in no other way, becomes a par block with a min or max array
// reduction, as if written `par :reduce(min h[])` (#143). A loop whose if has
// an else, and one that also reads the array another way, stay as they are.
// Each result is checked against the same loop marked :serial.
//
//xtc-na: xt6502, m68k, arm9, wasm32 — par runs on the native hosts
#import "Stdio.xc"

#define N 1000000
u8 keys[N];
u32 vals[N];
i32 svals[N];

i32 main(void)
    {
    u32 seed = (u32)777;
    for (u32 i in 0..N) : serial
        {
        seed = seed * (u32)1664525 + (u32)1013904223;
        keys[i] = (u8)(seed >> (u32)20) & (u8)31;
        vals[i] = seed;
        svals[i] = (i32)(seed >> (u32)2) - (i32)536870912;
        }
    u32 lo[32];
    u32 loW[32];
    i32 hi[32];
    i32 hiW[32];
    u32 mx[32];
    u32 mxW[32];
    for (u32 b in 0..32) : serial
        {
        lo[b] = (u32)4000000000; loW[b] = (u32)4000000000;
        hi[b] = (i32)-9; hiW[b] = (i32)-9;
        mx[b] = (u32)0; mxW[b] = (u32)0;
        }
    // A min, x < h[k].
    for (u32 i in 0..N)
        if (vals[i] < lo[keys[i]]) lo[keys[i]] = vals[i];
    // A signed max, h[k] < x.
    for (u32 i in 0..N)
        if (hi[keys[i]] < svals[i]) hi[keys[i]] = svals[i];
    // A max, x >= h[k].
    for (u32 i in 0..N)
        if (vals[i] >= mx[keys[i]]) mx[keys[i]] = vals[i];
    for (u32 i in 0..N) : serial
        {
        if (vals[i] < loW[keys[i]]) loW[keys[i]] = vals[i];
        if (hiW[keys[i]] < svals[i]) hiW[keys[i]] = svals[i];
        if (vals[i] >= mxW[keys[i]]) mxW[keys[i]] = vals[i];
        }
    u32 bad = (u32)0;
    for (u32 b in 0..32) : serial
        {
        if (lo[b] != loW[b]) bad = bad + (u32)1;
        if (hi[b] != hiW[b]) bad = bad + (u32)1;
        if (mx[b] != mxW[b]) bad = bad + (u32)1;
        }
    Stdio.printf("minmax: bad=%u lo[4]=%u hi[7]=%d mx[2]=%u\n", bad, lo[4], hi[7], mx[2]);
    // With an else, or another read of the array: loops as written.
    u32 e[32];
    u32 eW[32];
    for (u32 b in 0..32) : serial { e[b] = (u32)1000; eW[b] = (u32)1000; }
    for (u32 i in 0..N)
        {
        if (vals[i] < e[keys[i]]) e[keys[i]] = vals[i];
        else e[keys[i]] = e[keys[i]] + (u32)1;
        }
    for (u32 i in 0..N) : serial
        {
        if (vals[i] < eW[keys[i]]) eW[keys[i]] = vals[i];
        else eW[keys[i]] = eW[keys[i]] + (u32)1;
        }
    bad = (u32)0;
    for (u32 b in 0..32) : serial
        if (e[b] != eW[b]) bad = bad + (u32)1;
    Stdio.printf("else: bad=%u e[1]=%u\n", bad, e[1]);
    return 0;
    }
