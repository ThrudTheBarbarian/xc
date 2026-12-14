// Loop annotations on while loops (#1524), for while-annot.sh. W1 is a
// counted while that --par-style=auto wraps; W2 is the same loop marked
// `: serial`, which stays a loop; W3 carries `:goal(speed)`, which sets its
// body's goal and leaves it a loop. The program prints its totals.
#import "Stdio.xc"
#import "Par.xc"
u32 gN;
u32* gA;
u32* gB;
float* gF;
i32 main(void)
    {
    gN = (u32)100000;
    gA = new u32[gN];
    gB = new u32[gN];
    gF = new float[gN];
    u32 i = (u32)0;
    while (i < gN)                                                      // W1
        {
        gA[i] = i * (u32)3;
        i++;
        }
    u32 j = (u32)0;
    while (j < gN) : serial                                             // W2
        {
        gB[j] = gA[j] + (u32)1;
        j++;
        }
    u32 k = (u32)0;
    float s = 0.0f;
    while (k < gN) :goal(speed)                                         // W3
        {
        s = s + (float)(k & (u32)7) * 0.5f;
        k++;
        }
    u64 h = (u64)0;
    for (u32 q = (u32)0; q < gN; q++) : serial
        h = h * (u64)31 + (u64)gB[q];
    Stdio.printf("i=%u j=%u k=%u h=%llx s=%.1f\n", i, j, k, h, (double)s);
    return (i32)0;
    }
