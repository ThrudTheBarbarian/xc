// auto-own-index.sh: loops over calls that write through a pointer
// argument, each beside a `: serial` twin; the program prints how many
// elements differ.
#import "Stdio.xc"
#import <OiLib>
void lput(u32* a, u32 i, u32 v) { a[i] = v; }
void lputNext(u32* a, u32 i, u32 v) { a[i + (u32)1] = v; }
void lscale(f32* a, u32 i, f32 v) { a[i] = a[i] * (f32)0.5 + v; }
u32 gN;
u32* gX;
u32* gA; u32* gB; u32* gC; u32* gD; u32* gE; u32* gF; u32* gG; u32* gH;
u32* sA; u32* sB; u32* sC; u32* sD; u32* sE; u32* sF; u32* sG; u32* sH;
f32* gK; f32* sK;
i32 main(void)
    {
    gN = (u32)200000;
    u32 m = gN + (u32)1;
    gX = new u32[gN];
    gA = new u32[m]; gB = new u32[m]; gC = new u32[m]; gD = new u32[m];
    gE = new u32[m]; gF = new u32[m]; gG = new u32[m]; gH = new u32[m];
    sA = new u32[m]; sB = new u32[m]; sC = new u32[m]; sD = new u32[m];
    sE = new u32[m]; sF = new u32[m]; sG = new u32[m]; sH = new u32[m];
    gK = new f32[m]; sK = new f32[m];
    for (u32 i = (u32)0; i < m; i++) : serial
        {
        gC[i] = i; sC[i] = i; gE[i] = i * (u32)3; sE[i] = i * (u32)3;
        gK[i] = (f32)(i % (u32)1000); sK[i] = (f32)(i % (u32)1000);
        if (i < gN) gX[i] = (i * (u32)7) % gN;
        }
    for (u32 i = (u32)0; i < gN; i++) lput(gA, i, i * (u32)3);         // L1
    for (u32 i = (u32)0; i < gN; i++) lscale(gK, i, (f32)1.5);         // L2
    for (u32 i = (u32)0; i < gN; i++) put(gB, i, mix(i));              // P1
    for (u32 i = (u32)0; i < gN; i++) putmix(gC, i, i);                // P2
    for (u32 i = (u32)0; i < gN; i++) put(gD, (u32)0, i);              // S1
    for (u32 i = (u32)0; i < gN; i++) put(gF, gX[i], i);               // S2
    for (u32 i = (u32)0; i < gN; i++) put(gE, i, gE[i + (u32)1]);      // S3
    for (u32 i = (u32)0; i < gN; i++) lputNext(gG, i, i);              // S4
    for (u32 i = (u32)0; i < gN; i++) putNext(gH, i, i);               // S5
    for (u32 i = (u32)0; i < gN; i++) : serial
        {
        lput(sA, i, i * (u32)3); put(sB, i, mix(i)); putmix(sC, i, i); put(sD, (u32)0, i);
        put(sF, gX[i], i); put(sE, i, sE[i + (u32)1]); lputNext(sG, i, i); putNext(sH, i, i);
        lscale(sK, i, (f32)1.5);
        }
    u32 bad = (u32)0;
    for (u32 i = (u32)0; i < m; i++) : serial
        if (gA[i] != sA[i] || gB[i] != sB[i] || gC[i] != sC[i] || gD[i] != sD[i]
            || gE[i] != sE[i] || gF[i] != sF[i] || gG[i] != sG[i] || gH[i] != sH[i] || gK[i] != sK[i]) bad++;
    Stdio.printf("bad=%u\n", bad);
    return 0;
    }
