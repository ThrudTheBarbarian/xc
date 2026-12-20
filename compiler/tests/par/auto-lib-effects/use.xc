// auto-lib-effects.sh: loops over calls into FxLib, each beside a `: serial`
// twin; the program prints how many elements differ.
#import "Stdio.xc"
#import <FxLib>
u32 gN;
u32* gA; u32* gB; u32* gC; u32* gD; u32* gE;
u32* sA; u32* sB; u32* sC; u32* sD; u32* sE;
i32 main(void)
    {
    gN = (u32)200000;
    gA = new u32[gN]; gB = new u32[gN]; gC = new u32[gN]; gD = new u32[gN]; gE = new u32[gN];
    sA = new u32[gN]; sB = new u32[gN]; sC = new u32[gN]; sD = new u32[gN]; sE = new u32[gN];
    for (u32 i = (u32)0; i < gN; i++) : serial { gE[i] = i; sE[i] = i; }
    for (u32 i = (u32)0; i < gN; i++) gA[i] = mix(i);          // P1
    for (u32 i = (u32)0; i < gN; i++) gB[i] = Fx.spread(i);    // P2
    for (u32 i = (u32)0; i < gN; i++) put(gC, i, mix(i));      // W1
    for (u32 i = (u32)0; i < gN; i++) gD[i] = count(i);        // G1
    for (u32 i = (u32)0; i < gN; i++) gE[i] = next(gE, i, gN); // R1
    for (u32 i = (u32)0; i < gN; i++) : serial
        {
        sA[i] = mix(i); sB[i] = Fx.spread(i); put(sC, i, mix(i)); sD[i] = count(i);
        }
    for (u32 i = (u32)0; i < gN; i++) : serial sE[i] = next(sE, i, gN);
    u32 bad = (u32)0;
    for (u32 i = (u32)0; i < gN; i++) : serial
        if (gA[i] != sA[i] || gB[i] != sB[i] || gC[i] != sC[i] || gD[i] != sD[i] || gE[i] != sE[i]) bad++;
    Stdio.printf("bad=%u\n", bad);
    return 0;
    }
