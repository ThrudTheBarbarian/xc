// A block keeps all of b on the GPU (array residency); the next block
// overwrites all of b, and the host reads b, so that block learns to copy
// back after every run (learned residency). In the next round the first
// block keeps b on the GPU again, and the second, which now copies back,
// overwrites it: the host must read the second block's values.
#import "Stdio.xc"
#import "Par.xc"

#define SIZE 524288

u32 tri(u32 x, u32 r) { return x * (u32)3 + r; }

i32 main(void)
{
    u32* a = new u32[SIZE];
    u32* b = new u32[SIZE];
    for (u32 i = 0; i < SIZE; i++) : serial
    {
        a[i] = i;
        b[i] = (u32)0;
    }
    u32 bad = 0;
    for (u32 round = 0; round < 4; round++) : serial
    {
        par first
        {
            for (u32 i in 0..SIZE)
                b[i] = a[i] + round;
        }
        par second
        {
            for (u32 i in 0..SIZE)
                b[i] = tri(a[i ^ (u32)1], round);
        }
        for (u32 i = 0; i < SIZE; i++) : serial
            if (b[i] != a[i ^ (u32)1] * (u32)3 + round)
                bad = bad + (u32)1;
    }
    Stdio.printf("%u of %u wrong\n", bad, (u32)SIZE * (u32)4);
    return 0;
}
