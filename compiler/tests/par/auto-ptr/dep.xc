// Loops that read and write an element of a pointer at an index computed
// from data (#1510), for auto-ptr-dep.sh. Under --par-style=auto each must
// stay serial, as the same loop over a global array does: two items with the
// same index would race; L7 only writes through a data index, which races
// the same way. L6 is a plain element map, which still becomes a block. L8-L11
// spell the step `b = b + 1` and `b = b + (u32)1`: the spelling must not
// decide, so L8 and L9 (dependent) stay serial and L10 and L11 (maps) become
// blocks. The counts are globals set at run time: a loop of a literal count
// this short is not lifted. Every shape is run REPS times; the program
// prints its totals.
#import "Stdio.xc"
#import "Par.xc"
#define NA 64
#define REPS 200
u32 gNB; u32 gNI; u8* gDeg; u32* gA; u32* gB; u32* gAdj; u32* gP; u32* gIn; u32* gOut;
class Graph
{
    u8* deg;
    u32 n;
    void count(u32* a, u32 nb)
    {
        for (u32 b = (u32)0; b < nb; b++)                                  // L4
            deg[a[b]]++;
    }
}
Graph* gG;
void adjBuild(void)
    {
    for (u32 b = (u32)0; b < gNB; b++)                                  // L1
        {
        u32 a1 = gA[b];
        u32 a2 = gB[b];
        if (gDeg[a1] < (u8)8) { gAdj[a1 * (u32)8 + (u32)gDeg[a1]] = a2; gDeg[a1]++; }
        if (gDeg[a2] < (u8)8) { gAdj[a2 * (u32)8 + (u32)gDeg[a2]] = a1; gDeg[a2]++; }
        }
    }
void average(u32 cx)
    {
    for (u32 b = (u32)0; b < gNB; b++)                                  // L2
        {
        u32 at = gA[b];
        gP[at] = (gP[at] + cx + b) / (u32)2;
        }
    }
void fieldCount(void)
    {
    for (u32 b = (u32)0; b < gNB; b++)                                  // L3
        gG.deg[gB[b]]++;
    }
void localCount(void)
    {
    u8* d = gDeg;
    for (u32 b = (u32)0; b < gNB; b++)                                  // L5
        d[gA[b]]++;
    }
void scatter(void)
    {
    for (u32 b = (u32)0; b < gNB; b++)                                  // L7
        gOut[gB[b]] = b;
    }
void stepPlain(void)
    {
    for (u32 b = (u32)0; b < gNB; b = b + 1)                            // L8
        gDeg[gA[b]]++;
    }
void stepCast(void)
    {
    for (u32 b = (u32)0; b < gNB; b = b + (u32)1)                       // L9
        gDeg[gB[b]]++;
    }
void mapPlain(void)
    {
    for (u32 i = (u32)0; i < gNI; i = i + 1)                            // L10
        gOut[i] = gOut[i] + gIn[i];
    }
void mapCast(void)
    {
    for (u32 i = (u32)0; i < gNI; i = i + (u32)1)                       // L11
        gOut[i] = gOut[i] ^ gIn[i];
    }
void scale(void)
    {
    for (u32 i = (u32)0; i < gNI; i++)                                      // L6
        gOut[i] = gIn[i] * (u32)3 + (u32)1;
    }
i32 main(void)
    {
    gNB = (u32)120;
    gNI = (u32)(NA * 64);
    gDeg = new u8[NA]; gA = new u32[gNB]; gB = new u32[gNB]; gAdj = new u32[NA * 8]; gP = new u32[NA];
    gIn = new u32[NA * 64]; gOut = new u32[NA * 64];
    gG = new Graph();
    gG.deg = new u8[NA];
    gG.n = (u32)NA;
    for (u32 b = (u32)0; b < gNB; b++) : serial { gA[b] = (b * (u32)7) % (u32)NA; gB[b] = (b * (u32)13 + (u32)1) % (u32)NA; }
    for (u32 i = (u32)0; i < (u32)(NA * 64); i++) : serial gIn[i] = i;
    u64 h = (u64)0;
    for (u32 r = (u32)0; r < (u32)REPS; r++) : serial
        {
        for (u32 i = (u32)0; i < (u32)NA; i++) : serial { gDeg[i] = (u8)0; gP[i] = i; gG.deg[i] = (u8)0; }
        adjBuild();
        average(r);
        fieldCount();
        gG.count(gA, gNB);
        localCount();
        scale();
        scatter();
        stepPlain();
        stepCast();
        mapPlain();
        mapCast();
        for (u32 i = (u32)0; i < (u32)NA; i++) : serial
            h = h * (u64)1099511628211 + (u64)gDeg[i] * (u64)65599 + (u64)gP[i] * (u64)31 + (u64)gG.deg[i];
        for (u32 i = (u32)0; i < (u32)(NA * 8); i++) : serial
            h = h * (u64)31 + (u64)gAdj[i];
        h = h + (u64)gOut[(NA * 64) - 1];
        }
    Stdio.printf("h=%llx\n", h);
    return (i32)0;
    }
